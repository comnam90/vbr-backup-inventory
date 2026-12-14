#Requires -Version 5.1
<#
.SYNOPSIS
    Compares restore points on two repositories (for example a SOBR offloading to an
    archive tier and an on-prem SOBR receiving backup copies) using the output of
    Get-VBRBackupInventory.ps1.

.DESCRIPTION
    Offline: runs anywhere with PowerShell, needs no Veeam module or server access.

    Every source point gets a Coverage value:
      Exact            The same point exists on the target. Matched by OriginalOibId (a
                       backup-copy point carries its source point's Id) or by ObjectId +
                       CreationTimeUtc (a backup-copy point keeps its source point's time).
      SameGfsPeriod    No exact copy, but the target holds a GFS point of the same type
                       (Yearly/Monthly/Weekly) for the same workload in the same period.
                       A copy job's GFS schedule is its own, so it often keeps a different
                       day of the month than the source.
      SameMonthNonGfs  The target only has a non-GFS point in that month. NOT counted as
                       covered: normal retention will remove it.
      None             Nothing on the target in that month.
    Full/Increment is never compared: a copy job builds its own chain.

    GFS periods follow the VBR server's clock, so periods are bucketed in server local
    time: the CreationTimeLocal column when the collector wrote one, otherwise
    CreationTimeUtc converted with -ServerTimeZone. Weeks are bucketed Monday-Sunday.

    Sizes: BackupSizeBytes is the size of the backup FILE. Totals are de-duplicated on the
    file (StorageId, or BackupId + StorageFile for older CSVs), because several points share
    one file in jobs without per-machine files. They are logical sizes: capacity and archive
    tiers reuse blocks between points (unless "Store archived backups as standalone fulls"
    is set), so actual object storage used is lower. Use the bucket sizes from AWS for that.

    Points listed only in the ObjectStorageRestorePoints CSV (capacity/archive copies that
    Get-VBRRestorePoint did not return) are added with unknown size. Points whose repository
    the collector could not resolve are reported, and included as source with
    -IncludeUnresolved.

    Writes to OutputFolder:
      Comparison_Detail_<stamp>.csv      one row per source point, with its coverage
      Comparison_TargetOnly_<stamp>.csv  target points not used by any source point
      Comparison_ByTier_<stamp>.csv      totals by source tier placement (plus a Total row)
      Comparison_ByWorkload_<stamp>.csv  totals per workload
      Comparison_ByJobLink_<stamp>.csv   totals by the source backup's job link state

    Job link (collector columns JobLinkState and BackupIsImported, blank in older CSVs):
      Linked             the backup belongs to a job that still exists
      LinkedByPolicyTag  a public cloud backup (Azure IaaS) VBR flags as imported, with no job
                         Id, matched to the one job of the same type that carries its policy tag
      LinkedByName       the same, matched to the one job of the same name and type
      NoJob              no job: "NoJob (imported)" when VBR flags the backup as imported,
                         otherwise detached from its job (orphaned)
      JobNotFound        the job the backup names has been deleted
      NotCollected       the CSV predates these columns, or the point came only from the
                         object storage CSV

.PARAMETER InventoryPath
    One or more folders or files from Get-VBRBackupInventory.ps1. Folders are searched
    for RestorePoints_*.csv and ObjectStorageRestorePoints_*.csv. When a folder holds several
    runs from the same server, only the newest run is used.

.PARAMETER SourceRepository
    Source repository/SOBR name (wildcards allowed), e.g. the SOBR with the archive tier.

.PARAMETER TargetRepository
    Target repository/SOBR name (wildcards allowed), e.g. the on-prem SOBR.

.PARAMETER ServerTimeZone
    Time zone of the VBR server (IANA or Windows id, e.g. "Australia/Sydney" or
    "AUS Eastern Standard Time"). Only used when the CSV has no CreationTimeLocal column.
    Defaults to UTC.

.PARAMETER ArchivedOnly
    Only compare source points that are on the archive tier.

.PARAMETER IncludeUnresolved
    Also treat points whose repository could not be resolved as source points.

.EXAMPLE
    .\Compare-VBRBackupInventory.ps1 -InventoryPath C:\temp\VbrBackupInventory `
        -SourceRepository "SOBR-AWS*" -TargetRepository "SOBR-OnPrem*"
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][string[]]$InventoryPath,
    [Parameter(Mandatory = $true)][string]$SourceRepository,
    [Parameter(Mandatory = $true)][string]$TargetRepository,
    [string]$OutputFolder = '.',
    [string]$ServerTimeZone = 'UTC',
    [switch]$ArchivedOnly,
    [switch]$IncludeUnresolved
)

$ErrorActionPreference = 'Stop'
$stamp = Get-Date -Format 'yyyyMMdd_HHmmss'
$UnresolvedRepo   = 'Unknown (orphaned/imported?)'
$UnresolvedObjSto = 'Unresolved (object storage)'

function ConvertTo-Bool { param($Value) return ([string]$Value -eq 'True') }
function ConvertTo-Int64OrNull {
    param($Value)
    $n = [int64]0
    if ([int64]::TryParse([string]$Value, [ref]$n)) { return $n }
    return $null
}
function ConvertTo-GB {
    param($Bytes)
    if ($null -eq $Bytes) { return $null }
    return [math]::Round($Bytes / 1GB, 2)
}
# Sums a size once per backup file, so points sharing a file are not counted twice.
function Get-SumGB {
    param($Items, [string]$SizeProperty, [string]$KeyProperty)
    $seen = @{}
    $sum  = [double]0
    foreach ($it in @($Items)) {
        $size = $it.$SizeProperty
        if ($null -eq $size) { continue }
        $key = [string]$it.$KeyProperty
        if ($key) {
            if ($seen.ContainsKey($key)) { continue }
            $seen[$key] = $true
        }
        $sum += $size
    }
    return [math]::Round($sum / 1GB, 2)
}

$tz = $null
try { $tz = [System.TimeZoneInfo]::FindSystemTimeZoneById($ServerTimeZone) } catch {
    throw "Unknown time zone '$ServerTimeZone'. Use an IANA id (e.g. Europe/London) or a Windows id (e.g. GMT Standard Time)."
}
function Get-LocalTime {
    param($Row)
    if ($Row.CreationTimeLocal) {
        return [datetime]::ParseExact($Row.CreationTimeLocal, 'yyyy-MM-ddTHH:mm:ss', [System.Globalization.CultureInfo]::InvariantCulture)
    }
    if (-not $Row.CreationTimeUtc) { return $null }
    $utc = [datetime]::Parse($Row.CreationTimeUtc, [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::AdjustToUniversal)
    return [System.TimeZoneInfo]::ConvertTimeFromUtc($utc, $tz)
}
function Get-PeriodBucket {
    param([datetime]$Local, [string]$Period)
    switch ($Period) {
        'Yearly'  { return $Local.ToString('yyyy') }
        'Monthly' { return $Local.ToString('yyyy-MM') }
        'Weekly'  { return $Local.Date.AddDays(-((([int]$Local.DayOfWeek) + 6) % 7)).ToString('yyyy-MM-dd') }
    }
}

# Picks the newest file per server for one file prefix. File names are
# <Prefix>_<server>_<yyyyMMdd>_<HHmmss>.csv, as written by the collector.
function Resolve-InventoryFile {
    param([string[]]$Paths, [string]$Prefix)
    $files = foreach ($p in $Paths) {
        if (Test-Path $p -PathType Container) { Get-ChildItem -Path $p -Filter "${Prefix}_*.csv" -File }
        elseif ((Test-Path $p -PathType Leaf) -and ((Split-Path $p -Leaf) -like "${Prefix}_*.csv")) { Get-Item $p }
    }
    $files | Where-Object { $_ } |
        Group-Object { $_.BaseName -replace "^${Prefix}_", '' -replace '_\d{8}_\d{6}$', '' } |
        ForEach-Object { $_.Group | Sort-Object Name -Descending | Select-Object -First 1 }
}

# Job link label for one collector row: the JobLinkState, with "(imported)" added when VBR
# flags the backup as imported. Not on LinkedByPolicyTag or LinkedByName: every such backup reads
# imported, and its job still applies retention.
function Get-JobLinkLabel {
    param($Row)
    if (-not ($Row.PSObject.Properties['JobLinkState'] -and $Row.JobLinkState)) { return 'NotCollected' }
    $label = $Row.JobLinkState
    if ($label -notin @('LinkedByPolicyTag', 'LinkedByName') -and $Row.PSObject.Properties['BackupIsImported'] -and $Row.BackupIsImported -eq 'True') { $label += ' (imported)' }
    return $label
}

#region Load
$rpFiles = @(Resolve-InventoryFile -Paths $InventoryPath -Prefix 'RestorePoints')
$osFiles = @(Resolve-InventoryFile -Paths $InventoryPath -Prefix 'ObjectStorageRestorePoints')
if ($rpFiles.Count -eq 0) { throw "No RestorePoints_*.csv found in: $($InventoryPath -join ', ')" }
Write-Host "Restore point files:  $(($rpFiles | ForEach-Object Name) -join ', ')"
Write-Host "Object storage files: $(if ($osFiles) { ($osFiles | ForEach-Object Name) -join ', ' } else { '(none)' })"

$hasLocal = $false
$all = [System.Collections.Generic.List[object]]::new()
foreach ($f in $rpFiles) {
    foreach ($c in Import-Csv $f.FullName) {
        if ($c.PSObject.Properties['CreationTimeLocal'] -and $c.CreationTimeLocal) { $hasLocal = $true }
        $storageKey = if ($c.PSObject.Properties['StorageId'] -and $c.StorageId) { $c.StorageId }
                      elseif ($c.StorageFile) { '{0}|{1}' -f $c.BackupId, $c.StorageFile }
                      else { $c.RestorePointId }
        $row = [pscustomobject]@{
            Origin            = 'RestorePoints'
            VbrServer         = $c.VbrServer
            JobName           = $c.JobName
            JobType           = $c.JobType
            JobLinkState      = Get-JobLinkLabel $c
            BackupIsImported  = if ($c.PSObject.Properties['BackupIsImported']) { $c.BackupIsImported } else { $null }
            PolicyTagJobName  = if ($c.PSObject.Properties['PolicyTagJobName']) { $c.PolicyTagJobName } else { $null }
            RepositoryName    = $c.RepositoryName
            WorkloadName      = $c.WorkloadName
            ObjectId          = $c.ObjectId
            RestorePointId    = $c.RestorePointId
            OriginalOibId     = $c.OriginalOibId
            CreationTimeUtc   = $c.CreationTimeUtc
            CreationTimeLocal = if ($c.PSObject.Properties['CreationTimeLocal']) { $c.CreationTimeLocal } else { $null }
            LocalTime         = $null
            PointType         = $c.PointType
            GfsPeriod         = $c.GfsPeriod
            OnPerformanceTier = ConvertTo-Bool $c.OnPerformanceTier
            OnCapacityTier    = ConvertTo-Bool $c.OnCapacityTier
            OnArchiveTier     = ConvertTo-Bool $c.OnArchiveTier
            ImmutableTillUtc  = $c.ImmutableTillUtc
            StorageKey        = $storageKey
            BackupSizeBytes   = ConvertTo-Int64OrNull $c.BackupSizeBytes
            SourceSizeBytes   = ConvertTo-Int64OrNull $c.SourceSizeBytes
        }
        $all.Add($row)
    }
}
if (-not $hasLocal) {
    Write-Host "No CreationTimeLocal column (older collector). GFS periods are bucketed in '$($tz.Id)'." -ForegroundColor Yellow
}

# Capacity/archive points from the documented cmdlet. Mark the matching main row, or add
# the point as its own row if Get-VBRRestorePoint did not return it. Rows without a SOBR
# name are matched against unresolved main rows, or kept as their own unresolved group.
$byKey = @{}
foreach ($r in $all) {
    $k = '{0}|{1}|{2}' -f $r.RepositoryName, $r.ObjectId, $r.CreationTimeUtc
    if (-not $byKey.ContainsKey($k)) { $byKey[$k] = $r }
}
$added = 0
foreach ($f in $osFiles) {
    foreach ($o in Import-Csv $f.FullName) {
        $repo = if ($o.SobrName) { $o.SobrName } else { $UnresolvedRepo }
        $k = '{0}|{1}|{2}' -f $repo, $o.ObjectId, $o.CreationTimeUtc
        $isArch = ($o.Tier -eq 'Archive')
        if ($byKey.ContainsKey($k)) {
            if ($isArch) { $byKey[$k].OnArchiveTier = $true } else { $byKey[$k].OnCapacityTier = $true }
            continue
        }
        if (-not $o.SobrName) { $repo = $UnresolvedObjSto; $k = '{0}|{1}|{2}' -f $repo, $o.ObjectId, $o.CreationTimeUtc }
        $row = [pscustomobject]@{
            Origin = 'ObjectStorageOnly'; VbrServer = $o.VbrServer; JobName = $o.JobName; JobType = $null
            JobLinkState = 'NotCollected'; BackupIsImported = $null; PolicyTagJobName = $null
            RepositoryName = $repo; WorkloadName = $o.WorkloadName; ObjectId = $o.ObjectId
            RestorePointId = $o.Id; OriginalOibId = $null; CreationTimeUtc = $o.CreationTimeUtc
            CreationTimeLocal = $null; LocalTime = $null; PointType = $o.PointType; GfsPeriod = $null
            OnPerformanceTier = $false; OnCapacityTier = (-not $isArch); OnArchiveTier = $isArch
            ImmutableTillUtc = $null; StorageKey = $o.Id; BackupSizeBytes = $null; SourceSizeBytes = $null
        }
        $all.Add($row)
        $byKey[$k] = $row
        $added++
    }
}
if ($added -gt 0) { Write-Host "Added $added capacity/archive point(s) not returned by Get-VBRRestorePoint (sizes unknown)." }
foreach ($r in $all) { $r.LocalTime = Get-LocalTime $r }

$unresolved = @($all | Where-Object { $_.RepositoryName -eq $UnresolvedRepo -or $_.RepositoryName -eq $UnresolvedObjSto })
if ($unresolved.Count -gt 0) {
    $msg = "{0} point(s) ({1} on the archive tier) are on a repository the collector could not resolve." -f $unresolved.Count, @($unresolved | Where-Object OnArchiveTier).Count
    if ($IncludeUnresolved) { $msg += ' Included as source (-IncludeUnresolved).' } else { $msg += ' Excluded; use -IncludeUnresolved to treat them as source.' }
    Write-Host $msg -ForegroundColor Yellow
}
#endregion

#region Split source / target
$source = @($all | Where-Object { $_.RepositoryName -like $SourceRepository -or ($IncludeUnresolved -and ($_.RepositoryName -eq $UnresolvedRepo -or $_.RepositoryName -eq $UnresolvedObjSto)) })
$target = @($all | Where-Object { $_.RepositoryName -like $TargetRepository })
$repoList = (@($all | ForEach-Object RepositoryName | Sort-Object -Unique)) -join ', '
if ($source.Count -eq 0) { throw "No restore points on a repository matching '$SourceRepository'. Repositories found: $repoList" }
if ($target.Count -eq 0) { throw "No restore points on a repository matching '$TargetRepository'. Repositories found: $repoList" }
if ($ArchivedOnly) { $source = @($source | Where-Object OnArchiveTier) }
Write-Host ("Source '{0}': {1} points on {2}. Target '{3}': {4} points on {5}." -f
    $SourceRepository, $source.Count, ((@($source.RepositoryName | Sort-Object -Unique)) -join ', '),
    $TargetRepository, $target.Count, ((@($target.RepositoryName | Sort-Object -Unique)) -join ', '))
#endregion

#region Match
$targetById       = @{}
$targetByOriginal = @{}
$targetByTime     = @{}
$targetByGfs      = @{}   # Period|ObjectId|bucket -> target point
$targetByMonth    = @{}   # ObjectId|yyyy-MM -> target point (any)
foreach ($t in $target) {
    if ($t.RestorePointId) { $targetById[$t.RestorePointId] = $t }
    if ($t.OriginalOibId -and $t.OriginalOibId -ne $t.RestorePointId -and -not $targetByOriginal.ContainsKey($t.OriginalOibId)) {
        $targetByOriginal[$t.OriginalOibId] = $t
    }
    $k = '{0}|{1}' -f $t.ObjectId, $t.CreationTimeUtc
    if (-not $targetByTime.ContainsKey($k)) { $targetByTime[$k] = $t }
    if ($null -eq $t.LocalTime) { continue }
    foreach ($period in 'Yearly', 'Monthly', 'Weekly') {
        if ($t.GfsPeriod -match $period) {
            $gk = '{0}|{1}|{2}' -f $period, $t.ObjectId, (Get-PeriodBucket $t.LocalTime $period)
            if (-not $targetByGfs.ContainsKey($gk)) { $targetByGfs[$gk] = $t }
        }
    }
    $mk = '{0}|{1}' -f $t.ObjectId, $t.LocalTime.ToString('yyyy-MM')
    if (-not $targetByMonth.ContainsKey($mk)) { $targetByMonth[$mk] = $t }
}

$usedTargetIds = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
$detail = foreach ($s in $source) {
    $m = $null; $how = $null; $coverage = 'None'
    # 1. Target is a copy of this source point.
    if ($s.RestorePointId -and $targetByOriginal.ContainsKey($s.RestorePointId)) { $m = $targetByOriginal[$s.RestorePointId]; $how = 'OriginalOibId' }
    # 2. Source is a copy of the target point.
    elseif ($s.OriginalOibId -and $s.OriginalOibId -ne $s.RestorePointId -and $targetById.ContainsKey($s.OriginalOibId)) { $m = $targetById[$s.OriginalOibId]; $how = 'OriginalOibId' }
    # 3. Same workload, same point in time.
    else {
        $k = '{0}|{1}' -f $s.ObjectId, $s.CreationTimeUtc
        if ($targetByTime.ContainsKey($k)) { $m = $targetByTime[$k]; $how = 'ObjectId+Time' }
    }
    if ($m) { $coverage = 'Exact' }

    # 4. Same GFS period on the target (longest period first).
    if (-not $m -and $s.LocalTime -and $s.GfsPeriod) {
        foreach ($period in 'Yearly', 'Monthly', 'Weekly') {
            if ($s.GfsPeriod -notmatch $period) { continue }
            $gk = '{0}|{1}|{2}' -f $period, $s.ObjectId, (Get-PeriodBucket $s.LocalTime $period)
            if ($targetByGfs.ContainsKey($gk)) { $m = $targetByGfs[$gk]; $how = "Gfs$period"; $coverage = 'SameGfsPeriod'; break }
        }
    }
    # 5. Only a non-GFS point in the same month (informational, not covered).
    if (-not $m -and $s.LocalTime) {
        $mk = '{0}|{1}' -f $s.ObjectId, $s.LocalTime.ToString('yyyy-MM')
        if ($targetByMonth.ContainsKey($mk)) { $m = $targetByMonth[$mk]; $how = 'SameMonth'; $coverage = 'SameMonthNonGfs' }
    }
    if ($m -and $m.RestorePointId -and $coverage -ne 'SameMonthNonGfs') { [void]$usedTargetIds.Add($m.RestorePointId) }

    $tierSet = @()
    if ($s.OnPerformanceTier) { $tierSet += 'Performance' }
    if ($s.OnCapacityTier)    { $tierSet += 'Capacity' }
    if ($s.OnArchiveTier)     { $tierSet += 'Archive' }

    [pscustomobject][ordered]@{
        WorkloadName            = $s.WorkloadName
        ObjectId                = $s.ObjectId
        CreationTimeUtc         = $s.CreationTimeUtc
        CreationTimeServerLocal = if ($s.LocalTime) { $s.LocalTime.ToString('yyyy-MM-ddTHH:mm:ss') } else { $null }
        SourceRepository        = $s.RepositoryName
        SourceJob               = $s.JobName
        # Linked | LinkedByPolicyTag | LinkedByName | NoJob | NoJob (imported) | JobNotFound | Unknown | NotCollected
        SourceJobLinkState      = $s.JobLinkState
        # The job the backup was created under (policy tag), when that job still exists.
        SourcePolicyTagJob      = $s.PolicyTagJobName
        SourcePointType         = $s.PointType
        SourceGfsPeriod         = $s.GfsPeriod
        SourceTiers             = if ($tierSet) { $tierSet -join '+' } else { 'Unknown' }
        SourceOrigin            = $s.Origin
        SourceRestorePointId    = $s.RestorePointId
        SourceStorageKey        = $s.StorageKey
        SourceBackupSizeBytes   = $s.BackupSizeBytes
        SourceBackupSizeGB      = ConvertTo-GB $s.BackupSizeBytes
        # Size of the protected workload itself (ApproxSize), not of the backup file.
        WorkloadSourceSizeBytes = $s.SourceSizeBytes
        WorkloadSourceSizeGB    = ConvertTo-GB $s.SourceSizeBytes
        SourceImmutableTillUtc  = $s.ImmutableTillUtc
        Coverage                = $coverage
        CoveredOnTarget         = ($coverage -eq 'Exact' -or $coverage -eq 'SameGfsPeriod')
        ExistsOnTarget          = ($coverage -eq 'Exact')
        MatchMethod             = $how
        TargetRepository        = if ($m) { $m.RepositoryName } else { $null }
        TargetJob               = if ($m) { $m.JobName } else { $null }
        TargetJobLinkState      = if ($m) { $m.JobLinkState } else { $null }
        TargetCreationTimeUtc   = if ($m) { $m.CreationTimeUtc } else { $null }
        TargetPointType         = if ($m) { $m.PointType } else { $null }
        TargetGfsPeriod         = if ($m) { $m.GfsPeriod } else { $null }
        TargetRestorePointId    = if ($m) { $m.RestorePointId } else { $null }
        TargetBackupSizeBytes   = if ($m) { $m.BackupSizeBytes } else { $null }
        TargetBackupSizeGB      = if ($m) { ConvertTo-GB $m.BackupSizeBytes } else { $null }
        TargetImmutableTillUtc  = if ($m) { $m.ImmutableTillUtc } else { $null }
    }
}
$detail = @($detail | Sort-Object WorkloadName, CreationTimeUtc)
$targetOnly = @($target | Where-Object { -not ($_.RestorePointId -and $usedTargetIds.Contains($_.RestorePointId)) } |
    Sort-Object WorkloadName, CreationTimeUtc |
    Select-Object WorkloadName, ObjectId, CreationTimeUtc, RepositoryName, JobName, JobLinkState, PolicyTagJobName, PointType, GfsPeriod, RestorePointId, StorageKey,
        BackupSizeBytes, @{ n = 'BackupSizeGB'; e = { ConvertTo-GB $_.BackupSizeBytes } },
        @{ n = 'WorkloadSourceSizeBytes'; e = { $_.SourceSizeBytes } }, @{ n = 'WorkloadSourceSizeGB'; e = { ConvertTo-GB $_.SourceSizeBytes } },
        ImmutableTillUtc)
#endregion

#region Summaries
function New-CoverageSummary {
    param([string]$Label, $Rows, [string]$LabelName = 'SourceTiers')
    $rows       = @($Rows)
    $covered    = @($rows | Where-Object CoveredOnTarget)
    $notCovered = @($rows | Where-Object { -not $_.CoveredOnTarget })
    [pscustomobject][ordered]@{
        $LabelName            = $Label
        Points                = $rows.Count
        Exact                 = @($rows | Where-Object Coverage -eq 'Exact').Count
        SameGfsPeriod         = @($rows | Where-Object Coverage -eq 'SameGfsPeriod').Count
        SameMonthNonGfs       = @($rows | Where-Object Coverage -eq 'SameMonthNonGfs').Count
        None                  = @($rows | Where-Object Coverage -eq 'None').Count
        NotCoveredBackupGB    = Get-SumGB $notCovered 'SourceBackupSizeBytes' 'SourceStorageKey'
        NotCoveredUnknownSize = @($notCovered | Where-Object { $null -eq $_.SourceBackupSizeBytes }).Count
        CoveredBackupGB       = Get-SumGB $covered 'SourceBackupSizeBytes' 'SourceStorageKey'
    }
}
$byTier = @($detail | Group-Object SourceTiers | Sort-Object Name | ForEach-Object { New-CoverageSummary $_.Name $_.Group })
$byTier += New-CoverageSummary 'Total' $detail

# Same totals split by the source backup's job link, so live-job data and imported/orphaned
# data can be sized separately. Rows are JobLinkState x tier placement.
$byJobLink = @($detail | Group-Object SourceJobLinkState, SourceTiers | Sort-Object Name | ForEach-Object {
    $s = New-CoverageSummary $_.Group[0].SourceTiers $_.Group
    $s | Add-Member -NotePropertyName SourceJobLinkState -NotePropertyValue $_.Group[0].SourceJobLinkState -PassThru |
        Select-Object (@('SourceJobLinkState') + @($s.PSObject.Properties.Name | Where-Object { $_ -ne 'SourceJobLinkState' }))
})
$byJobLink += @($detail | Group-Object SourceJobLinkState | Sort-Object Name | ForEach-Object {
    $s = New-CoverageSummary 'All' $_.Group
    $s | Add-Member -NotePropertyName SourceJobLinkState -NotePropertyValue $_.Name -PassThru |
        Select-Object (@('SourceJobLinkState') + @($s.PSObject.Properties.Name | Where-Object { $_ -ne 'SourceJobLinkState' }))
})

$byWorkload = $detail | Group-Object WorkloadName | ForEach-Object {
    $oids = @($_.Group | ForEach-Object ObjectId | Sort-Object -Unique)
    $notCovered = @($_.Group | Where-Object { -not $_.CoveredOnTarget })
    $latest = $_.Group | Sort-Object CreationTimeUtc -Descending | Select-Object -First 1
    [pscustomobject][ordered]@{
        WorkloadName               = $_.Name
        SourcePoints               = $_.Count
        Exact                      = @($_.Group | Where-Object Coverage -eq 'Exact').Count
        SameGfsPeriod              = @($_.Group | Where-Object Coverage -eq 'SameGfsPeriod').Count
        NotCovered                 = $notCovered.Count
        NotCoveredOnArchive        = @($notCovered | Where-Object { $_.SourceTiers -like '*Archive*' }).Count
        OldestNotCoveredUtc        = ($notCovered | Sort-Object CreationTimeUtc | Select-Object -First 1).CreationTimeUtc
        NewestNotCoveredUtc        = ($notCovered | Sort-Object CreationTimeUtc -Descending | Select-Object -First 1).CreationTimeUtc
        NotCoveredBackupGB         = Get-SumGB $notCovered 'SourceBackupSizeBytes' 'SourceStorageKey'
        LatestWorkloadSourceSizeGB = ConvertTo-GB $latest.WorkloadSourceSizeBytes
        TargetOnlyPoints           = @($targetOnly | Where-Object { $oids -contains $_.ObjectId }).Count
    }
} | Sort-Object WorkloadName
#endregion

#region Output
if (-not (Test-Path $OutputFolder)) { New-Item -ItemType Directory -Path $OutputFolder -Force | Out-Null }
# -NoTypeInformation is needed on Windows PowerShell 5.1 and obsolete (warns) on 7+.
$csvArgs = @{ Encoding = 'UTF8' }
if ($PSVersionTable.PSVersion.Major -lt 6) { $csvArgs.NoTypeInformation = $true }
$detail     | Export-Csv (Join-Path $OutputFolder "Comparison_Detail_$stamp.csv")     @csvArgs
$targetOnly | Export-Csv (Join-Path $OutputFolder "Comparison_TargetOnly_$stamp.csv") @csvArgs
$byTier     | Export-Csv (Join-Path $OutputFolder "Comparison_ByTier_$stamp.csv")     @csvArgs
$byWorkload | Export-Csv (Join-Path $OutputFolder "Comparison_ByWorkload_$stamp.csv") @csvArgs
$byJobLink  | Export-Csv (Join-Path $OutputFolder "Comparison_ByJobLink_$stamp.csv")  @csvArgs

Write-Host ''
Write-Host "Source points by tier placement, and whether '$TargetRepository' covers them:"
$byTier | Format-Table -AutoSize | Out-String -Width 220 | Write-Host
Write-Host 'The same, split by whether the source backup still belongs to a job:'
$byJobLink | Where-Object SourceTiers -eq 'All' | Format-Table -AutoSize | Out-String -Width 220 | Write-Host
Write-Host 'Sizes are logical backup-file sizes, de-duplicated per file. Capacity/archive tiers reuse blocks, so AWS usage is lower.'
Write-Host ("Workloads: {0}. Target points not used by any source point: {1}" -f @($byWorkload).Count, $targetOnly.Count)
Write-Host "Results written to $((Resolve-Path $OutputFolder).Path)"
#endregion

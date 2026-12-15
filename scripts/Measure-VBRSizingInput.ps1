#Requires -Version 5.1
<#
.SYNOPSIS
    Works out storage-calculator inputs (source size, daily change rate, data reduction and
    restore point counts) per job for one repository, from Get-VBRBackupInventory.ps1 output.

.DESCRIPTION
    Offline: runs anywhere with PowerShell, needs no Veeam module or server access.

    Per job on the chosen repository:
      SourceSizeTB         Newest SourceSizeBytes (VBR's approximate workload size) per workload,
                           summed over the workloads with a point in the change window.
      FullDataReadTB       DataSize of each of those workloads' newest full: the data actually
                           read, after skipping free and zeroed blocks. Usually below SourceSizeTB.
      DailyChangePct       Data read by increments in the last -ChangeWindowDays days (before the
                           job's newest point), per day, as a percentage of FullDataReadTB. This
                           is the pre-reduction change rate the calculator asks for. Fulls are
                           left out, since a synthetic or active full is not change.
      DataReductionPct     1 - BackupSize / DataSize over the newest fulls, i.e. how much smaller
                           the backup is than the data read. IncrementReductionPct is the same
                           for increments in the window.
      CompressionX/DedupX  From the storage's own ratios when the CSV has them (newer collector).
      Daily/Weekly/Monthly/YearlyPoints
                           Restore points currently kept per workload (median across workloads,
                           and maximum). A point flagged for several GFS periods counts once,
                           under the longest. "Daily" is every non-GFS point.

    Restore point counts show what is on disk today, not the job's retention setting: a job
    that has not run long enough to fill its yearly retention shows fewer yearlies than it
    will keep, and leftover chains from stopped jobs can show more.

    Sizes are summed once per backup file (StorageId, or BackupId + StorageFile).

    NAS restore points (JobType matching Nas*: NasBackup, NasBackupCopy) are left out, with a
    line saying how many: they have no file and no backup size of their own, and their sizes are
    per share and repository in NasStorage_*.csv. An orphaned NAS copy has an empty JobType, so
    its points stay in, with no backup or data size (their source size still counts).

    Writes Sizing_ByJob_<stamp>.csv (one row per job plus a Total row) to OutputFolder.

.PARAMETER InventoryPath
    Folders or files from Get-VBRBackupInventory.ps1. Folders are searched for
    RestorePoints_*.csv; the newest run per server is used.

.PARAMETER Repository
    Repository or SOBR name to size (wildcards allowed).

.PARAMETER ChangeWindowDays
    How many days of increments, counted back from each job's newest point, to measure the
    change rate over. Defaults to 30.

.EXAMPLE
    .\Measure-VBRSizingInput.ps1 -InventoryPath C:\temp\VbrBackupInventory -Repository "SOBR-OnPrem*"
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][string[]]$InventoryPath,
    [Parameter(Mandatory = $true)][string]$Repository,
    [string]$OutputFolder = '.',
    [ValidateRange(1, 3650)][int]$ChangeWindowDays = 30
)

$ErrorActionPreference = 'Stop'
$stamp = Get-Date -Format 'yyyyMMdd_HHmmss'

function ConvertTo-Double {
    param($Value)
    $n = [double]0
    if ([double]::TryParse([string]$Value, [System.Globalization.NumberStyles]::Float, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$n)) { return $n }
    return $null
}
function ConvertTo-TB { param($Bytes) if ($null -eq $Bytes) { return $null }; return [math]::Round($Bytes / 1TB, 2) }
function Get-Median {
    param([double[]]$Values)
    if (-not $Values -or $Values.Count -eq 0) { return $null }
    $s = @($Values | Sort-Object)
    $mid = [int][math]::Floor($s.Count / 2)
    if ($s.Count % 2) { return $s[$mid] }
    return ($s[$mid - 1] + $s[$mid]) / 2
}
# Sums a byte column once per backup file.
function Get-FileSum {
    param($Points, [string]$Property)
    $seen = @{}
    $sum  = [double]0
    foreach ($p in @($Points)) {
        if ($seen.ContainsKey($p.StorageKey)) { continue }
        $seen[$p.StorageKey] = $true
        if ($null -ne $p.$Property) { $sum += $p.$Property }
    }
    return $sum
}
function Get-RetentionClass {
    param([string]$GfsPeriod)
    if ($GfsPeriod -match 'Yearly')  { return 'Yearly' }
    if ($GfsPeriod -match 'Monthly') { return 'Monthly' }
    if ($GfsPeriod -match 'Weekly')  { return 'Weekly' }
    return 'Daily'
}

#region Load
$files = foreach ($p in $InventoryPath) {
    if (Test-Path $p -PathType Container) { Get-ChildItem -Path $p -Filter 'RestorePoints_*.csv' -File }
    elseif ((Test-Path $p -PathType Leaf) -and ((Split-Path $p -Leaf) -like 'RestorePoints_*.csv')) { Get-Item $p }
}
$files = @($files | Where-Object { $_ } |
    Group-Object { $_.BaseName -replace '^RestorePoints_', '' -replace '_\d{8}_\d{6}$', '' } |
    ForEach-Object { $_.Group | Sort-Object Name -Descending | Select-Object -First 1 })
if ($files.Count -eq 0) { throw "No RestorePoints_*.csv found in: $($InventoryPath -join ', ')" }
Write-Host "Restore point files: $(($files | ForEach-Object Name) -join ', ')"

$points = [System.Collections.Generic.List[object]]::new()
$repos  = @{}
$hasRatios = $false
$nasLeftOut = 0
$nasRepos  = @{}
foreach ($f in $files) {
    foreach ($c in Import-Csv $f.FullName) {
        $repos[$c.RepositoryName] = $true
        if ($c.RepositoryName -notlike $Repository) { continue }
        $has = { param($n) [bool]($c.PSObject.Properties[$n] -and $c.$n) }
        # NAS points (NasBackup, NasBackupCopy; 13.2.0.193) have no file and no backup size of
        # their own: their sizes are per share and repository in NasStorage_*.csv. An orphaned
        # NAS copy has an empty JobType, so its points stay in, with no backup or data size.
        if ((& $has 'JobType') -and $c.JobType -like 'Nas*') { $nasLeftOut++; $nasRepos[$c.RepositoryName] = $true; continue }
        if (-not $c.CreationTimeUtc) { continue }
        if ((& $has 'DedupRatio') -or (& $has 'CompressRatio')) { $hasRatios = $true }
        # The job's current name: the policy tag's job when the backup still carries an old name.
        $job = if (& $has 'PolicyTagJobName') { $c.PolicyTagJobName } else { $c.JobName }
        $points.Add([pscustomobject]@{
            Repository    = $c.RepositoryName
            Job           = $job
            JobLinkState  = if (& $has 'JobLinkState') { $c.JobLinkState } else { 'NotCollected' }
            Workload      = if ($c.ObjectId) { $c.ObjectId } else { $c.WorkloadName }
            WorkloadName  = $c.WorkloadName
            Time          = [datetime]::Parse($c.CreationTimeUtc, [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]'AdjustToUniversal,AssumeUniversal')
            IsFull        = ($c.PointType -eq 'Full')
            Retention     = Get-RetentionClass $c.GfsPeriod
            StorageKey    = if (& $has 'StorageId') { $c.StorageId } elseif ($c.StorageFile) { ('{0}|{1}' -f $c.BackupId, $c.StorageFile) } else { $c.RestorePointId }
            Backup        = ConvertTo-Double $c.BackupSizeBytes
            Data          = ConvertTo-Double $c.DataSizeBytes
            Source        = ConvertTo-Double $c.SourceSizeBytes
            Dedup         = if (& $has 'DedupRatio') { ConvertTo-Double $c.DedupRatio } else { $null }
            Compress      = if (& $has 'CompressRatio') { ConvertTo-Double $c.CompressRatio } else { $null }
        })
    }
}
$nasLine = $null
if ($nasLeftOut -gt 0) {
    $nasLine = "Left out $nasLeftOut NAS restore points on $((@($nasRepos.Keys | Sort-Object)) -join ', '): their sizes are per share and repository in NasStorage_*.csv."
    Write-Host $nasLine -ForegroundColor Yellow
}
if ($points.Count -eq 0) {
    $msg = "No restore points on a repository matching '$Repository'. Repositories found: $((@($repos.Keys | Sort-Object)) -join ', ')"
    if ($nasLine) { $msg += " $nasLine" }
    throw $msg
}
Write-Host ("'{0}': {1} restore points on {2}." -f $Repository, $points.Count, ((@($points.Repository | Sort-Object -Unique)) -join ', '))
if (-not $hasRatios) { Write-Host 'No DedupRatio/CompressRatio columns (older collector): only the combined data reduction is shown.' -ForegroundColor Yellow }
#endregion

#region Per job
# Calculator inputs for one set of points. Returns the row plus the raw sums the Total row needs.
function Measure-PointSet {
    param([string]$Label, $Set, [string]$LinkState)
    $set = @($Set)
    $newest = ($set | Measure-Object Time -Maximum).Maximum
    $oldest = ($set | Measure-Object Time -Minimum).Minimum
    # The window starts at the first daily (non-GFS) point kept inside it, not at "newest minus
    # N days": when retention keeps fewer days than the window, dividing by N would understate
    # change. GFS points are kept longer than the daily chain, so they don't mark its start.
    # Increments after that first point are counted, so each covers time inside the window.
    $cutoff = $newest.AddDays(-$ChangeWindowDays)
    $windowStart = ($set | Where-Object { $_.Time -ge $cutoff -and $_.Retention -eq 'Daily' } | Measure-Object Time -Minimum).Minimum
    if ($null -eq $windowStart) { $windowStart = $newest }
    $windowDays = ($newest - $windowStart).TotalDays

    $byWorkload = $set | Group-Object Workload
    $active = @($byWorkload | Where-Object { ($_.Group | Measure-Object Time -Maximum).Maximum -ge $windowStart })
    $activeIds = @{}; foreach ($w in $active) { $activeIds[$w.Name] = $true }

    # Newest source size and newest full per active workload.
    $sourceBytes = [double]0
    $latestFulls = [System.Collections.Generic.List[object]]::new()
    foreach ($w in $active) {
        $newestPoint = $w.Group | Sort-Object Time -Descending | Select-Object -First 1
        if ($null -ne $newestPoint.Source) { $sourceBytes += $newestPoint.Source }
        $full = $w.Group | Where-Object { $_.IsFull -and $_.Data -gt 0 } | Sort-Object Time -Descending | Select-Object -First 1
        if ($full) { $latestFulls.Add($full) }
    }
    $fullData   = Get-FileSum $latestFulls 'Data'
    $fullBackup = Get-FileSum $latestFulls 'Backup'

    $incs = @($set | Where-Object { -not $_.IsFull -and $_.Time -gt $windowStart -and $activeIds.ContainsKey($_.Workload) })
    $incData   = Get-FileSum $incs 'Data'
    $incBackup = Get-FileSum $incs 'Backup'
    $dailyChangeBytes = if ($windowDays -ge 1) { $incData / $windowDays } else { $null }

    # Restore points kept per workload, by retention class.
    $counts = @{}
    foreach ($cls in 'Daily', 'Weekly', 'Monthly', 'Yearly') {
        $counts[$cls] = @($byWorkload | ForEach-Object { @($_.Group | Where-Object Retention -eq $cls).Count })
    }
    $ratioMean = {
        param($Prop)
        $v = @($latestFulls | Where-Object { $_.$Prop -gt 0 } | ForEach-Object { 100 / $_.$Prop })
        if ($v.Count) { [math]::Round(($v | Measure-Object -Average).Average, 2) } else { $null }
    }

    $row = [pscustomobject][ordered]@{
        Job                   = $Label
        JobLinkState          = $LinkState
        Workloads             = @($byWorkload).Count
        ActiveWorkloads       = $active.Count
        OldestPointUtc        = $oldest.ToString('yyyy-MM-dd')
        NewestPointUtc        = $newest.ToString('yyyy-MM-dd')
        SourceSizeTB          = ConvertTo-TB $sourceBytes
        FullDataReadTB        = ConvertTo-TB $fullData
        DailyChangePct        = if ($dailyChangeBytes -and $fullData -gt 0) { [math]::Round($dailyChangeBytes / $fullData * 100, 2) } else { $null }
        DailyChangeGB         = if ($null -ne $dailyChangeBytes) { [math]::Round($dailyChangeBytes / 1GB, 1) } else { $null }
        ChangeWindowDays      = [math]::Round($windowDays, 1)
        IncrementsInWindow    = $incs.Count
        DataReductionPct      = if ($fullData -gt 0) { [math]::Round((1 - $fullBackup / $fullData) * 100, 1) } else { $null }
        IncrementReductionPct = if ($incData -gt 0) { [math]::Round((1 - $incBackup / $incData) * 100, 1) } else { $null }
        CompressionX          = & $ratioMean 'Compress'
        DedupX                = & $ratioMean 'Dedup'
        DailyPoints           = Get-Median $counts.Daily
        WeeklyPoints          = Get-Median $counts.Weekly
        MonthlyPoints         = Get-Median $counts.Monthly
        YearlyPoints          = Get-Median $counts.Yearly
        MaxDaily              = ($counts.Daily   | Measure-Object -Maximum).Maximum
        MaxWeekly             = ($counts.Weekly  | Measure-Object -Maximum).Maximum
        MaxMonthly            = ($counts.Monthly | Measure-Object -Maximum).Maximum
        MaxYearly             = ($counts.Yearly  | Measure-Object -Maximum).Maximum
        BackupOnDiskTB        = ConvertTo-TB (Get-FileSum $set 'Backup')
    }
    return [pscustomobject]@{ Row = $row; Source = $sourceBytes; FullData = $fullData; FullBackup = $fullBackup; IncData = $incData; IncBackup = $incBackup; Daily = $dailyChangeBytes }
}

$results = @($points | Group-Object Job | Sort-Object Name | ForEach-Object {
    $links = (@($_.Group.JobLinkState | Sort-Object -Unique)) -join '; '
    Measure-PointSet $_.Name $_.Group $links
})

# Total row: sizes summed per job, rates weighted by size. Point counts are left to the job rows.
$sum = { param($p) ($results | ForEach-Object { $_.$p } | Where-Object { $null -ne $_ } | Measure-Object -Sum).Sum }
$tFullData = & $sum 'FullData'; $tFullBackup = & $sum 'FullBackup'
$tIncData  = & $sum 'IncData';  $tIncBackup  = & $sum 'IncBackup'; $tDaily = & $sum 'Daily'
$total = [pscustomobject][ordered]@{
    Job = 'Total'; JobLinkState = $null
    Workloads = ($results.Row | Measure-Object Workloads -Sum).Sum
    ActiveWorkloads = ($results.Row | Measure-Object ActiveWorkloads -Sum).Sum
    OldestPointUtc = ($results.Row.OldestPointUtc | Sort-Object | Select-Object -First 1)
    NewestPointUtc = ($results.Row.NewestPointUtc | Sort-Object | Select-Object -Last 1)
    SourceSizeTB = ConvertTo-TB (& $sum 'Source')
    FullDataReadTB = ConvertTo-TB $tFullData
    DailyChangePct = if ($tFullData -gt 0) { [math]::Round($tDaily / $tFullData * 100, 2) } else { $null }
    DailyChangeGB = [math]::Round($tDaily / 1GB, 1)
    ChangeWindowDays = $ChangeWindowDays; IncrementsInWindow = ($results.Row | Measure-Object IncrementsInWindow -Sum).Sum
    DataReductionPct = if ($tFullData -gt 0) { [math]::Round((1 - $tFullBackup / $tFullData) * 100, 1) } else { $null }
    IncrementReductionPct = if ($tIncData -gt 0) { [math]::Round((1 - $tIncBackup / $tIncData) * 100, 1) } else { $null }
    CompressionX = $null; DedupX = $null
    DailyPoints = $null; WeeklyPoints = $null; MonthlyPoints = $null; YearlyPoints = $null
    MaxDaily = $null; MaxWeekly = $null; MaxMonthly = $null; MaxYearly = $null
    BackupOnDiskTB = ($results.Row | Measure-Object BackupOnDiskTB -Sum).Sum
}
$rows = @($results.Row) + $total
#endregion

#region Output
if (-not (Test-Path $OutputFolder)) { New-Item -ItemType Directory -Path $OutputFolder -Force | Out-Null }
$csvArgs = @{ Encoding = 'UTF8' }
if ($PSVersionTable.PSVersion.Major -lt 6) { $csvArgs.NoTypeInformation = $true }
$outCsv = Join-Path $OutputFolder "Sizing_ByJob_$stamp.csv"
$rows | Export-Csv $outCsv @csvArgs

$rows | Format-Table Job, ActiveWorkloads, NewestPointUtc, SourceSizeTB, FullDataReadTB, DailyChangePct, DataReductionPct,
    DailyPoints, WeeklyPoints, MonthlyPoints, YearlyPoints -AutoSize | Out-String -Width 250 | Write-Host
Write-Host "Change rate is measured over the last $ChangeWindowDays days of each job, against the data read by each active workload's newest full."
Write-Host 'Point counts are the median per workload of what is kept today, not the job retention setting.'
Write-Host "Results written to $outCsv"
#endregion

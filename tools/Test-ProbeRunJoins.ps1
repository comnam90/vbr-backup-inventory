<#
.SYNOPSIS
    Checks that a collector run's files join up, and prints what doesn't, without names.

.DESCRIPTION
    Every join docs/reading-the-export.md lists, checked on one run:
      - RestorePoints PointBackupId and BackupId, StorageFiles BackupId, and Backups
        ParentBackupId each find a Backups row
      - RestorePoints and Backups RepositoryName each find a Repositories row
      - Jobs TargetRepositoryId finds a Repositories row
      - NasStorage BackupId and ShareBackupId each find a Backups row, and its RepositoryId a
        Repositories row (#54; "no rows" on a run from before NasStorage, or with no NAS backups)
      - while the probe's NAS section exists: each NasStorage row's Bytes and ExtentDataSizeBytes
        equal the probe's GetSizeByRepository and extent DataSize, and every share and repository
        the probe shows holding bytes has a NasStorage row
      - ObjectStorageRestorePoints (#100): RepositoryId finds a Repositories row,
        MatchedRestorePointId a RestorePoints row; every row has a SobrName, and a matched row's
        SobrName is its RestorePoints row's repository. Unmatched rows are listed by reason (no
        RestorePoints row at that ObjectId and time, none on its SOBR, several on it) without
        counting as gaps: a point held only on object storage has no row to match. While the
        probe has the line, -Backup placed every point under exactly one object storage backup.
      - every Jobs row has backups, through Backups JobId, OwnJobId, OwnParentJobId,
        LinkedJobId or PolicyId
      - each RestorePoints row's CreationTimeLocal - CreationTimeUtc is a UTC offset (a whole
        quarter hour within 14 hours); the offsets are listed by month, so daylight saving and
        an imported backup's other clock show
    It prints a count for each and, for jobs with no backups, their job types (VBR's own
    labels), which is enough to tell the expected (NAS, tape, snapshot-only policies) from a
    gap. Missing columns of older runs are skipped with a note.

    NAS backups (JobType NasBackup or NasBackupCopy; with no job, an Id the probe's NAS section
    or NasStorage names, or a parent with no storage files whose share rows have none either)
    are checked too: a parent's BackupSizeBytes is the sum of its
    shares', and a NAS backup with shares but no repository is counted (#53: an orphaned copy's
    repository went unfound). While the probe's NAS section exists, each share's size is
    compared with the probe's GetSizeByRepository on its repository.

    NAS restore points (#55): while the probe's NAS section exists (runs before #57), each NAS
    backup has as many RestorePoints rows as the probe counts points, and each point the probe
    reads one by one has the row's SourceSizeBytes and times. Always: IsImmutable agrees with ImmutableTillUtc; each point has its backup's repository. Points with
    no VBR details are counted apart.

    It only reports: it exits 0 whatever it finds, and 1 only when the run can't be read. A
    test reads its counts, not its exit code.

.PARAMETER Path
    A run's zip or folder.

.EXAMPLE
    pwsh -NoProfile -File tools/Test-ProbeRunJoins.ps1 -Path lab-runs/lab-v11.zip
#>
[CmdletBinding()]
param([Parameter(Mandatory = $true)][string]$Path)
$ErrorActionPreference = 'Stop'

$item = Get-Item -LiteralPath $Path
$dir = $item.FullName
if (-not $item.PSIsContainer) {
    $dir = Join-Path ([IO.Path]::GetTempPath()) ('probe-run-' + [IO.Path]::GetFileNameWithoutExtension($item.Name) + '-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
    New-Item -ItemType Directory -Path $dir | Out-Null
    Expand-Archive -LiteralPath $item.FullName -DestinationPath $dir
}
function Csv([string]$Kind) {
    $f = Get-ChildItem -LiteralPath $dir -Recurse -Filter "${Kind}_*.csv" | Select-Object -First 1
    if ($f) { @(Import-Csv -LiteralPath $f.FullName) } else { @() }
}
function Has($rows, [string]$Col) { $rows.Count -gt 0 -and $null -ne $rows[0].PSObject.Properties[$Col] }
function Set-Of($rows, [string[]]$Cols) {
    $h = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    foreach ($c in $Cols) { if (Has $rows $c) { foreach ($r in $rows) { if ($r.$c) { [void]$h.Add([string]$r.$c) } } } }
    , $h
}

$b = Csv 'Backups'; $rp = Csv 'RestorePoints'; $sf = Csv 'StorageFiles'; $j = Csv 'Jobs'; $repo = Csv 'Repositories'
$ns = Csv 'NasStorage'
$os = Csv 'ObjectStorageRestorePoints'
$bkIds = Set-Of $b @('BackupId')
$repoNames = Set-Of $repo @('Name')
$repoIds = Set-Of $repo @('Id')
$gaps = 0

function Report([string]$What, $rows, [string]$Col, $Set) {
    if ($rows.Count -eq 0) { Write-Output ('{0,-46} no rows' -f $What); return }
    if (-not (Has $rows $Col)) { Write-Output ('{0,-46} skipped (no {1} column, an older run)' -f $What, $Col); return }
    $filled = @($rows | Where-Object { $_.$Col })
    $miss = @($filled | Where-Object { -not $Set.Contains([string]$_.$Col) })
    $script:gaps += $miss.Count
    Write-Output ('{0,-46} {1} of {2} miss' -f $What, $miss.Count, $filled.Count)
}
Report 'RestorePoints.PointBackupId -> Backups' $rp 'PointBackupId' $bkIds
Report 'RestorePoints.BackupId -> Backups' $rp 'BackupId' $bkIds
Report 'StorageFiles.BackupId -> Backups' $sf 'BackupId' $bkIds
Report 'Backups.ParentBackupId -> Backups' $b 'ParentBackupId' $bkIds
Report 'RestorePoints.RepositoryName -> Repositories' $rp 'RepositoryName' $repoNames
Report 'Backups.RepositoryName -> Repositories' $b 'RepositoryName' $repoNames
Report 'Jobs.TargetRepositoryId -> Repositories' $j 'TargetRepositoryId' $repoIds
Report 'NasStorage.BackupId -> Backups' $ns 'BackupId' $bkIds
Report 'NasStorage.ShareBackupId -> Backups' $ns 'ShareBackupId' $bkIds
Report 'NasStorage.RepositoryId -> Repositories' $ns 'RepositoryId' $repoIds

# ---- Capacity and archive tier points (#100). A row with no SobrName is the #100 symptom: its SOBR
# came from neither its object storage backup nor a match.
Report 'ObjectStorage.RepositoryId -> Repositories' $os 'RepositoryId' $repoIds
Report 'ObjectStorage.MatchedRestorePointId -> RP' $os 'MatchedRestorePointId' (Set-Of $rp @('RestorePointId'))
$osWhat = 'ObjectStorage rows with no SobrName'
if ($os.Count -eq 0) { Write-Output ('{0,-46} no rows' -f $osWhat) }
elseif (-not (Has $os 'SobrName') -or -not (Has $os 'MatchedRestorePointId')) { Write-Output ('{0,-46} skipped (no SobrName column, an older run)' -f $osWhat) }
else {
    $noSobr = @($os | Where-Object { -not $_.SobrName }).Count
    $script:gaps += $noSobr
    Write-Output ('{0,-46} {1} of {2} miss' -f $osWhat, $noSobr, $os.Count)
    $rpById = @{}; $rpByKey = @{}
    foreach ($r in $rp) {
        $rpById[[string]$r.RestorePointId] = $r
        $k = '{0}|{1}' -f $r.ObjectId, $r.CreationTimeUtc
        if (-not $rpByKey.ContainsKey($k)) { $rpByKey[$k] = [System.Collections.Generic.List[object]]::new() }
        $rpByKey[$k].Add($r)
    }
    $matchedRows = @($os | Where-Object { $_.MatchedRestorePointId -and $rpById.ContainsKey([string]$_.MatchedRestorePointId) })
    $sobrMiss = @($matchedRows | Where-Object { $_.SobrName -and $rpById[[string]$_.MatchedRestorePointId].RepositoryName -ne $_.SobrName }).Count
    $script:gaps += $sobrMiss
    Write-Output ('{0,-46} {1} of {2} miss' -f 'ObjectStorage SobrName = RP RepositoryName', $sobrMiss, $matchedRows.Count)
    $unmatched = @($os | Where-Object { -not $_.MatchedRestorePointId })
    Write-Output ('{0,-46} {1} of {2}' -f 'ObjectStorage rows with no matched point', $unmatched.Count, $os.Count)
    $reasons = @($unmatched | ForEach-Object {
        $k = '{0}|{1}' -f $_.ObjectId, $_.CreationTimeUtc
        $cands = @(if ($rpByKey.ContainsKey($k)) { $rpByKey[$k] })
        $sobrName = $_.SobrName
        $onSobr = @($cands | Where-Object { $sobrName -and $_.RepositoryName -eq $sobrName })
        if ($cands.Count -eq 0) { 'no RestorePoints row at its ObjectId and time' }
        elseif (-not $sobrName) { 'RestorePoints rows, SOBR unknown' }
        elseif ($onSobr.Count -eq 0) { 'RestorePoints rows, none on its SOBR' }
        else { 'several RestorePoints rows on its SOBR' } })
    foreach ($g in @($reasons | Group-Object | Sort-Object Count -Descending)) { Write-Output ('  {0,3}  {1}' -f $g.Count, $g.Name) }
}
# The probe's summary of the -Backup reads (#100): every point placed under exactly one backup.
$placeWhat = 'ObjectStorage points placed by -Backup'
$placeFile = Get-ChildItem -LiteralPath $dir -Recurse -Filter 'Probe_*.txt' | Select-Object -First 1
$placeLine = if ($placeFile) { [regex]::Match([IO.File]::ReadAllText($placeFile.FullName), '(?m)^Object storage points: (\d+) unfiltered, (\d+) under -Backup, (\d+) under more than one backup, (\d+) placed by -Backup') } else { $null }
if (-not $placeLine -or -not $placeLine.Success) { Write-Output ('{0,-46} skipped (no -Backup line in the probe, an older run)' -f $placeWhat) }
else {
    $total = [int]$placeLine.Groups[1].Value
    $unplaced = $total - [int]$placeLine.Groups[4].Value
    $script:gaps += $unplaced
    Write-Output ('{0,-46} {1} of {2} miss ({3} under -Backup, {4} under two backups; read the probe''s set-aside reads)' -f $placeWhat, $unplaced, $total, $placeLine.Groups[2].Value, $placeLine.Groups[3].Value)
}

# ---- Times: each point's CreationTimeLocal - CreationTimeUtc is the VBR server's UTC offset when
# the point was made, so it is a whole quarter hour within 14 hours; a point that isn't took one of
# its times from the wrong clock. Both are parsed as plain strings: [datetime] on a 'Z' time
# converts it to this machine's local time. The offsets are listed by month, local time, so a
# daylight-saving change shows as a second offset.
$timeWhat = 'RestorePoints local - UTC = a UTC offset'
if ($rp.Count -eq 0) { Write-Output ('{0,-46} no rows' -f $timeWhat) }
elseif (-not (Has $rp 'CreationTimeLocal') -or -not (Has $rp 'CreationTimeUtc')) { Write-Output ('{0,-46} skipped (no CreationTimeLocal column, an older run)' -f $timeWhat) }
else {
    $ci = [Globalization.CultureInfo]::InvariantCulture
    $plain = { param([string]$v) [datetime]::Parse($v.TrimEnd('Z'), $ci, [Globalization.DateTimeStyles]::None) }
    $timed = @($rp | Where-Object { $_.CreationTimeLocal -and $_.CreationTimeUtc })
    $offsets = @($timed | ForEach-Object {
        $local = & $plain $_.CreationTimeLocal
        [pscustomobject]@{ Month = $local.ToString('yyyy-MM', $ci); Minutes = [int][math]::Round(($local - (& $plain $_.CreationTimeUtc)).TotalMinutes) } })
    $offMiss = @($offsets | Where-Object { $_.Minutes % 15 -ne 0 -or [math]::Abs($_.Minutes) -gt 14 * 60 }).Count
    $script:gaps += $offMiss
    Write-Output ('{0,-46} {1} of {2} miss' -f $timeWhat, $offMiss, $timed.Count)
    $fmt = { param([int]$m) '{0}{1:00}:{2:00}' -f $(if ($m -lt 0) { '-' } else { '+' }), [math]::Floor([math]::Abs($m) / 60), ([math]::Abs($m) % 60) }
    foreach ($mg in @($offsets | Group-Object Month | Sort-Object Name)) {
        $parts = @($mg.Group | Group-Object Minutes | Sort-Object { [int]$_.Name } | ForEach-Object { '{0} x{1}' -f (& $fmt ([int]$_.Name)), $_.Count })
        Write-Output ('  {0}  {1}' -f $mg.Name, ($parts -join ', '))
    }
}

$joinCols = @('JobId', 'OwnJobId', 'OwnParentJobId', 'LinkedJobId', 'PolicyId')
$present = @($joinCols | Where-Object { Has $b $_ })
$jobKeys = Set-Of $b $present
$noBackups = @($j | Where-Object { -not $jobKeys.Contains([string]$_.JobId) })
Write-Output ('{0,-46} {1} of {2} have none (joined on {3})' -f 'Jobs with backups', $noBackups.Count, $j.Count, ($present -join ', '))
foreach ($g in @($noBackups | Group-Object { $t = $_.JobType; if ($_.PSObject.Properties['JobTypeName'] -and $_.JobTypeName) { $t += ' / ' + $_.JobTypeName }; $t } | Sort-Object Count -Descending)) {
    Write-Output ('  {0,3}  {1}' -f $g.Count, $g.Name)
}

# ---- NAS backups. Parents: a NAS JobType, an Id the probe's NAS section (runs before #57) or
# NasStorage names, or a job-less row whose children have no storage files. Children: rows naming
# a NAS parent.
$probeFile = Get-ChildItem -LiteralPath $dir -Recurse -Filter 'Probe_*.txt' | Select-Object -First 1
$probeText = if ($probeFile) { [IO.File]::ReadAllText($probeFile.FullName) } else { '' }
$probeNasIds = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
foreach ($m in [regex]::Matches($probeText, '(?m)^== NAS backup Id=([0-9a-fA-F-]{36})')) { [void]$probeNasIds.Add($m.Groups[1].Value) }
# The probe's NAS section, per share: its CNasBackup Id (the share's BackupId) leads a 'newest
# point' line; the GetSizeByRepository line after it has <repository Id> (<name>)=<bytes>, and the
# extents line <repository Id> (<name>) DataSize=<bytes>. Keys are '<share Id>|<repository Id>'.
# An extent's DataSize is summed per repository, as NasStorage's ExtentDataSizeBytes is.
$probeSize = @{}; $probeExtent = @{}
$cur = $null
foreach ($line in ($probeText -split "`r?`n")) {
    if ($line -match '^\s+newest point \S+ \S+: CNasBackup Id=([0-9a-fA-F-]{36})') { $cur = $Matches[1].ToLowerInvariant(); continue }
    if ($cur -and $line -match '^\s+GetSizeByRepository: (.*)$') {
        foreach ($m in [regex]::Matches($Matches[1], '([0-9a-fA-F-]{36}) \([^)]*\)=(\d+)')) { $probeSize["$cur|$($m.Groups[1].Value.ToLowerInvariant())"] = $m.Groups[2].Value }
        continue
    }
    if ($cur -and $line -match '^\s+extents: (.*)$') {
        $seen = @{}
        foreach ($m in [regex]::Matches($Matches[1], '([0-9a-fA-F-]{36}) \([^)]*\) DataSize=(\d+)')) {
            $k = "$cur|$($m.Groups[1].Value.ToLowerInvariant())"
            $probeExtent[$k] = $(if ($seen.ContainsKey($k)) { [decimal]$probeExtent[$k] + [decimal]$m.Groups[2].Value } else { [decimal]$m.Groups[2].Value })
            $seen[$k] = $true
        }
        $cur = $null
    }
}
# Runs from #57 on have no NAS probe section, so a NAS backup with no job is also found from the
# CSVs: a NasStorage BackupId, or a job-less parent with no storage files whose children (shares)
# have none either. On 13.2.0.193 that found every NAS backup the probe listed and no other; it misses a
# job-less NAS backup with no points, which no check below has anything to compare for.
$nsParentIds = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
foreach ($r in $ns) { if ($r.BackupId) { [void]$nsParentIds.Add([string]$r.BackupId) } }
$childrenOf = @{}
foreach ($r in $b) { if ($r.ParentBackupId) { $k = ([string]$r.ParentBackupId).ToLowerInvariant(); if (-not $childrenOf.ContainsKey($k)) { $childrenOf[$k] = New-Object System.Collections.Generic.List[object] }; $childrenOf[$k].Add($r) } }
$isJoblessFilelessShareParent = {
    param($Row)
    $kids = $childrenOf[([string]$Row.BackupId).ToLowerInvariant()]
    -not $Row.JobType -and -not $Row.StorageFileCount -and $kids -and -not @($kids | Where-Object { $_.StorageFileCount }).Count
}
$nasParents = @($b | Where-Object { -not $_.ParentBackupId -and ($_.JobType -like 'Nas*' -or $probeNasIds.Contains([string]$_.BackupId) -or $nsParentIds.Contains([string]$_.BackupId) -or (& $isJoblessFilelessShareParent $_)) })
$nasNote = $null
if ($nasParents.Count -eq 0) { Write-Output ('{0,-46} none' -f 'NAS backups') }
else {
    $byParent = @{}
    foreach ($r in $b) { if ($r.ParentBackupId) { if (-not $byParent.ContainsKey($r.ParentBackupId)) { $byParent[$r.ParentBackupId] = @() }; $byParent[$r.ParentBackupId] += $r } }
    $sumMiss = 0; $noRepo = 0
    foreach ($np in $nasParents) {
        # @() around the whole: $(...) unrolls one share to a lone row, which has no .Count on 5.1.
        $kids = @(if ($byParent.ContainsKey([string]$np.BackupId)) { $byParent[[string]$np.BackupId] })
        $sizes = @($kids | ForEach-Object { $_.BackupSizeBytes })
        $expected = if ($kids.Count -eq 0 -or @($sizes | Where-Object { -not $_ }).Count -gt 0) { '' } else { [string](($sizes | ForEach-Object { [decimal]$_ } | Measure-Object -Sum).Sum) }
        # Empty on both sides is right: a share of unknown size leaves the parent unknown too.
        if ($kids.Count -gt 0 -and [string]$np.BackupSizeBytes -ne $expected) { $sumMiss++ }
        if ($kids.Count -gt 0 -and -not $np.RepositoryName) { $noRepo++ }
    }
    $script:gaps += $sumMiss
    Write-Output ('{0,-46} {1} of {2} miss' -f 'NAS parent size = sum of its shares', $sumMiss, $nasParents.Count)
    Write-Output ('{0,-46} {1} of {2}' -f 'NAS backups with shares but no repository', $noRepo, $nasParents.Count)

    # Each share's size against the probe (read above).
    if ($probeSize.Count -eq 0) { Write-Output ('{0,-46} skipped (no NAS probe section)' -f 'NAS share size = probe GetSizeByRepository') }
    else {
        $repoIdByName = @{}
        foreach ($r in $repo) { if ($r.Name -and -not $repoIdByName.ContainsKey($r.Name)) { $repoIdByName[$r.Name] = ([string]$r.Id).ToLowerInvariant() } }
        $compared = 0; $miss = 0
        foreach ($np in $nasParents) {
            foreach ($k in $(if ($byParent.ContainsKey([string]$np.BackupId)) { @($byParent[[string]$np.BackupId]) } else { @() })) {
                if (-not $k.BackupSizeBytes -or -not $k.RepositoryName -or -not $repoIdByName.ContainsKey($k.RepositoryName)) { continue }
                $pk = '{0}|{1}' -f ([string]$k.BackupId).ToLowerInvariant(), $repoIdByName[$k.RepositoryName]
                if (-not $probeSize.ContainsKey($pk)) { continue }
                $compared++
                if ($probeSize[$pk] -ne [string]$k.BackupSizeBytes) { $miss++ }
            }
        }
        $script:gaps += $miss
        Write-Output ('{0,-46} {1} of {2} miss' -f 'NAS share size = probe GetSizeByRepository', $miss, $compared)
    }
}

# ---- NasStorage against the probe (#54): each row's Bytes is the probe's GetSizeByRepository for
# that share and repository, each ExtentDataSizeBytes the probe's extent DataSize, and every share
# and repository the probe shows holding bytes (for a share this run has a Backups row for) has a
# NasStorage row. Only while the probe's NAS section exists.
if ($ns.Count -eq 0) { Write-Output ('{0,-46} no rows' -f 'NasStorage = probe') }
elseif ($probeSize.Count -eq 0) { Write-Output ('{0,-46} skipped (no NAS probe section)' -f 'NasStorage = probe') }
else {
    $nsKeys = @{}; $sizeCompared = 0; $sizeMiss = 0; $extCompared = 0; $extMiss = 0
    foreach ($r in $ns) {
        $k = '{0}|{1}' -f ([string]$r.ShareBackupId).ToLowerInvariant(), ([string]$r.RepositoryId).ToLowerInvariant()
        $nsKeys[$k] = $true
        if ($probeSize.ContainsKey($k)) { $sizeCompared++; if ($probeSize[$k] -ne [string]$r.Bytes) { $sizeMiss++ } }
        if ($probeExtent.ContainsKey($k) -or $r.ExtentDataSizeBytes) {
            $extCompared++
            if (-not $probeExtent.ContainsKey($k) -or [string]$probeExtent[$k] -ne [string]$r.ExtentDataSizeBytes) { $extMiss++ }
        }
    }
    $held = @($probeSize.Keys | Where-Object { [decimal]$probeSize[$_] -gt 0 -and $bkIds.Contains($_.Split('|')[0]) })
    $noRow = @($held | Where-Object { -not $nsKeys.ContainsKey($_) })
    $script:gaps += $sizeMiss + $extMiss + $noRow.Count
    Write-Output ('{0,-46} {1} of {2} miss' -f 'NasStorage Bytes = probe GetSizeByRepository', $sizeMiss, $sizeCompared)
    Write-Output ('{0,-46} {1} of {2} miss' -f 'NasStorage ExtentDataSize = probe extent', $extMiss, $extCompared)
    Write-Output ('{0,-46} {1} of {2}' -f 'Probe bytes with no NasStorage row', $noRow.Count, $held.Count)
}

# ---- NAS restore points (#55) against the probe and their backups' rows. Rows of a NAS parent:
#   points per backup   the probe's '== NAS backup ... | points=N' count, per backup with a Backups row
#   details             each point the probe reads one by one ('newest|oldest point <Id> <local>: ...
#                       CNasBackupPoint ProtectedSize=N [Info.CreationTimeUtc=<utc> Kind=<kind>]')
#                       has its SourceSizeBytes, CreationTimeLocal and, unless Kind is Local,
#                       CreationTimeUtc; rows without VBR details (no SourceSizeBytes) are counted apart
#   IsImmutable         True needs ImmutableTillUtc after the newest NAS point (the run is no earlier);
#                       False needs it empty or past now (so it was past at run time too)
#   repository          each point's RepositoryName is its backup's Backups row's
$nasParentIds = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
foreach ($np in $nasParents) { [void]$nasParentIds.Add([string]$np.BackupId) }
$nasRp = @($rp | Where-Object { $nasParentIds.Contains([string]$_.BackupId) })
if ($nasParents.Count -eq 0) { }
elseif ($nasRp.Count -eq 0) { Write-Output ('{0,-46} no rows (a run from before #55?)' -f 'NAS restore points') }
else {
    if ($probeNasIds.Count -eq 0) { Write-Output ('{0,-46} skipped (no NAS probe section)' -f 'NAS points per backup = probe count') }
    else {
        $countMiss = 0; $countCompared = 0
        foreach ($m in [regex]::Matches($probeText, '(?m)^== NAS backup Id=([0-9a-fA-F-]{36}) .*\| points=(\d+) ')) {
            $id = $m.Groups[1].Value
            if (-not $bkIds.Contains($id)) { continue }   # left out by -BackupName
            $countCompared++
            if (@($nasRp | Where-Object { $_.BackupId -eq $id }).Count -ne [int]$m.Groups[2].Value) { $countMiss++ }
        }
        $script:gaps += $countMiss
        Write-Output ('{0,-46} {1} of {2} miss' -f 'NAS points per backup = probe count', $countMiss, $countCompared)
    }
    $withDetails = @($nasRp | Where-Object { $_.SourceSizeBytes })
    $sampled = [regex]::Matches($probeText, '(?m)^\s+(?:newest|oldest) point ([0-9a-fA-F-]{36}) (\S+): .*CNasBackupPoint ProtectedSize=(\d*)(?: Info\.CreationTimeUtc=(\S*) Kind=(\S*))?')
    $detailCompared = 0; $detailMiss = 0
    foreach ($m in $sampled) {
        $row = @($withDetails | Where-Object { $_.RestorePointId -eq $m.Groups[1].Value })[0]
        if (-not $row) { continue }
        $detailCompared++
        $ok = $row.SourceSizeBytes -eq $m.Groups[3].Value -and $row.CreationTimeLocal -eq $m.Groups[2].Value
        if ($ok -and $m.Groups[4].Success -and $m.Groups[4].Value -and $m.Groups[5].Value -ne 'Local') { $ok = $row.CreationTimeUtc -eq ($m.Groups[4].Value + 'Z') }
        if (-not $ok) { $detailMiss++ }
    }
    $script:gaps += $detailMiss
    Write-Output ('{0,-46} {1} of {2} miss' -f 'NAS point details = probe sampled point', $detailMiss, $detailCompared)
    Write-Output ('{0,-46} {1} of {2}' -f 'NAS points without VBR details', ($nasRp.Count - $withDetails.Count), $nasRp.Count)

    $utc = { param($v) [datetime]::Parse($v, [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]'AdjustToUniversal,AssumeUniversal') }
    $newest = @($nasRp | Where-Object { $_.CreationTimeUtc } | ForEach-Object { & $utc $_.CreationTimeUtc } | Sort-Object -Descending)[0]
    $now = [datetime]::UtcNow
    $immRows = @($nasRp | Where-Object { $_.IsImmutable })
    $immMiss = @($immRows | Where-Object {
        $till = if ($_.ImmutableTillUtc) { & $utc $_.ImmutableTillUtc } else { $null }
        if ($_.IsImmutable -eq 'True') { -not $till -or -not $newest -or $till -le $newest } else { $till -and $till -gt $now } }).Count
    $script:gaps += $immMiss
    Write-Output ('{0,-46} {1} of {2} miss' -f 'NAS point IsImmutable = ImmutableTillUtc', $immMiss, $immRows.Count)

    $repoByBackup = @{}
    foreach ($np in $nasParents) { $repoByBackup[([string]$np.BackupId).ToLowerInvariant()] = [string]$np.RepositoryName }
    $repoMiss = @($nasRp | Where-Object { [string]$_.RepositoryName -ne $repoByBackup[([string]$_.BackupId).ToLowerInvariant()] }).Count
    $script:gaps += $repoMiss
    Write-Output ('{0,-46} {1} of {2} miss' -f 'NAS point repository = its backup''s', $repoMiss, $nasRp.Count)
}

Write-Output ''
Write-Output "Test-ProbeRunJoins: $gaps row(s) that don't join or don't add up; $($noBackups.Count) job(s) with no backups (read their types above)."

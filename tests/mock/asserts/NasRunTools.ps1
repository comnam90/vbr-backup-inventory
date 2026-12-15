# The lab-run tools on a run with NAS backups (#53), scenario tests/mock/scenarios/NasBackups.ps1.
# Runs inside tests/Test-Collector.ps1 with $out (this scenario's output folder) and $work.
$joins = Join-Path $work 'nas-joins.console.txt'
Assert-Equal 0 (Invoke-ChildScript (Join-Path $root 'tools/Test-ProbeRunJoins.ps1') @('-Path', $out) $joins) 'Test-ProbeRunJoins exits 0 on the NAS run'
$jt = Get-Content $joins -Raw
Assert-True ($jt -match 'NAS parent size = sum of its shares\s+0 of 7 miss') 'every NAS parent size is the sum of its shares'
# NAS-Copy-01 has no shares; NAS-Copy-Orphan-02 has a share and no repository.
Assert-True ($jt -match 'NAS backups with shares but no repository\s+1 of 7') 'the NAS backup with no repository is counted'
Assert-True ($jt -match 'NAS share size = probe GetSizeByRepository\s+0 of 5 miss') 'every sized share matches the probe'
Assert-True ($jt -match 'RestorePoints\.PointBackupId -> Backups\s+0 of \d+ miss') 'points still join'
# -IncludeSizes compares sizes but not times: a run against itself has no difference either way.
$cmp = Join-Path $work 'nas-compare.console.txt'
Assert-Equal 0 (Invoke-ChildScript (Join-Path $root 'tools/Compare-ProbeRun.ps1') @('-Before', $out, '-After', $out, '-IncludeSizes') $cmp) 'Compare-ProbeRun -IncludeSizes exits 0'
Assert-True ((Get-Content $cmp -Raw) -match 'Compare-ProbeRun: 0 row difference\(s\), time columns left out') 'Compare-ProbeRun -IncludeSizes leaves only times out'
# One share's size changed: -IncludeSizes sees it and the default compare does not, and the
# NAS checks report the parent that no longer adds up and the share that no longer matches.
$mutated = Join-Path $work 'nas-mutated'
Copy-Item -LiteralPath $out -Destination $mutated -Recurse
$backupsCsv = @(Get-ChildItem -LiteralPath $mutated -Filter 'Backups_*.csv')[0].FullName
$rows = @(Import-Csv -LiteralPath $backupsCsv)
$nasParentIds = @($rows | Where-Object { -not $_.ParentBackupId -and $_.JobType -like 'Nas*' } | ForEach-Object { $_.BackupId })
# A share whose siblings are all sized, so its parent has a size to miss.
$unsizedParents = @($rows | Where-Object { $nasParentIds -contains $_.ParentBackupId -and -not $_.BackupSizeBytes } | ForEach-Object { $_.ParentBackupId })
$share = @($rows | Where-Object { $nasParentIds -contains $_.ParentBackupId -and $unsizedParents -notcontains $_.ParentBackupId })[0]
$share.BackupSizeBytes = [string]([long]$share.BackupSizeBytes + 1)
$rows | Export-Csv -LiteralPath $backupsCsv -NoTypeInformation -Encoding UTF8
$cmpPlain = Join-Path $work 'nas-compare-mutated.console.txt'
[void](Invoke-ChildScript (Join-Path $root 'tools/Compare-ProbeRun.ps1') @('-Before', $out, '-After', $mutated) $cmpPlain)
Assert-True ((Get-Content $cmpPlain -Raw) -match 'Compare-ProbeRun: 0 row difference') 'Compare-ProbeRun leaves a size change out by default'
$cmpSizes = Join-Path $work 'nas-compare-mutated-sizes.console.txt'
[void](Invoke-ChildScript (Join-Path $root 'tools/Compare-ProbeRun.ps1') @('-Before', $out, '-After', $mutated, '-IncludeSizes') $cmpSizes)
Assert-True ((Get-Content $cmpSizes -Raw) -match 'Compare-ProbeRun: 1 row difference') 'Compare-ProbeRun -IncludeSizes reports the size change'
$joinsMut = Join-Path $work 'nas-joins-mutated.console.txt'
[void](Invoke-ChildScript (Join-Path $root 'tools/Test-ProbeRunJoins.ps1') @('-Path', $mutated) $joinsMut)
$jm = Get-Content $joinsMut -Raw
Assert-True ($jm -match 'NAS parent size = sum of its shares\s+1 of 7 miss') 'the parent that no longer adds up is reported'
Assert-True ($jm -match 'NAS share size = probe GetSizeByRepository\s+1 of 5 miss') 'the share that no longer matches the probe is reported'

# NasStorage joins (#54): every row's BackupId and ShareBackupId find a Backups row, and its
# RepositoryId a Repositories row. A row pointed at a share and a repository that don't exist is
# reported by both of those checks.
Assert-True ($jt -match 'NasStorage\.BackupId -> Backups\s+0 of 7 miss') 'every NasStorage BackupId joins to a Backups row'
Assert-True ($jt -match 'NasStorage\.ShareBackupId -> Backups\s+0 of 7 miss') 'every NasStorage ShareBackupId joins to a Backups row'
Assert-True ($jt -match 'NasStorage\.RepositoryId -> Repositories\s+0 of 7 miss') 'every NasStorage RepositoryId joins to a Repositories row'
if ($run.Files.NasStorage) {
    $nsMutated = Join-Path $work 'nas-storage-mutated'
    Copy-Item -LiteralPath $out -Destination $nsMutated -Recurse
    $nsCsv = @(Get-ChildItem -LiteralPath $nsMutated -Filter 'NasStorage_*.csv')[0].FullName
    $nsRows = @(Import-Csv -LiteralPath $nsCsv)
    $nsRows[0].ShareBackupId = 'e4600000-0000-0000-0000-0000000fffff'
    $nsRows[0].RepositoryId = 'e4600000-0000-0000-0000-0000000ffffe'
    $nsRows | Export-Csv -LiteralPath $nsCsv -NoTypeInformation -Encoding UTF8
    $nsJoins = Join-Path $work 'nas-storage-joins-mutated.console.txt'
    [void](Invoke-ChildScript (Join-Path $root 'tools/Test-ProbeRunJoins.ps1') @('-Path', $nsMutated) $nsJoins)
    $nj = Get-Content $nsJoins -Raw
    Assert-True ($nj -match 'NasStorage\.ShareBackupId -> Backups\s+1 of 7 miss') 'a NasStorage share that no Backups row has is reported'
    Assert-True ($nj -match 'NasStorage\.RepositoryId -> Repositories\s+1 of 7 miss') 'a NasStorage repository that no Repositories row has is reported'
} else { Assert-True $false 'NasStorage written, for the mutated join check' }

# NasStorage against the probe (retro on #54): each row's Bytes is the probe's GetSizeByRepository
# for that share and repository, each ExtentDataSizeBytes the probe's extent DataSize, and every
# share and repository the probe shows holding bytes has a row. Then one row's Bytes is changed
# and another row (the archive backup's cache, 60000000 bytes) removed: both are reported.
Assert-True ($jt -match 'NasStorage Bytes = probe GetSizeByRepository\s+0 of 7 miss') 'every NasStorage row matches the probe size'
Assert-True ($jt -match 'NasStorage ExtentDataSize = probe extent\s+0 of 6 miss') 'every NasStorage extent size matches the probe extent'
Assert-True ($jt -match 'Probe bytes with no NasStorage row\s+0 of \d+') 'every share and repository holding bytes in the probe has a row'
if ($run.Files.NasStorage) {
    $nsProbeMut = Join-Path $work 'nas-storage-probe-mutated'
    Copy-Item -LiteralPath $out -Destination $nsProbeMut -Recurse
    $nsProbeCsv = @(Get-ChildItem -LiteralPath $nsProbeMut -Filter 'NasStorage_*.csv')[0].FullName
    $nsProbeRows = @(Import-Csv -LiteralPath $nsProbeCsv)
    $sizeRow = @($nsProbeRows | Where-Object { $_.Role -eq 'Target;Cache;Extent' })[0]
    $sizeRow.Bytes = [string]([long]$sizeRow.Bytes + 1)
    $nsProbeRows = @($nsProbeRows | Where-Object { $_.Role -ne 'Cache;Extent' })
    $nsProbeRows | Export-Csv -LiteralPath $nsProbeCsv -NoTypeInformation -Encoding UTF8
    $nsProbeOut = Join-Path $work 'nas-storage-probe-mutated.console.txt'
    [void](Invoke-ChildScript (Join-Path $root 'tools/Test-ProbeRunJoins.ps1') @('-Path', $nsProbeMut) $nsProbeOut)
    $np = Get-Content $nsProbeOut -Raw
    Assert-True ($np -match 'NasStorage Bytes = probe GetSizeByRepository\s+1 of 6 miss') 'a NasStorage size that no longer matches the probe is reported'
    Assert-True ($np -match 'Probe bytes with no NasStorage row\s+1 of \d+') 'a share and repository holding bytes with no row is reported'
} else { Assert-True $false 'NasStorage written, for the probe comparison' }

# Compare-ProbeRun keys NasStorage rows on ShareBackupId + RepositoryId (retro on #54): BackupId
# repeats on every share and repository, so rows keyed on it paired up in file order. The same rows
# in reverse order are no difference; one row's Role changed is one.
if ($run.Files.NasStorage) {
    $nsOrder = Join-Path $work 'nas-storage-reordered'
    Copy-Item -LiteralPath $out -Destination $nsOrder -Recurse
    $nsOrderCsv = @(Get-ChildItem -LiteralPath $nsOrder -Filter 'NasStorage_*.csv')[0].FullName
    $nsOrderRows = @(Import-Csv -LiteralPath $nsOrderCsv)
    [array]::Reverse($nsOrderRows)
    $nsOrderRows | Export-Csv -LiteralPath $nsOrderCsv -NoTypeInformation -Encoding UTF8
    $cmpOrder = Join-Path $work 'nas-storage-reordered.console.txt'
    [void](Invoke-ChildScript (Join-Path $root 'tools/Compare-ProbeRun.ps1') @('-Before', $out, '-After', $nsOrder, '-IncludeVolatile') $cmpOrder)
    $co = Get-Content $cmpOrder -Raw
    Assert-True ($co -match 'NasStorage: 7 -> 7 rows; 0 changed, 0 added, 0 removed \(key ShareBackupId\+RepositoryId\)') 'Compare-ProbeRun pairs reordered NasStorage rows on share and repository'
    Assert-True ($co -match 'Compare-ProbeRun: 0 row difference') 'reordered NasStorage rows are no difference'
    $nsOrderRows[0].Role = 'Target'
    $nsOrderRows | Export-Csv -LiteralPath $nsOrderCsv -NoTypeInformation -Encoding UTF8
    $cmpRole = Join-Path $work 'nas-storage-role.console.txt'
    [void](Invoke-ChildScript (Join-Path $root 'tools/Compare-ProbeRun.ps1') @('-Before', $out, '-After', $nsOrder, '-IncludeVolatile') $cmpRole)
    Assert-True ((Get-Content $cmpRole -Raw) -match 'NasStorage: 7 -> 7 rows; 1 changed') 'a changed NasStorage role is one changed row'
} else { Assert-True $false 'NasStorage written, for the Compare-ProbeRun key check' }

# NAS restore points against the probe (retro on #55): per NAS backup, as many RestorePoints rows
# as the probe counts points; each point the probe reads one by one has the row's source size and
# times; IsImmutable agrees with ImmutableTillUtc; each point's repository is its backup's. Then
# one row is removed, one size changed, one still-locked point marked not immutable and one
# point's repository changed: each check reports its one.
Assert-True ($jt -match 'NAS points per backup = probe count\s+0 of 7 miss') 'every NAS backup has as many point rows as the probe counts'
Assert-True ($jt -match 'NAS point details = probe sampled point\s+0 of \d+ miss') 'every sampled NAS point matches the probe'
Assert-True ($jt -match 'NAS points without VBR details\s+2 of 12') 'NAS points with no details are counted: share-b and the point the bulk read missed'
Assert-True ($jt -match 'NAS point IsImmutable = ImmutableTillUtc\s+0 of 10 miss') 'every NAS point''s IsImmutable agrees with its lock date'
Assert-True ($jt -match 'NAS point repository = its backup''s\s+0 of 12 miss') 'every NAS point has its backup''s repository'
$rpMut = Join-Path $work 'nas-points-mutated'
Copy-Item -LiteralPath $out -Destination $rpMut -Recurse
$rpCsv = @(Get-ChildItem -LiteralPath $rpMut -Filter 'RestorePoints_*.csv')[0].FullName
$rpRows = @(Import-Csv -LiteralPath $rpCsv)
@($rpRows | Where-Object { $_.RestorePointId -eq 'e4600000-0000-0000-0000-000000000022' })[0].SourceSizeBytes = '1'
@($rpRows | Where-Object { $_.RestorePointId -eq 'e4600000-0000-0000-0000-000000000035' })[0].IsImmutable = 'False'
@($rpRows | Where-Object { $_.RestorePointId -eq 'e4600000-0000-0000-0000-000000000063' })[0].RepositoryName = 'Repo-Local-01'
$rpRows = @($rpRows | Where-Object { $_.RestorePointId -ne 'e4600000-0000-0000-0000-000000000023' })
$rpRows | Export-Csv -LiteralPath $rpCsv -NoTypeInformation -Encoding UTF8
$rpMutOut = Join-Path $work 'nas-points-mutated.console.txt'
[void](Invoke-ChildScript (Join-Path $root 'tools/Test-ProbeRunJoins.ps1') @('-Path', $rpMut) $rpMutOut)
$pm = Get-Content $rpMutOut -Raw
Assert-True ($pm -match 'NAS points per backup = probe count\s+1 of 7 miss') 'a NAS backup missing a point row is reported'
Assert-True ($pm -match 'NAS point details = probe sampled point\s+1 of \d+ miss') 'a NAS point size that no longer matches the probe is reported'
Assert-True ($pm -match 'NAS point IsImmutable = ImmutableTillUtc\s+1 of 9 miss') 'a locked NAS point read not immutable is reported'
Assert-True ($pm -match 'NAS point repository = its backup''s\s+1 of 11 miss') 'a NAS point with another repository than its backup''s is reported'

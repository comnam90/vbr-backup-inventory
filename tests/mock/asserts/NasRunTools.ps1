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

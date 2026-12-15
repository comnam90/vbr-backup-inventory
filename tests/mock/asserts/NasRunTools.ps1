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

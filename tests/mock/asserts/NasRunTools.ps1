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

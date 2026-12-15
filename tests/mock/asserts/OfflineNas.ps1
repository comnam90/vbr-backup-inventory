# The offline scripts on the NasBackups output (#56). Measure leaves out rows whose JobType is
# Nas* (they have no file or size of their own; their sizes are in NasStorage_*.csv) and says how
# many; an orphaned NAS copy has an empty JobType, so its points stay in. On a repository holding
# only NAS points it still stops with "No restore points", and that line comes with it. Compare
# keeps NAS points: a NAS copy's points keep their source's time, so they pair Exact.
# Runs inside tests/Test-Collector.ps1 with $run, $out, $work.

$nasRows = @($run.Rp)
$nasCountOn = { param([string]$Repo) @($nasRows | Where-Object { $_.RepositoryName -eq $Repo -and $_.JobType -like 'Nas*' }).Count }
Assert-Equal 6 (& $nasCountOn 'Repo-Local-01') 'mock data: Repo-Local-01 holds 6 job-linked NAS points'
Assert-Equal 2 (& $nasCountOn 'Vault-Archive-01') 'mock data: Vault-Archive-01 holds 2 job-linked NAS points'

# Measure on a repository holding NAS and other points.
$sizeOut = Join-Path $work 'sizing-nas'
$sizeConsole = Join-Path $work 'sizing-nas.console.txt'
$exit = Invoke-ChildScript (Join-Path $root 'scripts/Measure-VBRSizingInput.ps1') @('-InventoryPath', $out,
    '-Repository', 'Repo-Local-01', '-OutputFolder', $sizeOut) $sizeConsole
Assert-Equal 0 $exit 'Measure exits 0 on a repository holding NAS and other points'
$sizeText = Get-Content $sizeConsole -Raw
Assert-True ($sizeText -match 'Left out 6 NAS restore points on Repo-Local-01') 'Measure says how many job-linked NAS points it left out'
Assert-True ($sizeText -match 'NasStorage_\*\.csv') 'Measure says the NAS sizes are in NasStorage_*.csv'
$sizing = @(Get-ChildItem -Path $sizeOut -Filter 'Sizing_ByJob_*.csv' -ErrorAction SilentlyContinue)
Assert-Equal 1 $sizing.Count 'Measure writes Sizing_ByJob on NAS output'
if ($sizing.Count -eq 1) {
    # The blank job is the orphaned NAS copy's point (empty JobType): it stays in, with no backup or data size.
    $sizingRows = @(Import-Csv $sizing[0].FullName)
    Assert-Equal @('', 'Job-Agent-01', 'Job-AHV-01', 'Orphan-VM-Old', 'Total') @($sizingRows | ForEach-Object Job) 'Sizing_ByJob has no NAS job, and keeps the orphaned NAS copy''s point'
    # Its point (NAS-Copy-Gone-01, JobNotFound) has a source size but no backup or data size, so
    # it adds to SourceSizeTB only, as the README says. Its 100 bytes round to 0 TB, so the inputs
    # are pinned on the row Measure reads.
    $orphanPoint = @($nasRows | Where-Object { $_.RepositoryName -eq 'Repo-Local-01' -and -not $_.JobType })
    Assert-Equal @('e4600000-0000-0000-0000-000000000073') @($orphanPoint | ForEach-Object RestorePointId) 'mock data: one orphaned NAS copy point on Repo-Local-01'
    Assert-Equal @('100', '', '') @($orphanPoint[0].SourceSizeBytes, $orphanPoint[0].BackupSizeBytes, $orphanPoint[0].DataSizeBytes) 'mock data: the orphaned point has a source size and no backup or data size'
    $orphanRow = @($sizingRows | Where-Object { $_.Job -eq '' })[0]
    Assert-Equal @('1', '0', '0') @($orphanRow.Workloads, $orphanRow.FullDataReadTB, $orphanRow.BackupOnDiskTB) 'the orphaned NAS copy''s point is sized with no backup or data size'
} else { Get-Content $sizeConsole | Write-Host }

# Measure on a repository holding only NAS points.
$archConsole = Join-Path $work 'sizing-nas-archive.console.txt'
$exit = Invoke-ChildScript (Join-Path $root 'scripts/Measure-VBRSizingInput.ps1') @('-InventoryPath', $out,
    '-Repository', 'Vault-Archive-01', '-OutputFolder', (Join-Path $work 'sizing-nas-archive')) $archConsole
Assert-True ($exit -ne 0) 'Measure stops on a repository holding only NAS points'
$archText = Get-Content $archConsole -Raw
Assert-True ($archText -match 'No restore points') 'Measure says there are no restore points to size'
Assert-True ($archText -match 'Left out 2 NAS restore points on Vault-Archive-01') 'the stop says how many NAS points it left out'

# Compare keeps NAS points: share-a's copies on Repo-Copy-01 pair Exact.
$cmpOut = Join-Path $work 'compare-nas'
$cmpConsole = Join-Path $work 'compare-nas.console.txt'
$exit = Invoke-ChildScript (Join-Path $root 'scripts/Compare-VBRBackupInventory.ps1') @('-InventoryPath', $out,
    '-SourceRepository', 'Repo-Local-01', '-TargetRepository', 'Repo-Copy-01', '-OutputFolder', $cmpOut) $cmpConsole
Assert-Equal 0 $exit 'Compare exits 0 on NAS output'
$detail = @(Get-ChildItem -Path $cmpOut -Filter 'Comparison_Detail_*.csv' -ErrorAction SilentlyContinue)
Assert-Equal 1 $detail.Count 'Compare writes Comparison_Detail on NAS output'
if ($detail.Count -eq 1) {
    $shareA = @(Import-Csv $detail[0].FullName | Where-Object { $_.WorkloadName -eq '\\nas-01\share-a' -and $_.CreationTimeUtc -in @('2026-11-01T04:17:00Z', '2026-11-03T04:17:00Z') })
    Assert-Equal @('Exact', 'Exact') @($shareA | ForEach-Object Coverage) 'a NAS share''s copied points read Coverage Exact'
} else { Get-Content $cmpConsole | Write-Host }

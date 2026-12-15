# The console summary printed at the end of a run (#19): BackupSizeGB counts each backup file
# (StorageId) once, since every point in a shared file reports the whole file's size. A point
# whose StorageId is empty counts on its own. Point counts still count every point.
# Runs inside tests/Test-Collector.ps1 with $run, $ids and $console (the run's console output).

# One summary row per repository line under the table's header, parsed into numbers.
$summaryRows = @{}
$inTable = $false
foreach ($line in @(Get-Content $console)) {
    if ($line -match '^Repository\s+Points\s') { $inTable = $true; continue }
    if (-not $inTable -or $line -match '^-') { continue }
    if ($line -notmatch '\S') { if ($summaryRows.Count) { break } else { continue } }
    $cells = @($line -split '\s+' | Where-Object { $_ })
    $summaryRows[$cells[0]] = [pscustomobject]@{ Points = [int]$cells[1]; BackupSizeGB = [double]$cells[-1] }
}

# Each repository's name as a restore point row on it gives it: a shared-file point (the copy
# repository), the orphaned backup's point and vm-app-01's full (the SOBR).
$repoName = @{}
foreach ($k in @(@('Copy', $ids.PointSharedA), @('Local', $ids.PointOrphan), @('Sobr', $ids.PointAppFull))) {
    $repoName[$k[0]] = (Find-Row $run.Rp 'RestorePointId' $k[1]).RepositoryName
}

$copy = $summaryRows[$repoName.Copy]
Assert-True ($null -ne $copy) 'the summary has a line for the copy repository'
if ($copy) {
    # Default world: 21 + 19 GiB, one file per point. Here: one 10 GiB file shared by two points
    # (10, not 20), and two files with no readable Id (4 + 3, not merged into one).
    Assert-Equal 6 $copy.Points 'the copy repository counts every point, shared file or not'
    Assert-Equal ([double]57) $copy.BackupSizeGB 'the copy repository BackupSizeGB counts the shared file once and each Id-less file on its own'
}

# Repositories where every point has its own file keep their default totals.
foreach ($r in @(@{ Key = 'Local'; Gb = [double]26 }, @{ Key = 'Sobr'; Gb = [double]78 })) {
    Assert-Equal $r.Gb $summaryRows[$repoName[$r.Key]].BackupSizeGB "$($r.Key) BackupSizeGB, one file per point, unchanged"
}

# The CSV keeps one row per point, each with the shared file's StorageId and full size.
foreach ($p in @($ids.PointSharedA, $ids.PointSharedB)) {
    Assert-Row (Find-Row $run.Rp 'RestorePointId' $p) ([ordered]@{
        StorageId = $ids.StorageShared; BackupSizeBytes = '10737418240' }) "RestorePoints row of shared-file point $p"
}
Assert-Row (Find-Row $run.Rp 'RestorePointId' $ids.PointNoIdA) ([ordered]@{
    StorageId = $null; BackupSizeBytes = '4294967296' }) 'RestorePoints row of a point whose file Id is unreadable'

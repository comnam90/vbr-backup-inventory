# The console summary printed at the end of a run (#19): BackupSizeGB counts each backup file
# once, since every point in a shared file reports the whole file's size. A file is keyed on
# StorageId, else BackupId + StorageFile, as the offline scripts key it. Point counts still
# count every point.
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
foreach ($r in @(@{ Key = 'Copy'; Point = $ids.PointSharedA }, @{ Key = 'Local'; Point = $ids.PointOrphan },
                 @{ Key = 'Sobr'; Point = $ids.PointAppFull })) {
    $repoName[$r.Key] = (Find-Row $run.Rp 'RestorePointId' $r.Point).RepositoryName
}

$copy = $summaryRows[$repoName.Copy]
Assert-True ($null -ne $copy) 'the summary has a line for the copy repository'
if ($copy) {
    # Default world: 21 + 19 GiB, one file per point. Here: one 10 GiB file shared by two points
    # (10, not 20), and two files with no readable Id (4 + 3, not merged into one), the 4 GiB
    # one holding two points (4, not 8).
    Assert-Equal 7 $copy.Points 'the copy repository counts every point, shared file or not'
    Assert-Equal ([double]57) $copy.BackupSizeGB 'the copy repository BackupSizeGB counts each file once, with or without a readable Id'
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
foreach ($p in @($ids.PointNoIdA, $ids.PointNoIdA2)) {
    Assert-Row (Find-Row $run.Rp 'RestorePointId' $p) ([ordered]@{
        StorageId = $null; StorageFile = 'Job-VM-SharedD2026-11-08T220000_NOID.vib'; BackupSizeBytes = '4294967296'
    }) "RestorePoints row of point $p, whose file Id is unreadable"
}

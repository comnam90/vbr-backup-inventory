# -BackupName on NAS backups (#53), scenario tests/mock/scenarios/NasBackups-NameFilter.ps1: only
# NAS-Backup-01 and its two shares get rows; NAS-Copy-Orphan-01, which protects the same share-a,
# gets none.
$p1 = 'e4600000-0000-0000-0000-000000000001'
$nas = @($run.Backups | Where-Object { $_.BackupId -like 'e4600000-*' })
Assert-Equal @($p1, 'e4600000-0000-0000-0000-000000000010', 'e4600000-0000-0000-0000-0000000000a2') @($nas | ForEach-Object BackupId) 'only the matching NAS backup and its shares have rows'
Assert-Equal @($p1, $p1) @($nas | Where-Object { $_.ParentBackupId } | ForEach-Object ParentBackupId) 'its share rows name it as their parent'
Assert-Equal $null (Find-Row $run.Backups 'BackupId' 'e4600000-0000-0000-0000-000000000042') 'a share of a backup that does not match has no row'
Assert-Equal $null (Find-Row $run.Backups 'BackupId' $ids.BackupVm) 'a listed backup that does not match has no row'
# The first row is a NAS row, so it must carry every column (Export-Csv takes the header from it).
Assert-HeaderStartsWith $run.Files.Backups @('VbrServer', 'JobName', 'JobType', 'JobTypeName', 'JobId', 'JobLinkState') 'Backups'
foreach ($c in 'PointsRead', 'RetentionSource', 'PolicyId', 'StorageFileCount', 'BackupSizeBytes', 'WorkloadCount', 'OwnJobId', 'LinkedJobId') {
    Assert-True ((Get-CsvHeader $run.Files.Backups) -contains $c) "Backups header keeps $c with a NAS row first"
}

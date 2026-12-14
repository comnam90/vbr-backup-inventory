# Mock data: storage files of backups whose restore points can't be read (StorageFiles_*.csv).
# The SQL plug-in backup is refused by Get-VBRRestorePoint; GetAllStorages() still returns its
# files with size and tier flags (docs/vbr-sdk-notes.md, Which Backup a Point Belongs To).

$GB = [int64]1073741824
$null = New-MockStorage -Id $ids.StorageSqlFull -BackupId $ids.BackupSql -CreationUtc '2026-11-01T23:00:00Z' `
    -FilePath 'host-sql-01_db_2026-11-01.vbk' -BackupSize (12 * $GB) -DataSize (24 * $GB) -DedupRatio 80 -CompressRatio 60
$null = New-MockStorage -Id $ids.StorageSqlLog -BackupId $ids.BackupSql -CreationUtc '2026-11-02T23:00:00Z' `
    -FilePath 'host-sql-01_db_2026-11-02.vlb' -BackupSize (1 * $GB) -DataSize (2 * $GB) -DedupRatio 95 -CompressRatio 70

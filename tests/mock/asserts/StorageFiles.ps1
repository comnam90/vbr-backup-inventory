# StorageFiles_*.csv: one row per storage file of a backup whose PointsRead isn't Yes (spec #27,
# ticket #41), keyed on BackupId + StorageId.
# Runs inside tests/Test-Collector.ps1 with $run (Get-MockRun) and $ids (MockIds.ps1).

$sfHeader = @('VbrServer', 'BackupId', 'StorageId', 'StorageCreationUtc', 'IsFull', 'GfsPeriod',
    'OnPerformanceTier', 'OnCapacityTier', 'OnArchiveTier', 'IsEncrypted', 'IsImmutable', 'ImmutableTillUtc',
    'BackupSizeBytes', 'DataSizeBytes', 'ObjectId')
Assert-HeaderStartsWith $run.Files.StorageFiles $sfHeader 'StorageFiles'
if ($run.Files.StorageFiles) { Assert-Equal $sfHeader @(Get-CsvHeader $run.Files.StorageFiles) 'StorageFiles header has no other columns' }

# SQL plug-in backup (RefusedPlugin): both its files. The full's lock date is in the future, so
# it reads immutable although CStorage.IsImmutable is False. The log file has no lock date, so
# IsImmutable is empty (a file's lock date can be missing on a locked file), and an all-zero
# ObjectId, also empty.
Assert-Row (Find-Row $run.StorageFiles 'StorageId' $ids.StorageSqlFull) ([ordered]@{
    VbrServer = 'vbr-mock-01'; BackupId = $ids.BackupSql; StorageCreationUtc = '2026-11-01T23:00:00Z'; IsFull = 'True'
    GfsPeriod = 'None'; OnPerformanceTier = 'True'; OnCapacityTier = 'False'; OnArchiveTier = 'False'
    IsEncrypted = 'False'; IsImmutable = 'True'; ImmutableTillUtc = '2099-01-01T00:00:00Z'
    BackupSizeBytes = '12884901888'; DataSizeBytes = '25769803776'; ObjectId = $ids.WlSqlDb
}) 'SQL full file'
Assert-Row (Find-Row $run.StorageFiles 'StorageId' $ids.StorageSqlLog) ([ordered]@{
    VbrServer = 'vbr-mock-01'; BackupId = $ids.BackupSql; StorageCreationUtc = '2026-11-02T23:00:00Z'; IsFull = 'False'
    GfsPeriod = 'None'; OnPerformanceTier = 'True'; OnCapacityTier = 'False'; OnArchiveTier = 'False'
    IsEncrypted = 'False'; IsImmutable = $null; ImmutableTillUtc = $null
    BackupSizeBytes = '1073741824'; DataSizeBytes = '2147483648'; ObjectId = $null
}) 'SQL log file'

# Plug-in backup copy: the refused parent's GetAllStorages() also lists its child's files; each
# file appears once, under the child that holds it (the child takes the parent's RefusedPlugin).
Assert-Row (Find-Row $run.StorageFiles 'StorageId' $ids.StoragePcFull) ([ordered]@{
    BackupId = $ids.BackupPlugCopyWk; StorageCreationUtc = '2026-11-10T02:00:00Z'; IsFull = 'True'; GfsPeriod = 'None'
    OnPerformanceTier = 'True'; OnCapacityTier = 'True'; OnArchiveTier = 'False'; IsEncrypted = 'False'
    IsImmutable = 'False'; ImmutableTillUtc = '2020-01-01T00:00:00Z'
    BackupSizeBytes = '10737418240'; DataSizeBytes = '21474836480'; ObjectId = $null
}) 'copy full, also copied to the capacity tier, lock date passed'
Assert-Row (Find-Row $run.StorageFiles 'StorageId' $ids.StoragePcCap) ([ordered]@{
    BackupId = $ids.BackupPlugCopyWk; IsFull = 'False'
    OnPerformanceTier = 'False'; OnCapacityTier = 'True'; OnArchiveTier = 'False'
    BackupSizeBytes = '2147483648'; DataSizeBytes = '4294967296'
}) 'copy file moved to the capacity tier'
Assert-Row (Find-Row $run.StorageFiles 'StorageId' $ids.StoragePcArch) ([ordered]@{
    BackupId = $ids.BackupPlugCopyWk; StorageCreationUtc = '2026-10-31T02:00:00Z'; IsFull = 'True'; GfsPeriod = 'Monthly'
    OnPerformanceTier = 'False'; OnCapacityTier = 'False'; OnArchiveTier = 'True'; IsEncrypted = 'True'
    IsImmutable = $null; ImmutableTillUtc = $null
}) 'copy monthly file on the archive tier, encrypted'
# Unreadable values: sizes throw and the lock date property is missing. Empty cells, row kept.
Assert-Row (Find-Row $run.StorageFiles 'StorageId' $ids.StoragePcBad) ([ordered]@{
    BackupId = $ids.BackupPlugCopyWk; StorageCreationUtc = '2026-11-12T02:00:00Z'; OnPerformanceTier = 'True'
    IsImmutable = $null; ImmutableTillUtc = $null; BackupSizeBytes = $null; DataSizeBytes = $null
}) 'copy file whose size and lock date cannot be read'

# Each file once, and only for backups whose restore points weren't read: none for readable
# backups, none for Broken-Files-01 (its files can't be listed) or ahv-vm-02 (no files).
Assert-Equal @($run.StorageFiles | ForEach-Object StorageId | Sort-Object -Unique).Count @($run.StorageFiles).Count 'each storage file appears once'
$sfBackups = @($run.StorageFiles | ForEach-Object BackupId | Sort-Object -Unique)
Assert-Equal @($ids.BackupSql, $ids.BackupPlugCopyWk) $sfBackups 'storage files only for backups whose points were not read'
Assert-Equal 6 @($run.StorageFiles).Count 'StorageFiles rows: 2 SQL + 4 copy worker files'

# The plug-in copy's Backups rows: both RefusedPlugin, WorkloadCount empty. The parent's summary
# covers the child's 4 files; total size is empty because one file's size can't be read.
Assert-Row (Find-Row $run.Backups 'BackupId' $ids.BackupPlugCopy) ([ordered]@{
    JobType = 'PluginBackupCopyPolicy'; JobLinkState = 'NoJob'; ParentBackupId = $null; PointsRead = 'RefusedPlugin'
    StorageFileCount = '4'; BackupSizeBytes = $null; FullFileCount = '2'
    OldestFileTime = '2026-10-31T02:00:00Z'; NewestFileTime = '2026-11-12T02:00:00Z'; WorkloadCount = $null
}) 'plug-in backup copy parent'
Assert-Row (Find-Row $run.Backups 'BackupId' $ids.BackupPlugCopyWk) ([ordered]@{
    ParentBackupId = $ids.BackupPlugCopy; PointsRead = 'RefusedPlugin'
    StorageFileCount = '4'; BackupSizeBytes = $null; FullFileCount = '2'; WorkloadCount = $null
}) 'plug-in backup copy worker child'

# Locked imported backups (#43): no known way to list their files yet (#22), so they add no
# rows, and every row keeps its BackupId key.
Assert-Equal 0 @($run.StorageFiles | Where-Object { -not $_.BackupId }).Count 'no storage file row without a BackupId'

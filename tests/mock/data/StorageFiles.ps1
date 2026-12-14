# Mock data: storage files of backups whose restore points can't be read (StorageFiles_*.csv).
# The SQL plug-in backup is refused by Get-VBRRestorePoint; GetAllStorages() still returns its
# files with size and tier flags (docs/vbr-sdk-notes.md, Which Backup a Point Belongs To).

$GB = [int64]1073741824
$null = New-MockStorage -Id $ids.StorageSqlFull -BackupId $ids.BackupSql -CreationUtc '2026-11-01T23:00:00Z' `
    -FilePath 'host-sql-01_db_2026-11-01.vbk' -BackupSize (12 * $GB) -DataSize (24 * $GB) -DedupRatio 80 -CompressRatio 60 `
    -ImmutableTillUtc '2099-01-01T00:00:00Z' -ObjectId $ids.WlSqlDb
$null = New-MockStorage -Id $ids.StorageSqlLog -BackupId $ids.BackupSql -CreationUtc '2026-11-02T23:00:00Z' `
    -FilePath 'host-sql-01_db_2026-11-02.vlb' -BackupSize (1 * $GB) -DataSize (2 * $GB) -DedupRatio 95 -CompressRatio 70

# Plug-in backup copy (ticket #41): a listed PluginBackupCopyPolicy parent with no job (its job
# isn't found, 13.2.0.193 lab) and its Oracle RMAN copy worker child, which isn't listed. VBR
# refuses the parent's restore points; the files are on the child, and the parent's
# GetAllStorages() lists them too, so each must still appear once.
$null = New-MockBackup -Listed -Id $ids.BackupPlugCopy -Name 'Copy-Plugin-01' -JobType 'PluginBackupCopyPolicy' `
    -RepositoryId $ids.Sobr -IsTruePerVmContainer $true `
    -RefuseMessage 'Unable to get restore points: the backup is encrypted or created by an enterprise application plug-in.'
$null = New-MockBackup -Id $ids.BackupPlugCopyWk -Name 'Copy-Plugin-01 - host-ora-01' -JobType 'OracleRMANBackupCopyWorker' `
    -RepositoryId $ids.Sobr -ParentBackupId $ids.BackupPlugCopy
Add-MockMethod (Get-MockBackupById $ids.BackupPlugCopy) 'GetAllStorages' ([scriptblock]::Create(
    "foreach (`$s in `$global:MockVbr.StoragesByBackup['$($ids.BackupPlugCopyWk)']) { `$s }"))

# A full also copied to the capacity tier (shadow on Cap-Object-01), with a lock date that has passed.
$null = New-MockStorage -Id $ids.StoragePcFull -BackupId $ids.BackupPlugCopyWk -CreationUtc '2026-11-10T02:00:00Z' `
    -FilePath 'host-ora-01_2026-11-10.vab' -IsFull $true -BackupSize (10 * $GB) -DataSize (20 * $GB) `
    -ImmutableTillUtc '2020-01-01T00:00:00Z' -ShadowOn $ids.CapExtent -ShadowId $ids.StoragePcShadow
# Moved to the capacity tier.
$null = New-MockStorage -Id $ids.StoragePcCap -BackupId $ids.BackupPlugCopyWk -CreationUtc '2026-11-11T02:00:00Z' `
    -FilePath 'host-ora-01_2026-11-11.vab' -Internal $false -External $true -BackupSize (2 * $GB) -DataSize (4 * $GB)
# Monthly GFS full on the archive tier, encrypted.
$null = New-MockStorage -Id $ids.StoragePcArch -BackupId $ids.BackupPlugCopyWk -CreationUtc '2026-10-31T02:00:00Z' `
    -FilePath 'host-ora-01_2026-10-31.vab' -IsFull $true -Internal $false -Frozen $true -GfsPeriod 'Monthly' `
    -IsEncrypted $true -BackupSize (10 * $GB) -DataSize (20 * $GB)
# A file whose sizes throw and which has no lock date property (an older build).
$bad = New-MockStorage -Id $ids.StoragePcBad -BackupId $ids.BackupPlugCopyWk -CreationUtc '2026-11-12T02:00:00Z' `
    -FilePath 'host-ora-01_2026-11-12.vab'
$bad.PSObject.Properties.Remove('ImmutableTillUtc')
$bad.Stats = New-Object MockVbr.ThrowingStats

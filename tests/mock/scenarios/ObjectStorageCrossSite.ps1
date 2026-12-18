# Object storage points that ObjectId + CreationTimeUtc alone can't place (#100). A point's own
# BackupId matches no backup; Get-VBRSOBRObjectStorageRestorePoint -Backup returns it under its
# Get-VBRSOBRObjectStorageBackup entry, whose RepositoryId is the SOBR's Id (13.1.2.57, 13.2.0.193).
# - A backup copy keeps its source point's CreationTimeUtc, so vm-app-01's full on SOBR-Main and
#   its copy on SOBR-Vault share ObjectId + time, and both are offloaded to their capacity tier.
# - A point held only on object storage: no RestorePoints row has its ObjectId + time.
$GB = [int64]1073741824

$null = New-MockBackup -Listed -Id $ids.BackupCrossCopy -Name 'Job-Copy-Cross' -JobType 'BackupSync' -TypeToString 'Backup Copy' `
    -JobId $ids.JobCopy -RepositoryId $ids.VaultPerfExtent -BackupPolicyTag $ids.JobCopy
$null = New-MockStorage -Id (Get-MockStorageId $ids.PointCrossCopy) -BackupId $ids.BackupCrossCopy -CreationUtc '2026-11-02T02:00:00Z' `
    -FilePath 'vm-app-01D2026-11-01T220000_XSIT.vbk' -BackupSize (21 * $GB) -DataSize (52 * $GB) -DedupRatio 50 -CompressRatio 80 `
    -ShadowOn $ids.VaultCapExtent -ShadowId $ids.StorageCrossShadow
$null = New-MockPoint -Id $ids.PointCrossCopy -BackupId $ids.BackupCrossCopy -StorageId (Get-MockStorageId $ids.PointCrossCopy) `
    -Name 'vm-app-01' -ObjectId $ids.WlApp -CreationUtc '2026-11-01T22:00:00Z' -Type 'Full' -OriginalOibId $ids.PointAppFull -ApproxSize (100 * $GB)

$global:MockVbr.ObjectStorageBackups.Add([pscustomobject][ordered]@{ Id = [guid]$ids.BackupObjStoreVault; Name = 'Job-Copy-Cross'; JobId = [guid]::Empty; RepositoryId = [guid]$ids.SobrVault })
$global:MockVbr.ObjectStoragePoints.Add([pscustomobject][ordered]@{
    Id = [guid]$ids.OsPointCross; BackupId = [guid]'b1000000-0000-0000-0000-000000000ac9'; Name = 'vm-app-01'; ObjectId = [guid]$ids.WlApp
    CreationTime = ConvertTo-MockUtc '2026-11-01T22:00:00Z'; Type = 'Full'; IsCapacity = $true; IsArchive = $false; IsCorrupted = $false })
$global:MockVbr.ObjectStoragePointBackup[$ids.OsPointCross] = $ids.BackupObjStoreVault
$global:MockVbr.ObjectStoragePoints.Add([pscustomobject][ordered]@{
    Id = [guid]$ids.OsPointOnly; BackupId = [guid]$ids.OsPointBackup; Name = 'vm-app-01'; ObjectId = [guid]$ids.WlApp
    CreationTime = ConvertTo-MockUtc '2025-12-01T22:00:00Z'; Type = 'Full'; IsCapacity = $true; IsArchive = $false; IsCorrupted = $false })
$global:MockVbr.ObjectStoragePointBackup[$ids.OsPointOnly] = $ids.BackupObjStore

# ObjectStorageCrossSite, plus an object storage backup on SOBR-Main whose -Backup read returns
# other backups' points, as Get-VBRRestorePoint -Backup does for an empty backup (13.1.2.57): every
# point but one on SOBR-Vault, so not all of them. Trusting it would make every point it returns
# ambiguous, or put SOBR-Vault's points on SOBR-Main.
. (Join-Path $PSScriptRoot 'ObjectStorageCrossSite.ps1')
$global:MockVbr.ObjectStoragePoints.Add([pscustomobject][ordered]@{
    Id = [guid]$ids.OsPointVaultOnly; BackupId = [guid]'b1000000-0000-0000-0000-000000000ac9'; Name = 'vm-app-01'; ObjectId = [guid]$ids.WlApp
    CreationTime = ConvertTo-MockUtc '2025-11-01T22:00:00Z'; Type = 'Full'; IsCapacity = $true; IsArchive = $false; IsCorrupted = $false })
$global:MockVbr.ObjectStoragePointBackup[$ids.OsPointVaultOnly] = $ids.BackupObjStoreVault
$global:MockVbr.ObjectStorageBackups.Add([pscustomobject][ordered]@{ Id = [guid]$ids.BackupObjStoreAll; Name = 'Job-Empty'; JobId = [guid]::Empty; RepositoryId = [guid]$ids.Sobr })
$global:MockVbr.ObjectStorageReturnsAll[$ids.BackupObjStoreAll] = @($ids.OsPointCap, $ids.OsPointArch, $ids.OsPointOnly, $ids.OsPointCross)

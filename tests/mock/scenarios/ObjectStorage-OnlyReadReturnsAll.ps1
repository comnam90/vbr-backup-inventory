# ObjectStorageCrossSite, plus an object storage backup on SOBR-Main whose -Backup read returns
# every point, while the real backups' reads throw: no other read overlaps it. Trusting it would
# put the SOBR-Vault copy's point on SOBR-Main and match it to the source point there.
. (Join-Path $PSScriptRoot 'ObjectStorageCrossSite.ps1')
$global:MockVbr.ObjectStorageBackups.Add([pscustomobject][ordered]@{ Id = [guid]$ids.BackupObjStoreAll; Name = 'Job-Empty'; JobId = [guid]::Empty; RepositoryId = [guid]$ids.Sobr })
$global:MockVbr.ObjectStorageReturnsAll[$ids.BackupObjStoreAll] = $true
$global:MockVbr.ObjectStorageReadThrows[$ids.BackupObjStore] = $true
$global:MockVbr.ObjectStorageReadThrows[$ids.BackupObjStoreVault] = $true

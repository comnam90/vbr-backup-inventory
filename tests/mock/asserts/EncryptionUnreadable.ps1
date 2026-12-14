# Encryption-Unreadable scenario (#38): vm-db-01's full has an unreadable IsEncrypted.
# Runs inside tests/Test-Collector.ps1 with $run (Get-MockRun) and $ids (MockIds.ps1).

Assert-Row (Find-Row $run.Rp 'RestorePointId' $ids.PointDbFull) ([ordered]@{ IsEncrypted = $null }) 'point whose flag is unreadable'
Assert-Row (Find-Row $run.Rp 'RestorePointId' $ids.PointDbInc1) ([ordered]@{ IsEncrypted = 'True' }) 'sibling point still read'
Assert-Equal 12 $run.Rp.Count 'every restore point still exported'
Assert-Row (Find-Row $run.Backups 'BackupId' $ids.BackupVmDb) ([ordered]@{ StorageFileCount = '2'; EncryptionRollup = $null; EncryptedFileCount = $null }) 'child with an unreadable file flag'
Assert-Row (Find-Row $run.Backups 'BackupId' $ids.BackupVm) ([ordered]@{ StorageFileCount = '6'; EncryptionRollup = $null; EncryptedFileCount = $null }) 'parent covering that file'
Assert-Row (Find-Row $run.Backups 'BackupId' $ids.BackupVmApp) ([ordered]@{ EncryptionRollup = 'None'; EncryptedFileCount = '0' }) 'other child unaffected'

# -BackupName on the fallback path (scenario EmptyBackupFallback-NameFilter): the empty backup's
# read returns every point, yet none is kept, and only that backup has a Backups row.
Assert-True ($run.Probe -match '==== Restore point path: per-backup fallback') 'fallback path'
Assert-Equal 0 @($run.Rp).Count 'no restore points kept'
Assert-Equal @($ids.BackupVaultEmpty) @($run.Backups | ForEach-Object BackupId) 'only the matching backup has a Backups row'
Assert-Row (Find-Row $run.Backups 'BackupId' $ids.BackupVaultEmpty) ([ordered]@{ PointsRead = 'Yes' }) 'the matching empty backup reads Yes'

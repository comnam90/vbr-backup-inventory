# -BackupName on the sweep path (scenario Sweep-NameFilter): the filter matches only an empty
# backup, so no other backup's point may leak in, and only that backup has a Backups row.
Assert-True ($run.Probe -match '==== Restore point path: sweep') 'sweep path'
Assert-Equal 0 @($run.Rp).Count 'no restore points kept'
Assert-Equal @($ids.BackupVaultEmpty) @($run.Backups | ForEach-Object BackupId) 'only the matching backup has a Backups row'
Assert-Row (Find-Row $run.Backups 'BackupId' $ids.BackupVaultEmpty) ([ordered]@{ PointsRead = 'Yes' }) 'the matching empty backup reads Yes'

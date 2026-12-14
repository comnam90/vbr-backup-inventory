# Backups_*.csv in the Sweep-OmitsRefused scenario: the unscoped call succeeded without the
# refused backups' points (13.2.0.193), so each listed backup it left out that holds files, or
# whose files can't be listed, is read on its own and gets its per-backup PointsRead.
# Runs inside tests/Test-Collector.ps1 with $run (Get-MockRun) and $ids (MockIds.ps1).

Assert-Row (Find-Row $run.Backups 'BackupId' $ids.BackupSql) ([ordered]@{
    JobType = 'MSSQLPluginBackup'; PointsRead = 'RefusedPlugin'
    StorageFileCount = '2'; BackupSizeBytes = '13958643712'; FullFileCount = '1'
}) 'SQL plug-in backup the sweep left out: RefusedPlugin'
Assert-Row (Find-Row $run.Backups 'BackupId' $ids.BackupBroken) ([ordered]@{
    BackupName = 'Broken-Files-01'; PointsRead = 'Error' }) 'backup with unreadable points and files: Error'
Assert-True (@($run.Log | Where-Object { $_ -match 'read every point in one call \(sweep\): \d+ points; [1-9]\d* backups with files but no points read on their own' }).Count -eq 1) 'log counts the backups read on their own'

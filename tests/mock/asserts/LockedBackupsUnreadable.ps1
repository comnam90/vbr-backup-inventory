# Get-VBREncryptedBackup throws (tests/mock/scenarios/LockedBackups-Unreadable.ps1): the run
# completes, Backups is still written, and it has no Locked row.
# Runs inside tests/Test-Collector.ps1 with $run (Get-MockRun) and $ids (MockIds.ps1).
Assert-True (@($run.Calls) -contains 'Get-VBREncryptedBackup') 'Get-VBREncryptedBackup was called'
Assert-True ($null -ne (Find-Row $run.Backups 'BackupId' $ids.BackupVm)) 'Backups still written'
Assert-Equal 0 @($run.Backups | Where-Object { $_.PointsRead -eq 'Locked' }).Count 'no Locked row when the cmdlet throws'

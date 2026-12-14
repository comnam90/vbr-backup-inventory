# -BackupName applies to Locked rows (scenario tests/mock/scenarios/LockedBackups-NameFilter.ps1):
# Locked-Import-01 matches and keeps its row, Locked-Import-02 doesn't.
$lockedRows = @($run.Backups | Where-Object { $_.PointsRead -eq 'Locked' })
Assert-Equal @($ids.BackupLocked1) @($lockedRows | ForEach-Object BackupId) 'only the matching locked backup has a row'
Assert-True ($null -ne (Find-Row $run.Backups 'BackupId' $ids.BackupVm)) 'a matching listed backup still has a row'
Assert-Equal $null (Find-Row $run.Backups 'BackupId' $ids.BackupOrphan) 'a listed backup that does not match has no row'

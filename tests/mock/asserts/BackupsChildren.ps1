# Backups_*.csv PointsRead on hypervisor plug-in parents (spec #27 review), scenario
# tests/mock/scenarios/BackupChildren.ps1.
# Runs inside tests/Test-Collector.ps1 with $run (Get-MockRun) and $ids (MockIds.ps1).

# Refused, and no child to read through: Error, not empty.
Assert-Row (Find-Row $run.Backups 'BackupId' $ids.BackupAhvEmpty) ([ordered]@{ PointsRead = 'Error' }) 'refused AHV parent with no children'

# Every child's read failed: the parent reads Error too, and each child its own Error.
Assert-Row (Find-Row $run.Backups 'BackupId' $ids.BackupAhvAllBad) ([ordered]@{ PointsRead = 'Error' }) 'AHV parent whose children all failed'
foreach ($kid in @($ids.BackupAhvBadVm1, $ids.BackupAhvBadVm2)) {
    Assert-Row (Find-Row $run.Backups 'BackupId' $kid) ([ordered]@{ PointsRead = 'Error'; ParentBackupId = $ids.BackupAhvAllBad }) "failed AHV child $kid"
}

# Some children read and one didn't: the parent stays Yes (default world, unchanged).
Assert-Row (Find-Row $run.Backups 'BackupId' $ids.BackupAhv) ([ordered]@{ PointsRead = 'Yes' }) 'AHV parent with one readable child'
Assert-Row (Find-Row $run.Backups 'BackupId' $ids.BackupAhvVm2) ([ordered]@{ PointsRead = 'Error' }) 'its failed child'

# Children come from GetAllChildBackupsIncludingThis() as well as FindChildBackups(): a child
# only the first returns gets its own row, under its parent.
Assert-Row (Find-Row $run.Backups 'BackupId' $ids.BackupHiddenKid) ([ordered]@{
    BackupName = 'Job-VM-Daily - vm-hidden-01'; ParentBackupId = $ids.BackupVm; JobName = 'Job-VM-Daily'; PointsRead = 'Yes' }) 'child found only by GetAllChildBackupsIncludingThis'
Assert-Equal 1 @($run.Backups | Where-Object { $_.BackupId -eq $ids.BackupVm }).Count 'the parent itself appears once'

# Chain format on backup copy jobs of every copy JobType: the mock's Legacy / SingleStorage state.
foreach ($b in @($ids.BackupCopyWorker, $ids.BackupCopySync)) {
    Assert-Row (Find-Row $run.Backups 'BackupId' $b) ([ordered]@{
        ChainFormat = 'SingleFile'; PerVmStateRaw = 'Legacy (JobLvl backup is not TruePerVm container); SingleStorage (SplitState by actual backup)'
    }) "chain format of copy backup $b"
}

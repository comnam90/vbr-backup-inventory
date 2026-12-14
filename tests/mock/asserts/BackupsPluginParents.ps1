# Backups_*.csv PointsRead on hypervisor plug-in parents (spec #27 review), scenario
# tests/mock/scenarios/PluginParents.ps1.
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

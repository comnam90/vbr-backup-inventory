# Hypervisor plug-in parents whose points can't be read through any child (spec #27 review), on
# top of tests/mock/data: a refused AHV parent with no children, and one whose every child's
# read fails. Both must read PointsRead Error.
$refused = 'Unable to get restore points: the backup is encrypted or created by an enterprise application plug-in.'
$null = New-MockBackup -Listed -Id $ids.BackupAhvEmpty -Name 'Job-AHV-Empty' -JobType 'VmbApiPolicyTempJob' -JobId $ids.JobAhv `
    -RepositoryId $ids.RepoLocal -RefuseMessage $refused
$null = New-MockBackup -Listed -Id $ids.BackupAhvAllBad -Name 'Job-AHV-AllBad' -JobType 'VmbApiPolicyTempJob' -JobId $ids.JobAhv `
    -RepositoryId $ids.RepoLocal -RefuseMessage $refused
foreach ($kid in @($ids.BackupAhvBadVm1, $ids.BackupAhvBadVm2)) {
    $null = New-MockBackup -Id $kid -Name "Job-AHV-AllBad - $kid" -JobType 'VmbApiPolicyTempJob' -JobId $ids.JobAhv `
        -RepositoryId $ids.RepoLocal -ParentBackupId $ids.BackupAhvAllBad -RefuseMessage 'Mock child read failure.'
}

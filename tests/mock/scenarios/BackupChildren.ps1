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

# A per-VM child of Job-VM-Daily that only GetAllChildBackupsIncludingThis() returns (not
# listed, and FindChildBackups() misses it). It still gets a Backups row.
$null = New-MockBackup -Id $ids.BackupHiddenKid -Name 'Job-VM-Daily - vm-hidden-01' -JobType 'Backup' -JobName 'Job-VM-Daily' `
    -RepositoryId $ids.PerfExtent -ParentBackupId $ids.BackupVm -BackupPolicyTag $ids.JobVm
$hiddenId = $ids.BackupHiddenKid
$vmParent = Get-MockBackupById $ids.BackupVm
Add-MockMethod $vmParent 'FindChildBackups' ([scriptblock]::Create(
    "`$id = [string]`$this.Id; foreach (`$b in `$global:MockVbr.AllBackups) { if ([string]`$b.ParentBackupId -eq `$id -and [string]`$b.Id -ne '$hiddenId') { `$b } }"))
Add-MockMethod $vmParent 'GetAllChildBackupsIncludingThis' {
    $this
    $id = [string]$this.Id
    foreach ($b in $global:MockVbr.AllBackups) { if ([string]$b.ParentBackupId -eq $id) { $b } }
}

# Top-level backups of backup copy jobs whose JobType is a copy worker or a legacy periodic copy
# (spec #27: chain format is filled for VM backup and backup copy jobs).
$null = New-MockBackup -Listed -Id $ids.BackupCopyWorker -Name 'Job-Copy-01\Worker' -JobType 'SimpleBackupCopyWorker' `
    -JobId $ids.JobCopyWorker -RepositoryId $ids.RepoCopy
$null = New-MockBackup -Listed -Id $ids.BackupCopySync -Name 'Job-Copy-Legacy-01' -JobType 'BackupSync' `
    -JobId $ids.JobCopyLegacy -RepositoryId $ids.RepoCopy

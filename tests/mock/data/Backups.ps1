# Mock data: backup objects (Backups_*.csv; also the job and repository context of every
# restore point). Shapes follow docs/vbr-sdk-notes.md (Backup Nesting, Job Links).

$empty = [string][guid]::Empty

# Per-machine VM backup on SOBR-Main: a listed parent and one child per VM. The children name
# the performance extent, which the collector resolves up to the SOBR.
$null = New-MockBackup -Listed -Id $ids.BackupVm -Name 'Job-VM-Daily' -JobType 'PerVmParentBackup' -JobId $ids.JobVm `
    -RepositoryId $ids.Sobr -BackupPolicyTag $ids.JobVm -IsTruePerVmContainer $true -Extra @{ VmCount = 2 }
$null = New-MockBackup -Id $ids.BackupVmApp -Name 'Job-VM-Daily - vm-app-01' -JobType 'Backup' -JobId $empty -JobName 'Job-VM-Daily' `
    -RepositoryId $ids.PerfExtent -ParentBackupId $ids.BackupVm -BackupPolicyTag $ids.JobVm
$null = New-MockBackup -Id $ids.BackupVmDb -Name 'Job-VM-Daily - vm-db-01' -JobType 'Backup' -JobId $empty -JobName 'Job-VM-Daily' `
    -RepositoryId $ids.PerfExtent -ParentBackupId $ids.BackupVm -BackupPolicyTag $ids.JobVm

# Backup copy of Job-VM-Daily on Repo-Copy-01. Its job is disabled.
$null = New-MockBackup -Listed -Id $ids.BackupCopy -Name 'Job-Copy-01' -JobType 'SimpleBackupCopyPolicy' -JobId $ids.JobCopy `
    -RepositoryId $ids.RepoCopy -BackupPolicyTag $ids.JobCopy -IsTruePerVmContainer $true

# Imported agent backup: all-zero JobId, IsImported, policy tag still names Job-Agent-01.
$null = New-MockBackup -Listed -Id $ids.BackupImported -Name 'Imported-Agent-01' -JobType 'EpAgentBackup' -JobId $empty `
    -RepositoryId $ids.RepoLocal -BackupPolicyTag $ids.JobAgent -IsImported $true

# Orphaned backup: its JobId names a job that was deleted.
$null = New-MockBackup -Listed -Id $ids.BackupOrphan -Name 'Orphan-VM-Old' -JobType 'Backup' -JobId $ids.JobDeleted `
    -RepositoryId $ids.RepoLocal -BackupPolicyTag $ids.JobDeleted

# SQL plug-in backup: Get-VBRRestorePoint refuses it (its files are in StorageFiles.ps1).
$null = New-MockBackup -Listed -Id $ids.BackupSql -Name 'Policy-SQL-01\host-sql-01 db backup (Repo-Local-01)' -JobType 'MSSQLPluginBackup' `
    -JobId $ids.JobSqlHost -RepositoryId $ids.RepoLocal -BackupPolicyTag $ids.JobSqlHost `
    -RefuseMessage 'Unable to get restore points: the backup is encrypted or created by an enterprise application plug-in.'

# Tape backup: the collector skips it.
$null = New-MockBackup -Listed -Id $ids.BackupTape -Name 'Tape-Weekly' -JobType 'BackupToTape' -IsTapeBackup $true

# What Get-VBRSOBRObjectStorageBackup lists: JobId all zeros (VBR 13.1), so its points are
# matched back on ObjectId + CreationTimeUtc.
$global:MockVbr.ObjectStorageBackups.Add([pscustomobject][ordered]@{ Id = [guid]$ids.BackupObjStore; Name = 'Job-VM-Daily'; JobId = [guid]::Empty; RepositoryId = [guid]$ids.CapExtent })

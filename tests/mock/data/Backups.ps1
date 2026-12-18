# Mock data: backup objects (Backups_*.csv; also the job and repository context of every
# restore point). Shapes follow docs/vbr-sdk-notes.md (Backup Nesting, Job Links).

$empty = [string][guid]::Empty

# Per-machine VM backup on SOBR-Main: a listed parent and one child per VM. The children name
# the performance extent, which the collector resolves up to the SOBR.
# TypeToString is the console's job type label (JobTypeName); the children keep the default.
$null = New-MockBackup -Listed -Id $ids.BackupVm -Name 'Job-VM-Daily' -JobType 'PerVmParentBackup' -TypeToString 'VMware Backup' -JobId $ids.JobVm `
    -RepositoryId $ids.Sobr -BackupPolicyTag $ids.JobVm -IsTruePerVmContainer $true -Extra @{ VmCount = 2 }
$null = New-MockBackup -Id $ids.BackupVmApp -Name 'Job-VM-Daily - vm-app-01' -JobType 'Backup' -JobId $empty -JobName 'Job-VM-Daily' `
    -RepositoryId $ids.PerfExtent -ParentBackupId $ids.BackupVm -BackupPolicyTag $ids.JobVm
$null = New-MockBackup -Id $ids.BackupVmDb -Name 'Job-VM-Daily - vm-db-01' -JobType 'Backup' -JobId $empty -JobName 'Job-VM-Daily' `
    -RepositoryId $ids.PerfExtent -ParentBackupId $ids.BackupVm -BackupPolicyTag $ids.JobVm

# Backup copy of Job-VM-Daily on Repo-Copy-01. Its job is disabled.
$null = New-MockBackup -Listed -Id $ids.BackupCopy -Name 'Job-Copy-01' -JobType 'SimpleBackupCopyPolicy' -TypeToString 'Backup Copy' -JobId $ids.JobCopy `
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

# What Get-VBRSOBRObjectStorageBackup lists: JobId all zeros and RepositoryId the SOBR's Id
# (13.1.2.57, 13.2.0.193). Its points are matched back on ObjectId + CreationTimeUtc.
$global:MockVbr.ObjectStorageBackups.Add([pscustomobject][ordered]@{ Id = [guid]$ids.BackupObjStore; Name = 'Job-VM-Daily'; JobId = [guid]::Empty; RepositoryId = [guid]$ids.Sobr })

# Agent backup: an EpAgentBackup parent and its EpAgentManagement child. Get-VBRBackup lists the
# child too, with IsChildBackup False although ParentBackupId is set (seen on 13.2.0.193). The
# parent's GetAllStorages() also returns the child's files, so each must be counted once.
$null = New-MockBackup -Listed -Id $ids.BackupAgent -Name 'Job-Agent-01' -JobType 'EpAgentBackup' -JobId $ids.JobAgent `
    -RepositoryId $ids.RepoLocal -BackupPolicyTag $ids.JobAgent
$agentChild = New-MockBackup -Listed -Id $ids.BackupAgentHost -Name 'Job-Agent-01 - host-agent-01' -JobType 'EpAgentManagement' `
    -JobName 'Job-Agent-01' -RepositoryId $ids.RepoLocal -ParentBackupId $ids.BackupAgent -BackupPolicyTag $ids.JobAgent
$agentChild.IsChildBackup = $false
Add-MockMethod (Get-MockBackupById $ids.BackupAgent) 'GetAllStorages' ([scriptblock]::Create(
    "foreach (`$s in `$global:MockVbr.StoragesByBackup['$($ids.BackupAgentHost)']) { `$s }"))

# A backup whose restore points and storage files both fail to read (not a plug-in refusal).
$broken = New-MockBackup -Listed -Id $ids.BackupBroken -Name 'Broken-Files-01' -JobType 'Backup' -RepositoryId $ids.RepoLocal `
    -RefuseMessage 'The backup metadata could not be read.'
Add-MockMethod $broken 'GetAllStorages' { throw 'Storage metadata unavailable.' }
# Its chain format can't be read either, and it isn't a per-machine container (#39).
Add-MockMethod $broken 'GetPerVmState' { throw 'Per-VM state unavailable.' }
# Its child backups can't be listed either: both child calls throw. The child backup sample
# (S3, #80) says so rather than reporting no child.
Add-MockMethod $broken 'FindChildBackups' { throw 'Child list unavailable.' }
Add-MockMethod $broken 'GetAllChildBackupsIncludingThis' { throw 'Child list unavailable.' }

# Retention (#37). Detached backups: JobId all zeros, not imported, the policy tag names a job
# that still exists. One former job is listed (Job-Copy-01); the other only CBackupJob::Get finds.
$null = New-MockBackup -Listed -Id $ids.BackupDetached -Name 'Job-Copy-01 (detached)' -JobType 'SimpleBackupCopyPolicy' `
    -RepositoryId $ids.RepoCopy -BackupPolicyTag $ids.JobCopy
$null = New-MockBackup -Listed -Id $ids.BackupDetachedGet -Name 'Job-VM-Former' -JobType 'Backup' `
    -RepositoryId $ids.RepoLocal -BackupPolicyTag $ids.JobFormer
# Linked Proxmox backup: its JobId matches a GetAll job.
$null = New-MockBackup -Listed -Id $ids.BackupProxmox -Name 'Job-Proxmox-01' -JobType 'VmbApiPolicyTempJob' -TypeToString 'Proxmox Backup' `
    -JobId $ids.JobProxmox -RepositoryId $ids.RepoLocal -VmbApiPlatform $true
# No TypeToString on the backup: JobTypeName falls back to its job's ('Proxmox Backup').
(Get-MockBackupById $ids.BackupProxmox).PSObject.Properties.Remove('TypeToString')
# Unknown even when the policy tag names a live job (spec #27): an AHV backup with no JobId, and
# a plug-in backup copy whose job isn't found.
$null = New-MockBackup -Listed -Id $ids.BackupAhvNoJob -Name 'Job-AHV-01 (no job Id)' -JobType 'VmbApiPolicyTempJob' -TypeToString 'Nutanix AHV Backup' `
    -RepositoryId $ids.RepoLocal -BackupPolicyTag $ids.JobAhv -VmbApiPlatform $true
$null = New-MockBackup -Listed -Id $ids.BackupPluginCopy -Name 'Copy-SQL-01' -JobType 'PluginBackupCopyPolicy' -JobId $ids.JobDeleted `
    -RepositoryId $ids.RepoCopy -BackupPolicyTag $ids.JobCopy

# Locked imported backups (#43): Get-VBREncryptedBackup returns them, Get-VBRBackup doesn't.
# VBRImportedEncryptedBackup as read on 13.1.2.57 and 13.2.0.193: Id, Name, Path, IsMetaV2,
# SupportMasterKey. Path isn't mapped to a column. Synthetic values.
$global:MockVbr.EncryptedBackups.Add((New-MockObject ([ordered]@{
    Id = [guid]$ids.BackupLocked1; Name = 'Locked-Import-01'; Path = 'Locked-Import-01'; IsMetaV2 = $true; SupportMasterKey = $false })))
$global:MockVbr.EncryptedBackups.Add((New-MockObject ([ordered]@{
    Id = [guid]$ids.BackupLocked2; Name = 'Locked-Import-02'; Path = ''; IsMetaV2 = $false; SupportMasterKey = $true })))

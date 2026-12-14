# Shared world for the restore point sweep scenarios (Sweep*, EmptyBackupFallback), on top of
# tests/mock/data. Not a scenario of its own. Synthetic names and Ids.
$GB = [int64]1073741824

# An empty backup copy on SOBR-Main (a Vault in the lab case): no restore points of its own.
$null = New-MockBackup -Listed -Id $ids.BackupVaultEmpty -Name 'Copy-Vault-Empty' -JobType 'SimpleBackupCopyPolicy' -TypeToString 'Backup Copy' `
    -JobId $ids.JobCopy -RepositoryId $ids.Sobr -BackupPolicyTag $ids.JobCopy

# Tape-held backups as read on 13.1.2.57: IsTapeBackup False, the SOURCE job's JobType, no
# repository, not listed by Get-VBRBackup (reached only through their points). One parent's
# JobId is the tape job's Id; its child's JobId is empty, so only the parent check catches it.
$null = New-MockBackup -Id $ids.BackupTapeVm -Name 'Job-VM-Daily on Tape' -JobType 'PerVmParentBackup' -TypeToString 'VMware Backup' `
    -JobId $ids.JobTape -RepositoryId $ids.RepoMissing
$null = New-MockBackup -Id $ids.BackupTapeVmKid -Name 'Job-VM-Daily on Tape - vm-app-01' -JobType 'Backup' `
    -RepositoryId $ids.RepoMissing -ParentBackupId $ids.BackupTapeVm
$null = New-MockStorage -Id $ids.StorageTapeVmOwn -BackupId $ids.BackupTapeVm -CreationUtc '2026-11-08T03:00:00Z' `
    -FilePath 'tape-meta-01.vbm' -BackupSize (1 * $GB) -DataSize (1 * $GB)
$null = New-MockStorage -Id ('e1' + $ids.PointTapeVm.Substring(2)) -BackupId $ids.BackupTapeVmKid -CreationUtc '2026-11-08T03:05:00Z' `
    -FilePath 'vm-app-01-tape-01.vbk' -BackupSize (20 * $GB) -DataSize (50 * $GB)
$null = New-MockPoint -Id $ids.PointTapeVm -BackupId $ids.BackupTapeVmKid -StorageId ('e1' + $ids.PointTapeVm.Substring(2)) `
    -Name 'vm-app-01' -ObjectId $ids.WlTape -CreationUtc '2026-11-08T03:00:00Z' -Type 'Full'

# The other tape-held parent names a live, non-tape job: only Get-VBRTapeBackup's Id marks it.
$null = New-MockBackup -Id $ids.BackupTapePx -Name 'Job-Proxmox-01 on Tape' -JobType 'VmbApiPolicyTempJob' -TypeToString 'Proxmox Backup' `
    -JobId $ids.JobProxmox -RepositoryId $ids.RepoMissing
$null = New-MockBackup -Id $ids.BackupTapePxKid -Name 'Job-Proxmox-01 on Tape - px-vm-01' -JobType 'VmbApiPolicyTempJob' `
    -JobId $ids.JobProxmox -RepositoryId $ids.RepoMissing -ParentBackupId $ids.BackupTapePx
$null = New-MockStorage -Id ('e1' + $ids.PointTapePx.Substring(2)) -BackupId $ids.BackupTapePxKid -CreationUtc '2026-11-09T03:05:00Z' `
    -FilePath 'px-vm-01-tape-01.vbk' -BackupSize (5 * $GB) -DataSize (9 * $GB)
$null = New-MockPoint -Id $ids.PointTapePx -BackupId $ids.BackupTapePxKid -StorageId ('e1' + $ids.PointTapePx.Substring(2)) `
    -Name 'px-vm-01' -ObjectId $ids.WlTape -CreationUtc '2026-11-09T03:00:00Z' -Type 'Full'
$global:MockVbr.TapeBackups.Add((New-MockObject ([ordered]@{ Id = [guid]$ids.BackupTapePx; Name = 'Job-Proxmox-01 on Tape'; Type = 'Proxmox Backup' })))

# An unlisted backup whose repository doesn't resolve, with one point.
$null = New-MockBackup -Id $ids.BackupNoRepo -Name 'Stray-NoRepo-01' -JobType 'Backup' -RepositoryId $ids.RepoMissing
$null = New-MockStorage -Id ('e1' + $ids.PointNoRepo.Substring(2)) -BackupId $ids.BackupNoRepo -CreationUtc '2026-10-20T20:05:00Z' `
    -FilePath 'vm-norepo-01D2026-10-20T200000_NR01.vbk' -BackupSize (2 * $GB) -DataSize (4 * $GB)
$null = New-MockPoint -Id $ids.PointNoRepo -BackupId $ids.BackupNoRepo -StorageId ('e1' + $ids.PointNoRepo.Substring(2)) `
    -Name 'vm-norepo-01' -ObjectId $ids.WlStray -CreationUtc '2026-10-20T20:00:00Z' -Type 'Full'

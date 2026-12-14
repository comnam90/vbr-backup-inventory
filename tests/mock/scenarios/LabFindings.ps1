# Lab findings on spec #27 (PR #45), on top of tests/mock/data. Synthetic names and Ids.
$empty = [string][guid]::Empty
$GB = [int64]1073741824

# F1: points returned while enumerating another backup, whose own backups Get-VBRBackup doesn't
# list and no child call returns. Seen for an orphaned backup (NoJob) and a replica
# (JobNotFound): the host's read returns their points.
$null = New-MockBackup -Listed -Id $ids.BackupForeignHost -Name 'Job-Foreign-Host' -JobType 'Backup' -JobId $ids.JobVm `
    -RepositoryId $ids.RepoLocal -BackupPolicyTag $ids.JobVm
$null = New-MockBackup -Id $ids.BackupStrayOrphan -Name 'Stray-Orphan-01' -JobType 'Backup' -RepositoryId $ids.RepoCopy
$null = New-MockBackup -Id $ids.BackupStrayRepl -Name 'Stray-Replica-01' -JobType 'Replica' -JobId $ids.JobDeleted -RepositoryId $ids.RepoCopy
$null = New-MockBackup -Id $ids.BackupStrayReplVm -Name 'Stray-Replica-01 - vm-repl-01' -JobType 'Replica' -JobId $ids.JobDeleted `
    -RepositoryId $ids.RepoCopy -ParentBackupId $ids.BackupStrayRepl
# Neither has a child call that reaches the other: the replica's child is found only by its points.
foreach ($b in @($ids.BackupStrayRepl)) {
    $o = Get-MockBackupById $b
    Add-MockMethod $o 'FindChildBackups' { @() }
    Add-MockMethod $o 'GetAllChildBackupsIncludingThis' { $this }
}
$null = New-MockStorage -Id 'e1000000-0000-0000-0000-000000000602' -BackupId $ids.BackupStrayOrphan -CreationUtc '2026-10-10T20:05:00Z' `
    -FilePath 'vm-stray-01D2026-10-10T200000_STR1.vbk' -BackupSize (4 * $GB) -DataSize (8 * $GB)
$p1 = New-MockPoint -Id $ids.PointStrayOrphan -BackupId $ids.BackupStrayOrphan -StorageId 'e1000000-0000-0000-0000-000000000602' `
    -Name 'vm-stray-01' -ObjectId $ids.WlStray -CreationUtc '2026-10-10T20:00:00Z' -Type 'Full'
$null = New-MockStorage -Id 'e1000000-0000-0000-0000-000000000604' -BackupId $ids.BackupStrayReplVm -CreationUtc '2026-10-11T20:05:00Z' `
    -FilePath 'vm-repl-01-replica-point' -BackupSize (3 * $GB) -DataSize (6 * $GB)
$p2 = New-MockPoint -Id $ids.PointStrayReplVm -BackupId $ids.BackupStrayReplVm -StorageId 'e1000000-0000-0000-0000-000000000604' `
    -Name 'vm-repl-01' -ObjectId $ids.WlStray -CreationUtc '2026-10-11T20:00:00Z' -Type 'Full'
$global:MockVbr.ForeignPoints[$ids.BackupForeignHost] = @($p1, $p2)

# F1: a linked backup copy parent whose child calls miss its worker; the worker's points come
# back when the parent is read (a parent lists its children's points), so it is reached only
# through them. The parent has no files of its own.
$null = New-MockBackup -Listed -Id $ids.BackupLinkCopy -Name 'Job-Copy-Linked' -JobType 'SimpleBackupCopyPolicy' -JobId $ids.JobCopy `
    -RepositoryId $ids.RepoCopy -BackupPolicyTag $ids.JobCopy
$lc = Get-MockBackupById $ids.BackupLinkCopy
Add-MockMethod $lc 'FindChildBackups' { @() }
Add-MockMethod $lc 'GetAllChildBackupsIncludingThis' { $this }
$null = New-MockBackup -Id $ids.BackupLinkCopyWk -Name 'Job-Copy-Linked\Source - vm-copy-01' -JobType 'SimpleBackupCopyWorker' `
    -JobName 'Job-Copy-Linked' -RepositoryId $ids.RepoCopy -ParentBackupId $ids.BackupLinkCopy -BackupPolicyTag $ids.JobCopy
$null = New-MockStorage -Id 'e1000000-0000-0000-0000-000000000606' -BackupId $ids.BackupLinkCopyWk -CreationUtc '2026-11-07T01:00:00Z' `
    -FilePath 'vm-copy-01D2026-11-07T010000_LC01.vbk' -BackupSize (6 * $GB) -DataSize (12 * $GB)
$null = New-MockStorage -Id 'e1000000-0000-0000-0000-000000000607' -BackupId $ids.BackupLinkCopyWk -CreationUtc '2026-11-08T01:00:00Z' `
    -FilePath 'vm-copy-01D2026-11-08T010000_LC02.vib' -BackupSize (1 * $GB) -DataSize (2 * $GB)
$null = New-MockPoint -Id $ids.PointLinkCopyWk -BackupId $ids.BackupLinkCopyWk -StorageId 'e1000000-0000-0000-0000-000000000606' `
    -Name 'vm-copy-01' -ObjectId $ids.WlStray -CreationUtc '2026-11-07T00:00:00Z' -Type 'Full'

# F2: children whose own context would give other retention than their parent's (Job under
# Job-VM-Daily). One child's GetParentOrThis() returns itself, with no JobId and a policy tag
# naming another live job (alone it reads FormerJob); the other reads IsImported True (alone it
# reads None).
$null = New-MockBackup -Listed -Id $ids.BackupQuirkVm -Name 'Job-VM-Quirk' -JobType 'PerVmParentBackup' -JobId $ids.JobVm `
    -RepositoryId $ids.RepoLocal -BackupPolicyTag $ids.JobVm -IsTruePerVmContainer $true
$qs = New-MockBackup -Id $ids.BackupQuirkSelf -Name 'Job-VM-Quirk - vm-q-01' -JobType 'Backup' -JobId $empty `
    -RepositoryId $ids.RepoLocal -ParentBackupId $ids.BackupQuirkVm -BackupPolicyTag $ids.JobCopy
Add-MockMethod $qs 'GetParentOrThis' { $this }
$null = New-MockBackup -Id $ids.BackupQuirkImp -Name 'Job-VM-Quirk - vm-q-02' -JobType 'Backup' -JobId $empty `
    -RepositoryId $ids.RepoLocal -ParentBackupId $ids.BackupQuirkVm -BackupPolicyTag $ids.JobVm -IsImported $true

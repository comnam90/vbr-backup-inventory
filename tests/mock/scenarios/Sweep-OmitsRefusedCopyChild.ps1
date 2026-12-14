# As on 13.2.0.193: the unscoped call succeeds without refused backups' points, and a plug-in
# backup copy's parent (listed, refused) holds no files of its own; its child (not listed by
# Get-VBRBackup) holds them. The child's files must still reach StorageFiles as RefusedPlugin.
$global:MockVbr.SweepOmitsRefused = $true
$GB = [int64]1073741824
$msg = 'Cannot get restore points from backup Copy-RMAN-Vault, it is encrypted or created by an enterprise application plug-in.'
$null = New-MockBackup -Listed -Id 'a1000000-0000-0000-0000-0000000000c1' -Name 'Copy-RMAN-Vault' -JobType 'PluginBackupCopyPolicy' `
    -RepositoryId $ids.RepoCopy -RefuseMessage $msg
$null = New-MockBackup -Id 'a1000000-0000-0000-0000-0000000000c2' -Name 'Copy-RMAN-Vault\ora-01' -JobType 'PluginBackupCopyPolicy' `
    -RepositoryId $ids.RepoCopy -ParentBackupId 'a1000000-0000-0000-0000-0000000000c1' -RefuseMessage $msg
$null = New-MockStorage -Id 'a1000000-0000-0000-0000-0000000000c3' -BackupId 'a1000000-0000-0000-0000-0000000000c2' -CreationUtc '2026-11-20T02:00:00Z' `
    -FilePath 'ora-01-copy.vab' -BackupSize (2 * $GB) -DataSize (3 * $GB)

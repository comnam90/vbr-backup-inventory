# An Application Backup Repository (ABR) as read on 13.2.0.193: a backup with JobType ABRRescan
# and no job, not listed by Get-VBRBackup, on a repository of Type AbrVirtual that only
# CBackupRepository.Get finds. Its restore points are the ABR's snapshots, size 0. The ABR's own
# Id (Get-VBRApplicationBackupRepository, the snapshots' RepositoryId) differs from the AbrVirtual one.
$abrVirtualId = 'a1000000-0000-0000-0000-0000000000b1'
$abrId        = 'a1000000-0000-0000-0000-0000000000b2'
$abrBackupId  = 'a1000000-0000-0000-0000-0000000000b3'
[MockVbr.Store]::RepoById[$abrVirtualId] = New-MockObject ([ordered]@{ Id = [guid]$abrVirtualId; Name = 'ABR-01'; Type = 'AbrVirtual'; Group = 'BackupRepository' })
$global:MockVbr.AbrRepositories = @(New-MockObject ([ordered]@{ Id = [guid]$abrId; Name = 'ABR-01'; RetentionDays = 3; MountPath = 'ABR_01' }))
$global:MockVbr.AbrSnapshots = @(
    New-MockObject ([ordered]@{ Id = [guid]'a1000000-0000-0000-0000-0000000000b4'; Name = 'snapshot_20261101_020000'; RepositoryId = [guid]$abrId; CreationTime = [datetime]'2026-11-01T02:00:00' }))
$null = New-MockBackup -Id $abrBackupId -Name 'ABR-01' -JobType 'ABRRescan' -RepositoryId $abrVirtualId
$null = New-MockStorage -Id 'a1000000-0000-0000-0000-0000000000b5' -BackupId $abrBackupId -CreationUtc '2026-11-01T02:00:00Z' `
    -FilePath 'snapshot_20261101_020000' -BackupSize 0 -DataSize 0
$null = New-MockPoint -Id 'a1000000-0000-0000-0000-0000000000b6' -BackupId $abrBackupId -StorageId 'a1000000-0000-0000-0000-0000000000b5' `
    -Name 'ABR-01' -ObjectId 'a1000000-0000-0000-0000-0000000000b7' -CreationUtc '2026-11-01T02:00:00Z' -Type 'Full'
# As on 13.2.0.193: the unscoped call succeeds (without refused backups' points) and reaches it.
$global:MockVbr.SweepOmitsRefused = $true

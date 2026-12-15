# NAS backups (#46): Get-VBRBackup and the restore point sweep don't return them; the probe reads
# them through Get-VBRUnstructuredBackup, Get-VBRUnstructuredBackupRestorePoint and the SDK classes
# vHC uses (CNasBackup, CNasBackupPoint). Synthetic, shaped from what vHC reads: no lab has
# confirmed the shape yet. Share names are made up.
#   - NAS-Backup-01, from Job-NAS-01: two shares. share-a has 3 points that all resolve to the
#     same CNasBackup, so they read one short-term size; share-b's point throws in
#     GetByNasPointId, as vHC saw for a share whose repository is gone.
#   - NAS-Copy-01: a job no job source lists, and no points.
#   - NAS-Archive-01, from Job-NAS-Archive-01, straight to a Vault Archive repository that only
#     CBackupRepository.Get finds: its CNasBackup has no short-term part, only a long-term one.
$nasBackupId = 'e4600000-0000-0000-0000-000000000001'
$nasCopyId   = 'e4600000-0000-0000-0000-000000000002'
$nasCopyJob  = 'e4600000-0000-0000-0000-000000000003'
$global:MockVbr.UnstructuredBackups.Add((New-MockObject ([ordered]@{
    Id = [guid]$nasBackupId; Name = 'NAS-Backup-01'; JobId = [guid]$ids.JobNas
    CreationTime = [datetime]'2026-10-01T01:00:00'; LastRestorePointCreationTime = [datetime]'2026-11-03T01:00:00'; IsEncrypted = $false })))
$global:MockVbr.UnstructuredBackups.Add((New-MockObject ([ordered]@{
    Id = [guid]$nasCopyId; Name = 'NAS-Copy-01'; JobId = [guid]$nasCopyJob
    CreationTime = [datetime]'2026-10-02T01:00:00'; LastRestorePointCreationTime = $null; IsEncrypted = $true })))

# The CNasBackup share-a's points resolve to, with its short-term part (sizes in bytes).
$shortTerm = New-MockObject ([ordered]@{ Info = [pscustomobject]@{ DataSize = 5000000000; MetaSize = 120000000 } })
$cnas = New-MockObject ([ordered]@{ Id = [guid]'e4600000-0000-0000-0000-000000000010'; Info = [pscustomobject]@{ Name = 'share-a' } })
Add-MockMethod $cnas 'GetNasBackupShortTerm' { $shortTerm }.GetNewClosure()
Add-MockMethod $cnas 'GetNasBackupLongTerm' { $null }

$points = @(
    @{ Id = 'e4600000-0000-0000-0000-000000000021'; Share = '\\nas-01\share-a'; When = '2026-11-01T01:00:00'; Protected = 9000000000 }
    @{ Id = 'e4600000-0000-0000-0000-000000000022'; Share = '\\nas-01\share-a'; When = '2026-11-03T01:00:00'; Protected = 9100000000 }
    @{ Id = 'e4600000-0000-0000-0000-000000000023'; Share = '\\nas-01\share-a'; When = '2026-11-02T01:00:00'; Protected = 9050000000 }
    @{ Id = 'e4600000-0000-0000-0000-000000000024'; Share = '\\nas-01\share-b'; When = '2026-11-03T02:00:00'; Protected = 100 }
)
foreach ($p in $points) {
    $global:MockVbr.UnstructuredPoints.Add((New-MockObject ([ordered]@{
        Id = [guid]$p.Id; ServerName = $p.Share; CreationTime = [datetime]$p.When; BackupId = [guid]$nasBackupId })))
    [MockVbr.Store]::NasPointById[$p.Id] = New-MockObject ([ordered]@{ Id = [guid]$p.Id; Info = [pscustomobject]@{ ProtectedSize = [long]$p.Protected } })
    if ($p.Share -like '*share-a') { [MockVbr.Store]::NasBackupByPointId[$p.Id] = $cnas }
    else { [void][MockVbr.Store]::NasBackupThrows.Add($p.Id) }
}

# The archive case. The repository and job are shaped like the ArchiveRepository scenario's.
$archiveRepoId = 'e4600000-0000-0000-0000-000000000030'
$archiveJobId  = 'e4600000-0000-0000-0000-000000000031'
$archiveBkId   = 'e4600000-0000-0000-0000-000000000032'
$archiveRepo = New-MockObject ([ordered]@{ Id = [guid]$archiveRepoId; Name = 'Vault-Archive-01'; Type = 'VeeamVaultAzureArchive'; Group = 'ArchiveRepository' })
[MockVbr.Store]::RepoById[$archiveRepoId] = $archiveRepo
$null = Add-MockJob (New-MockCBackupJob $archiveJobId 'Job-NAS-Archive-01' 'NasBackup')
$null = Add-MockTypedJob 'Get-VBRUnstructuredBackupJob' (New-MockObject ([ordered]@{
    Id = [guid]$archiveJobId; Name = 'Job-NAS-Archive-01'; ShortTermBackupRepository = $archiveRepo
    ShortTermRetentionType = 'Daily'; ShortTermRetentionPeriod = 180
    LongTermRetentionPeriodEnabled = $false; LongTermRetentionType = 'Yearly'; LongTermRetentionPeriod = 3 }))
$global:MockVbr.UnstructuredBackups.Add((New-MockObject ([ordered]@{
    Id = [guid]$archiveBkId; Name = 'NAS-Archive-01'; JobId = [guid]$archiveJobId
    CreationTime = [datetime]'2026-10-05T01:00:00'; LastRestorePointCreationTime = [datetime]'2026-11-04T01:00:00'; IsEncrypted = $false })))
$longTerm = New-MockObject ([ordered]@{ RepositoryId = [guid]$archiveRepoId; Info = [pscustomobject]@{ DataSize = 4000000000; MetaSize = 780000000 } })
$cnasArchive = New-MockObject ([ordered]@{ Id = [guid]'e4600000-0000-0000-0000-000000000033'; Info = [pscustomobject]@{ Name = 'share-c' } })
Add-MockMethod $cnasArchive 'GetNasBackupShortTerm' { $null }
Add-MockMethod $cnasArchive 'GetNasBackupLongTerm' { $longTerm }.GetNewClosure()
foreach ($a in @(@('e4600000-0000-0000-0000-000000000034', '2026-11-02T01:00:00'), @('e4600000-0000-0000-0000-000000000035', '2026-11-04T01:00:00'))) {
    $global:MockVbr.UnstructuredPoints.Add((New-MockObject ([ordered]@{
        Id = [guid]$a[0]; ServerName = '\\nas-02\share-c'; CreationTime = [datetime]$a[1]; BackupId = [guid]$archiveBkId })))
    [MockVbr.Store]::NasPointById[$a[0]] = New-MockObject ([ordered]@{ Id = [guid]$a[0]; Info = [pscustomobject]@{ ProtectedSize = [long]6000000000 } })
    [MockVbr.Store]::NasBackupByPointId[$a[0]] = $cnasArchive
}

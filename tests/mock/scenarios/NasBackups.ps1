# NAS backups (#46): Get-VBRBackup and the restore point sweep don't return them; the probe reads
# them through Get-VBRUnstructuredBackup, Get-VBRUnstructuredBackupRestorePoint and the SDK classes
# vHC uses (CNasBackup, CNasBackupPoint). Shaped as on 13.1.2.57 and 13.2.0.193: one CNasBackup per
# share, whose short-term DataSize and MetaSize read the same from every point; no part carries a
# RepositoryId (the extents name the repositories, in ExtentId); GetNasBackupLongTerm() throws "not found" where FindNasBackupLongTerm() returns
# null. Ids, names and sizes are synthetic.
#   - NAS-Backup-01, from Job-NAS-01: two shares. share-a has 3 points; share-b's point throws in
#     GetByNasPointId, as vHC saw for a share whose repository is gone.
#   - NAS-Copy-01: a job no job source lists, and no points.
#   - NAS-Archive-01, from Job-NAS-Archive-01, straight to a Vault Archive repository that only
#     CBackupRepository.Get finds: a short-term part on the archive repository, with two extents.
$nasBackupId = 'e4600000-0000-0000-0000-000000000001'
$nasCopyId   = 'e4600000-0000-0000-0000-000000000002'
$nasCopyJob  = 'e4600000-0000-0000-0000-000000000003'
$cacheRepoId = [string]$ids.RepoCopy   # the metadata cache repository FindCacheRepositoryId names
$global:MockVbr.UnstructuredBackups.Add((New-MockObject ([ordered]@{
    Id = [guid]$nasBackupId; Name = 'NAS-Backup-01'; JobId = [guid]$ids.JobNas
    CreationTime = [datetime]'2026-10-01T01:00:00'; LastRestorePointCreationTime = [datetime]'2026-11-03T01:00:00'; IsEncrypted = $false })))
$global:MockVbr.UnstructuredBackups.Add((New-MockObject ([ordered]@{
    Id = [guid]$nasCopyId; Name = 'NAS-Copy-01'; JobId = [guid]$nasCopyJob
    CreationTime = [datetime]'2026-10-02T01:00:00'; LastRestorePointCreationTime = $null; IsEncrypted = $true })))

# A CNasBackup with a short-term part: sizes in bytes, extents naming repositories, and the bytes
# GetSizeByRepository returns per repository Id (0 for any other).
function New-MockNasBackup {
    param([string]$Id, [long]$DataSize, [long]$MetaSize, [string[]]$ExtentRepoIds, [hashtable]$SizeByRepo)
    # One extent per repository, as on 13.2.0.193: the repository Id is ExtentId, and the first
    # extent holds the data (a metadata cache extent reads DataSize 0).
    $first = $true
    $exts = @($ExtentRepoIds | ForEach-Object { New-MockObject ([ordered]@{ ExtentId = [guid]$_; DataSize = $(if ($first) { $DataSize } else { [long]0 }) }); $first = $false })
    $st = New-MockObject ([ordered]@{ Info = [pscustomobject]@{ DataSize = $DataSize; MetaSize = $MetaSize } })
    Add-MockMethod $st 'GetNasBackupTermExtentInfo' { $exts }.GetNewClosure()
    $cb = New-MockObject ([ordered]@{ Id = [guid]$Id; Info = [pscustomobject]@{ BackupId = [guid]$Id } })
    Add-MockMethod $cb 'GetNasBackupShortTerm' { $st }.GetNewClosure()
    Add-MockMethod $cb 'FindNasBackupLongTerm' { $null }
    Add-MockMethod $cb 'GetNasBackupLongTerm' { throw "Nas backup long term with nas backup id $($this.Id) is not found" }
    $cache = $cacheRepoId
    Add-MockMethod $cb 'FindCacheRepositoryId' { [guid]$cache }.GetNewClosure()
    Add-MockMethod $cb 'GetSizeByRepository' { param($RepoId) $k = ([string]$RepoId).ToLowerInvariant(); if ($SizeByRepo.ContainsKey($k)) { [long]$SizeByRepo[$k] } else { [long]0 } }.GetNewClosure()
    $cb
}

$cnas = New-MockNasBackup -Id 'e4600000-0000-0000-0000-000000000010' -DataSize 5000000000 -MetaSize 120000000 `
    -ExtentRepoIds @([string]$ids.RepoLocal) -SizeByRepo @{ ([string]$ids.RepoLocal) = 5120000000; $cacheRepoId = 0 }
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
    CreationTime = [datetime]'2026-10-05T01:00:00'; LastRestorePointCreationTime = [datetime]'2026-11-04T01:00:00'; IsEncrypted = $true })))
$cnasArchive = New-MockNasBackup -Id 'e4600000-0000-0000-0000-000000000033' -DataSize 3000000000 -MetaSize 500000000 `
    -ExtentRepoIds @($archiveRepoId, $cacheRepoId) -SizeByRepo @{ $archiveRepoId = 3400000000; $cacheRepoId = 60000000 }
foreach ($a in @(@('e4600000-0000-0000-0000-000000000034', '2026-11-02T01:00:00'), @('e4600000-0000-0000-0000-000000000035', '2026-11-04T01:00:00'))) {
    $global:MockVbr.UnstructuredPoints.Add((New-MockObject ([ordered]@{
        Id = [guid]$a[0]; ServerName = '\\nas-02\share-c'; CreationTime = [datetime]$a[1]; BackupId = [guid]$archiveBkId })))
    [MockVbr.Store]::NasPointById[$a[0]] = New-MockObject ([ordered]@{ Id = [guid]$a[0]; Info = [pscustomobject]@{ ProtectedSize = [long]6000000000 } })
    [MockVbr.Store]::NasBackupByPointId[$a[0]] = $cnasArchive
}

# NAS backups (#46, spec #51): Get-VBRBackup and the restore point sweep don't return them; the
# collector reads them through Get-VBRUnstructuredBackup, Get-VBRUnstructuredBackupRestorePoint and
# the SDK classes (CNasBackup, CNasBackupPoint). Shaped as on 13.1.2.57 and 13.2.0.193: one
# CNasBackup per share, whose short-term DataSize and MetaSize read the same from every point; no
# part carries a RepositoryId (the extents name the repositories, in ExtentId);
# GetNasBackupLongTerm() throws "not found" where FindNasBackupLongTerm() returns null; every
# backup's FindCacheRepositoryId() names the same metadata cache repository (Repo-Copy-01).
# Ids, names and sizes are synthetic.
#   - NAS-Backup-01, from Job-NAS-01: two shares. share-a has 3 points; share-b's point throws in
#     GetByNasPointId, as vHC saw for a share whose repository is gone. The cache holds nothing.
#   - NAS-Copy-01: a job no job source lists (JobNotFound), and no points.
#   - NAS-Archive-01, from Job-NAS-Archive-01, straight to a Vault Archive repository that only
#     CBackupRepository.Get finds: a short-term part on the archive repository, with two extents;
#     the cache repository holds its metadata. One point is still immutable, one no longer is.
#   - NAS-Copy-Orphan-01: an orphaned copy (JobId all zeros) of share-a, whose one extent names
#     Repo-Copy-01, its cache repository too: Target, Cache and Extent on one repository. Its
#     repository is found by GetSizeByRepository on the extent's repository, as an orphaned copy's
#     was on 13.2.0.193, where the result matched the console's Backup Size.
#     Its points keep their source points' times, as a copy's do (13.2.0.193).
#   - NAS-Copy-Orphan-02: an orphaned copy with no extent, so no repository can be found.
#   - NAS-LongTerm-01, from Job-NAS-LongTerm-01: the job names a long-term repository that
#     GetSizeByRepository reports bytes on, while the backup has no long-term part (13.2.0.193).
#     GetNasPoints() leaves its older point out, so that point has no SDK details.
#   - NAS-Copy-Gone-01: a copy of share-b from a job that is gone (JobNotFound), with one point.
# Each cmdlet point carries its share Id (ServerId) and Type, as on 13.1.2.57 and 13.2.0.193.
# Each CNasBackupPoint's Info carries CreationTimeUtc 3h17m after the cmdlet's local CreationTime:
# no time zone has that offset, so a column converted from the local time on any test machine
# can't match it.
$cacheRepoId = [string]$ids.RepoCopy   # the metadata cache repository FindCacheRepositoryId names
$shareIds = @{
    '\\nas-01\share-a' = 'e4600000-0000-0000-0000-0000000000a1'
    '\\nas-01\share-b' = 'e4600000-0000-0000-0000-0000000000a2'
    '\\nas-02\share-c' = 'e4600000-0000-0000-0000-0000000000a3'
    '\\nas-03\share-d' = 'e4600000-0000-0000-0000-0000000000a4'
    '\\nas-03\share-e' = 'e4600000-0000-0000-0000-0000000000a5'
}

function Add-MockNasBackupEntry {
    param([string]$Id, [string]$Name, [string]$JobId, [string]$Created, [string]$Last, [bool]$Encrypted)
    $global:MockVbr.UnstructuredBackups.Add((New-MockObject ([ordered]@{
        Id = [guid]$Id; Name = $Name; JobId = [guid]$JobId
        CreationTime = [datetime]$Created; LastRestorePointCreationTime = $(if ($Last) { [datetime]$Last } else { $null }); IsEncrypted = $Encrypted })))
}

# GetNasPoints() lists per CNasBackup Id; Add-MockNasPoint fills them. The helpers below read
# $shareIds, $nasPointLists and $cacheRepoId from this file, so they stay here, not in MockHelpers.
# GetNasPoints() returned every point of each share on 13.2.0.193; the CNasBackupPoint.Info fields
# are as on 13.1.2.57 and 13.2.0.193.
$nasPointLists = @{}

# A CNasBackup with a short-term part: sizes in bytes, extents naming repositories, and the bytes
# GetSizeByRepository returns per repository Id (0 for any other).
function New-MockNasBackup {
    param([string]$Id, [long]$DataSize, [long]$MetaSize, [string[]]$ExtentRepoIds, [hashtable]$SizeByRepo)
    # One extent per repository, as on 13.2.0.193: the repository Id is ExtentId, and the first
    # extent holds the data (a metadata cache extent reads DataSize 0). No Ids: no extent.
    $first = $true
    # DataSize and ContainsData sit on the extent's Info: read on the extent itself they came back
    # empty from PowerShell, while ExtentId reads there (13.2.0.193). ContainsData was True on every
    # extent holding data and False on a cache extent without any.
    $exts = @(@($ExtentRepoIds) | Where-Object { $_ } | ForEach-Object {
        $ds = if ($first) { $DataSize } else { [long]0 }
        New-MockObject ([ordered]@{ ExtentId = [guid]$_; Info = [pscustomobject][ordered]@{ ExtentId = [guid]$_; ContainsData = ($first -and $DataSize -gt 0); DataSize = $ds } })
        $first = $false })
    $st = New-MockObject ([ordered]@{ Info = [pscustomobject]@{ DataSize = $DataSize; MetaSize = $MetaSize } })
    Add-MockMethod $st 'GetNasBackupTermExtentInfo' { $exts }.GetNewClosure()
    $cb = New-MockObject ([ordered]@{ Id = [guid]$Id; Info = [pscustomobject]@{ BackupId = [guid]$Id } })
    Add-MockMethod $cb 'GetNasBackupShortTerm' { $st }.GetNewClosure()
    Add-MockMethod $cb 'FindNasBackupLongTerm' { $null }
    Add-MockMethod $cb 'GetNasBackupLongTerm' { throw "Nas backup long term with nas backup id $($this.Id) is not found" }
    $cache = $cacheRepoId
    Add-MockMethod $cb 'FindCacheRepositoryId' { [guid]$cache }.GetNewClosure()
    Add-MockMethod $cb 'GetSizeByRepository' { param($RepoId) $k = ([string]$RepoId).ToLowerInvariant(); if ($SizeByRepo.ContainsKey($k)) { [long]$SizeByRepo[$k] } else { [long]0 } }.GetNewClosure()
    # A List, filled after this closure is made: the closure keeps the reference.
    $list = New-Object System.Collections.Generic.List[object]
    $nasPointLists[$Id] = $list
    Add-MockMethod $cb 'GetNasPoints' { $list.ToArray() }.GetNewClosure()
    $cb
}

# A point: the cmdlet's VBRNASBackupRestorePoint and the SDK's CNasBackupPoint (one instance, for
# both CNasBackupPoint.Get and its CNasBackup's GetNasPoints). -NasBackup $null: GetByNasPointId
# throws. -NotInBulk: GetNasPoints() leaves it out. -UnspecifiedKind: Info's UTC times carry Kind
# Unspecified, which the collector must read as UTC, not through the test machine's clock (the
# SDK returned Kind Utc on 13.2.0.193; Unspecified is kept as a guard for other builds).
function Add-MockNasPoint {
    param([string]$Id, [string]$BackupId, [string]$Share, [string]$When, [string]$Type, [long]$Protected,
        $NasBackup, [string]$GfsPeriod = 'None', [string]$ImmutableTillUtc, [switch]$NotInBulk, [switch]$UnspecifiedKind)
    $localTime = [datetime]$When
    $utcKind = if ($UnspecifiedKind) { [System.DateTimeKind]::Unspecified } else { [System.DateTimeKind]::Utc }
    $immutable = ConvertTo-MockUtc $ImmutableTillUtc
    if ($UnspecifiedKind -and $null -ne $immutable) { $immutable = [datetime]::SpecifyKind($immutable, $utcKind) }
    $global:MockVbr.UnstructuredPoints.Add((New-MockObject ([ordered]@{
        Id = [guid]$Id; ServerName = $Share; ServerId = [guid]$shareIds[$Share]; CreationTime = $localTime
        Type = $Type; IsComplete = $true; BackupId = [guid]$BackupId })))
    $cbId = $null; if ($null -ne $NasBackup) { $cbId = $NasBackup.Id }
    $cp = New-MockObject ([ordered]@{ Id = [guid]$Id; Info = [pscustomobject][ordered]@{
        Id = [guid]$Id; NasBackupId = $cbId; CreationTime = $localTime
        CreationTimeUtc = [datetime]::SpecifyKind($localTime.AddHours(3).AddMinutes(17), $utcKind)
        IsConsistent = $true; ProtectedSize = $Protected; ImmutableTillUtc = $immutable; GfsPeriod = $GfsPeriod } })
    [MockVbr.Store]::NasPointById[$Id] = $cp
    if ($null -eq $NasBackup) { [void][MockVbr.Store]::NasBackupThrows.Add($Id); return }
    [MockVbr.Store]::NasBackupByPointId[$Id] = $NasBackup
    if (-not $NotInBulk) { $nasPointLists[[string]$NasBackup.Id].Add($cp) }
}

# NAS-Backup-01 and NAS-Copy-01.
$nasBackupId = 'e4600000-0000-0000-0000-000000000001'
Add-MockNasBackupEntry $nasBackupId 'NAS-Backup-01' $ids.JobNas '2026-10-01T01:00:00' '2026-11-03T01:00:00' $false
Add-MockNasBackupEntry 'e4600000-0000-0000-0000-000000000002' 'NAS-Copy-01' 'e4600000-0000-0000-0000-000000000003' '2026-10-02T01:00:00' $null $true
$cnas = New-MockNasBackup -Id 'e4600000-0000-0000-0000-000000000010' -DataSize 5000000000 -MetaSize 120000000 `
    -ExtentRepoIds @([string]$ids.RepoLocal) -SizeByRepo @{ ([string]$ids.RepoLocal) = 5120000000; $cacheRepoId = 0 }
Add-MockNasPoint 'e4600000-0000-0000-0000-000000000021' $nasBackupId '\\nas-01\share-a' '2026-11-01T01:00:00' 'Full' 9000000000 $cnas
Add-MockNasPoint 'e4600000-0000-0000-0000-000000000022' $nasBackupId '\\nas-01\share-a' '2026-11-03T01:00:00' 'Incremental' 9100000000 $cnas -GfsPeriod 'Weekly'
Add-MockNasPoint 'e4600000-0000-0000-0000-000000000023' $nasBackupId '\\nas-01\share-a' '2026-11-02T01:00:00' 'Incremental' 9050000000 $cnas
Add-MockNasPoint 'e4600000-0000-0000-0000-000000000024' $nasBackupId '\\nas-01\share-b' '2026-11-03T02:00:00' 'Full' 100 $null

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
Add-MockNasBackupEntry $archiveBkId 'NAS-Archive-01' $archiveJobId '2026-10-05T01:00:00' '2026-11-04T01:00:00' $true
$cnasArchive = New-MockNasBackup -Id 'e4600000-0000-0000-0000-000000000033' -DataSize 3000000000 -MetaSize 500000000 `
    -ExtentRepoIds @($archiveRepoId, $cacheRepoId) -SizeByRepo @{ $archiveRepoId = 3400000000; $cacheRepoId = 60000000 }
Add-MockNasPoint 'e4600000-0000-0000-0000-000000000034' $archiveBkId '\\nas-02\share-c' '2026-11-02T01:00:00' 'Full' 6000000000 $cnasArchive -ImmutableTillUtc '2026-11-09T01:00:00Z'
Add-MockNasPoint 'e4600000-0000-0000-0000-000000000035' $archiveBkId '\\nas-02\share-c' '2026-11-04T01:00:00' 'Incremental' 6000000000 $cnasArchive -ImmutableTillUtc '2099-01-01T00:00:00Z' -UnspecifiedKind

# NAS-Copy-Orphan-01: an orphaned copy of share-a, its data on its cache repository.
$orphanBkId = 'e4600000-0000-0000-0000-000000000041'
Add-MockNasBackupEntry $orphanBkId 'NAS-Copy-Orphan-01' ([string][guid]::Empty) '2026-10-03T01:00:00' '2026-11-03T01:00:00' $false
$cnasOrphan = New-MockNasBackup -Id 'e4600000-0000-0000-0000-000000000042' -DataSize 4000000000 -MetaSize 100000000 `
    -ExtentRepoIds @($cacheRepoId) -SizeByRepo @{ $cacheRepoId = 4100000000 }
Add-MockNasPoint 'e4600000-0000-0000-0000-000000000043' $orphanBkId '\\nas-01\share-a' '2026-11-01T01:00:00' 'Full' 9000000000 $cnasOrphan
Add-MockNasPoint 'e4600000-0000-0000-0000-000000000044' $orphanBkId '\\nas-01\share-a' '2026-11-03T01:00:00' 'Incremental' 9100000000 $cnasOrphan

# NAS-Copy-Orphan-02: an orphaned copy with no extent; every repository reads 0.
$orphanNoneBkId = 'e4600000-0000-0000-0000-000000000061'
Add-MockNasBackupEntry $orphanNoneBkId 'NAS-Copy-Orphan-02' ([string][guid]::Empty) '2026-10-04T01:00:00' '2026-10-20T01:00:00' $false
$cnasOrphanNone = New-MockNasBackup -Id 'e4600000-0000-0000-0000-000000000062' -DataSize 700000000 -MetaSize 20000000 `
    -ExtentRepoIds @() -SizeByRepo @{}
Add-MockNasPoint 'e4600000-0000-0000-0000-000000000063' $orphanNoneBkId '\\nas-03\share-d' '2026-10-20T01:00:00' 'Full' 800000000 $cnasOrphanNone

# NAS-LongTerm-01: short-term on Repo-Local-01, long-term on Vault-Aws-01 with bytes, no long-term part.
$ltJobId = 'e4600000-0000-0000-0000-000000000050'
$ltBkId  = 'e4600000-0000-0000-0000-000000000051'
$null = Add-MockJob (New-MockCBackupJob $ltJobId 'Job-NAS-LongTerm-01' 'NasBackup' -Extra @{ Info = New-MockJobInfo $ids.RepoLocal })
$null = Add-MockTypedJob 'Get-VBRUnstructuredBackupJob' (New-MockObject ([ordered]@{
    Id = [guid]$ltJobId; Name = 'Job-NAS-LongTerm-01'
    ShortTermBackupRepository = [pscustomobject]@{ Id = [guid]$ids.RepoLocal; Name = 'Repo-Local-01' }
    LongTermBackupRepository = [pscustomobject]@{ Id = [guid]$ids.VaultAwsRepo; Name = 'Vault-Aws-01' }
    ShortTermRetentionType = 'Daily'; ShortTermRetentionPeriod = 30
    LongTermRetentionPeriodEnabled = $true; LongTermRetentionType = 'Monthly'; LongTermRetentionPeriod = 12 }))
Add-MockNasBackupEntry $ltBkId 'NAS-LongTerm-01' $ltJobId '2026-10-06T01:00:00' '2026-11-02T03:00:00' $false
$cnasLt = New-MockNasBackup -Id 'e4600000-0000-0000-0000-000000000052' -DataSize 2000000000 -MetaSize 50000000 `
    -ExtentRepoIds @([string]$ids.RepoLocal) -SizeByRepo @{ ([string]$ids.RepoLocal) = 2050000000; ([string]$ids.VaultAwsRepo) = 2040000000 }
Add-MockNasPoint 'e4600000-0000-0000-0000-000000000053' $ltBkId '\\nas-03\share-e' '2026-11-01T03:00:00' 'Full' 2500000000 $cnasLt -NotInBulk
Add-MockNasPoint 'e4600000-0000-0000-0000-000000000054' $ltBkId '\\nas-03\share-e' '2026-11-02T03:00:00' 'Incremental' 2600000000 $cnasLt

# NAS-Copy-Gone-01: a copy of share-b whose job no job source lists (JobNotFound), with a point,
# so its share gets a child row. Its lookup works, unlike its source's.
$goneBkId = 'e4600000-0000-0000-0000-000000000071'
Add-MockNasBackupEntry $goneBkId 'NAS-Copy-Gone-01' 'e4600000-0000-0000-0000-000000000070' '2026-10-07T01:00:00' '2026-11-03T02:00:00' $false
$cnasGone = New-MockNasBackup -Id 'e4600000-0000-0000-0000-000000000072' -DataSize 300000000 -MetaSize 10000000 `
    -ExtentRepoIds @([string]$ids.RepoLocal) -SizeByRepo @{ ([string]$ids.RepoLocal) = 310000000 }
Add-MockNasPoint 'e4600000-0000-0000-0000-000000000073' $goneBkId '\\nas-01\share-b' '2026-11-03T02:00:00' 'Full' 100 $cnasGone

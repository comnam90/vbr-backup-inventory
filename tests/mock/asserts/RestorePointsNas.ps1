# NAS restore points in RestorePoints_*.csv (#55, spec #51), scenario tests/mock/scenarios/NasBackups.ps1:
# one row per point of the unscoped Get-VBRUnstructuredBackupRestorePoint call. BackupId is the
# parent NAS backup, PointBackupId the share's child row; the SDK details come from one
# CNasBackup.GetNasPoints() call per share, joined on the point Id.
# Runs inside tests/Test-Collector.ps1 with $run and $ids.

$nasRp = @($run.Rp | Where-Object { $_.RestorePointId -like 'e4600000-*' })
Assert-Equal 12 $nasRp.Count 'one RestorePoints row per NAS point'

# Columns a NAS point has no value for: no file, no size of its own, no tier.
$noFile = [ordered]@{ StorageId = $null; BackupSizeBytes = $null; DataSizeBytes = $null; DedupRatio = $null; CompressRatio = $null
    StorageFile = $null; StorageCreationUtc = $null; OnPerformanceTier = $null; OnCapacityTier = $null; CapacityExtent = $null
    OnArchiveTier = $null; ArchiveExtent = $null; GfsDates = $null; OriginalOibId = $null; EnumeratedBackup = $null }
$noSdk = [ordered]@{ CreationTimeUtc = $null; GfsPeriod = $null; ImmutableTillUtc = $null; IsImmutable = $null; IsConsistent = $null; SourceSizeBytes = $null }

# share-a's newest point of NAS-Backup-01. CreationTimeLocal is the cmdlet's CreationTime;
# CreationTimeUtc is CNasBackupPoint.Info.CreationTimeUtc, which the mock sets 3h17m later, an
# offset no time zone has, so it can't come from converting the local time.
Assert-Row (Find-Row $run.Rp 'RestorePointId' 'e4600000-0000-0000-0000-000000000022') (Join-Expected $noFile @{
    VbrServer = 'vbr-mock-01'; JobName = 'Job-NAS-01'; JobType = 'NasBackup'; JobId = $ids.JobNas; JobLinkState = 'Linked'; JobExists = 'True'
    BackupName = 'NAS-Backup-01'; BackupId = 'e4600000-0000-0000-0000-000000000001'; PointBackupId = 'e4600000-0000-0000-0000-000000000010'
    RepositoryName = 'Repo-Local-01'; RepositoryIsSobr = 'False'; WorkloadName = '\\nas-01\share-a'; ObjectId = 'e4600000-0000-0000-0000-0000000000a1'
    CreationTimeLocal = '2026-11-03T01:00:00'; CreationTimeUtc = '2026-11-03T04:17:00Z'; PointType = 'Incremental'
    GfsPeriod = 'Weekly'; IsImmutable = 'False'; ImmutableTillUtc = $null; IsConsistent = 'True'; SourceSizeBytes = '9100000000'
    IsEncrypted = 'False' }) 'NAS-Backup-01 share-a newest point'

# share-b's point, whose GetByNasPointId threw: keyed on the share Id, no SDK details, while the
# cmdlet's own columns are still there.
Assert-Row (Find-Row $run.Rp 'RestorePointId' 'e4600000-0000-0000-0000-000000000024') (Join-Expected $noFile $noSdk @{
    BackupId = 'e4600000-0000-0000-0000-000000000001'; PointBackupId = 'e4600000-0000-0000-0000-0000000000a2'
    WorkloadName = '\\nas-01\share-b'; CreationTimeLocal = '2026-11-03T02:00:00'; PointType = 'Full'; RepositoryName = 'Repo-Local-01' }) 'point of the share whose lookup threw'

# NAS-Archive-01, straight to Vault Archive: one point still immutable, one no longer; the backup is
# encrypted. The newer point's Info.CreationTimeUtc and ImmutableTillUtc come back with an
# Unspecified Kind: read as UTC, not through the test machine's clock.
$archive = @{ BackupName = 'NAS-Archive-01'; BackupId = 'e4600000-0000-0000-0000-000000000032'; PointBackupId = 'e4600000-0000-0000-0000-000000000033'
    JobName = 'Job-NAS-Archive-01'; RepositoryName = 'Vault-Archive-01'; IsEncrypted = 'True'; IsConsistent = 'True'; SourceSizeBytes = '6000000000' }
Assert-Row (Find-Row $run.Rp 'RestorePointId' 'e4600000-0000-0000-0000-000000000035') (Join-Expected $noFile $archive @{
    IsImmutable = 'True'; ImmutableTillUtc = '2099-01-01T00:00:00Z'; CreationTimeUtc = '2026-11-04T04:17:00Z'; GfsPeriod = 'None' }) 'immutable archive point'
Assert-Row (Find-Row $run.Rp 'RestorePointId' 'e4600000-0000-0000-0000-000000000034') (Join-Expected $noFile $archive @{
    IsImmutable = 'False'; ImmutableTillUtc = '2026-11-09T01:00:00Z'; CreationTimeUtc = '2026-11-02T04:17:00Z' }) 'archive point whose lock has expired'

# Orphaned copies (NoJob): with the repository its extent names, and with none.
Assert-Row (Find-Row $run.Rp 'RestorePointId' 'e4600000-0000-0000-0000-000000000043') (Join-Expected $noFile @{
    BackupName = 'NAS-Copy-Orphan-01'; PointBackupId = 'e4600000-0000-0000-0000-000000000042'; JobLinkState = 'NoJob'; JobName = $null
    RepositoryName = 'Repo-Copy-01'; RepositoryIsSobr = 'False'; ObjectId = 'e4600000-0000-0000-0000-0000000000a1'
    CreationTimeUtc = '2026-11-01T04:17:00Z'; SourceSizeBytes = '9000000000' }) 'orphaned copy point, repository from its extent'
Assert-Row (Find-Row $run.Rp 'RestorePointId' 'e4600000-0000-0000-0000-000000000063') (Join-Expected $noFile @{
    BackupName = 'NAS-Copy-Orphan-02'; PointBackupId = 'e4600000-0000-0000-0000-000000000062'; JobLinkState = 'NoJob'
    RepositoryName = $null; RepositoryIsSobr = 'False'; SourceSizeBytes = '800000000' }) 'orphaned copy point with no repository'

# NAS-LongTerm-01's older point, which GetNasPoints() leaves out: no SDK details.
Assert-Row (Find-Row $run.Rp 'RestorePointId' 'e4600000-0000-0000-0000-000000000053') (Join-Expected $noFile $noSdk @{
    BackupName = 'NAS-LongTerm-01'; PointBackupId = 'e4600000-0000-0000-0000-000000000052'; CreationTimeLocal = '2026-11-01T03:00:00' }) 'point the bulk read missed'

# Every NAS point joins to its share's child row, whose parent is the point's BackupId.
$joinMiss = @($nasRp | Where-Object { $p = $_; -not @($run.Backups | Where-Object { $_.BackupId -eq $p.PointBackupId -and $_.ParentBackupId -eq $p.BackupId }).Count })
Assert-Equal @() @($joinMiss | ForEach-Object RestorePointId) 'every NAS point joins to its share row through PointBackupId'
# The default world's points keep their rows.
Assert-True ($null -ne (Find-Row $run.Rp 'RestorePointId' $ids.PointAppFull)) 'listed backups'' points still have rows'

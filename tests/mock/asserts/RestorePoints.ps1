# RestorePoints_*.csv (one row per restore point) and ObjectStorageRestorePoints_*.csv
# (capacity and archive tier copies from the documented cmdlet).
# Runs inside tests/Test-Collector.ps1 with $run (Get-MockRun) and $ids (MockIds.ps1).

Assert-HeaderStartsWith $run.Files.Rp @(
    'VbrServer', 'JobName', 'JobType', 'JobId', 'JobLinkState', 'JobExists', 'JobEnabled', 'BackupIsImported',
    'BackupPolicyTag', 'PolicyTagJobName', 'BackupName', 'BackupId', 'PointBackupId', 'EnumeratedBackup',
    'RepositoryName', 'RepositoryIsSobr', 'WorkloadName', 'ObjectId', 'RestorePointId', 'OriginalOibId',
    'CreationTimeUtc', 'CreationTimeLocal', 'StorageCreationUtc', 'PointType', 'GfsPeriod', 'GfsDates',
    'IsShadowArchive', 'IsImmutable', 'ImmutableTillUtc', 'OnPerformanceTier', 'OnCapacityTier', 'CapacityExtent',
    'OnArchiveTier', 'ArchiveExtent', 'IsAvailable', 'IsCorrupted', 'IsConsistent', 'HealthStatus', 'StorageId',
    'BackupSizeBytes', 'DataSizeBytes', 'DedupRatio', 'CompressRatio', 'SourceSizeBytes', 'StorageFile',
    # #38
    'IsEncrypted',
    # spec #27: the console's job type label
    'JobTypeName') 'RestorePoints'

# 4 vm-app-01 + 2 vm-db-01 + 2 copies + 1 imported + 1 orphaned + 2 ahv-vm-01. The SQL plug-in
# backup is refused and the tape backup skipped, so neither has rows.
Assert-Equal 12 $run.Rp.Count 'RestorePoints row count'
Assert-Equal @() @($run.Rp | Where-Object { $_.BackupId -eq $ids.BackupSql -or $_.BackupId -eq $ids.BackupTape }) 'no rows for the refused plug-in backup or the tape backup'
Assert-Equal @($run.Rp | ForEach-Object RestorePointId | Sort-Object -Unique).Count $run.Rp.Count 'each restore point appears once'

# Per-machine child point: labelled with the parent's job, resolved from the extent to the SOBR,
# on the performance and the capacity tier (shadow copy).
Assert-Row (Find-Row $run.Rp 'RestorePointId' $ids.PointAppFull) ([ordered]@{
    VbrServer = 'vbr-mock-01'; JobName = 'Job-VM-Daily'; JobType = 'PerVmParentBackup'; JobId = $ids.JobVm
    JobLinkState = 'Linked'; JobExists = 'True'; JobEnabled = 'True'; BackupIsImported = 'False'
    BackupPolicyTag = $ids.JobVm; PolicyTagJobName = 'Job-VM-Daily'
    BackupName = 'Job-VM-Daily'; BackupId = $ids.BackupVm; PointBackupId = $ids.BackupVmApp; EnumeratedBackup = 'Job-VM-Daily'
    RepositoryName = 'SOBR-Main'; RepositoryIsSobr = 'True'; WorkloadName = 'vm-app-01'; ObjectId = $ids.WlApp
    OriginalOibId = $ids.PointAppFull; CreationTimeUtc = '2026-11-01T22:00:00Z'; CreationTimeLocal = '2026-11-02T08:00:00'
    StorageCreationUtc = '2026-11-01T22:05:00Z'; PointType = 'Full'; GfsPeriod = 'None'
    IsImmutable = 'False'; ImmutableTillUtc = $null
    OnPerformanceTier = 'True'; OnCapacityTier = 'True'; CapacityExtent = 'Cap-Object-01'; OnArchiveTier = 'False'; ArchiveExtent = $null
    IsAvailable = 'True'; IsCorrupted = 'False'; IsConsistent = 'True'; HealthStatus = 'Ok'
    StorageId = 'e1000000-0000-0000-0000-000000000002'; BackupSizeBytes = '22548578304'; DataSizeBytes = '55834574848'
    DedupRatio = '50'; CompressRatio = '80'; SourceSizeBytes = '107374182400'; StorageFile = 'vm-app-01D2026-11-01T220000_C3D4.vbk'
    IsEncrypted = 'False'; JobTypeName = 'VMware Backup'
}) 'vm-app-01 full (performance + capacity)'

Assert-Row (Find-Row $run.Rp 'RestorePointId' $ids.PointAppYearly) ([ordered]@{
    PointBackupId = $ids.BackupVmApp; GfsPeriod = 'Yearly'; PointType = 'Full'
    OnPerformanceTier = 'False'; OnCapacityTier = 'False'; CapacityExtent = $null; OnArchiveTier = 'True'; ArchiveExtent = 'Arch-Glacier-01'
}) 'vm-app-01 yearly (archive tier only)'

Assert-Row (Find-Row $run.Rp 'RestorePointId' $ids.PointDbInc1) ([ordered]@{
    BackupId = $ids.BackupVm; PointBackupId = $ids.BackupVmDb; WorkloadName = 'vm-db-01'; PointType = 'Increment'
    OnPerformanceTier = 'True'; OnCapacityTier = 'False'; OnArchiveTier = 'False'; RepositoryName = 'SOBR-Main'
}) 'vm-db-01 increment (performance only)'

# Backup copy: same ObjectId and time as its source, OriginalOibId names the source point.
Assert-Row (Find-Row $run.Rp 'RestorePointId' $ids.PointCopyFull) ([ordered]@{
    JobName = 'Job-Copy-01'; JobType = 'SimpleBackupCopyPolicy'; JobLinkState = 'Linked'; JobEnabled = 'False'
    BackupId = $ids.BackupCopy; RepositoryName = 'Repo-Copy-01'; RepositoryIsSobr = 'False'
    ObjectId = $ids.WlApp; OriginalOibId = $ids.PointAppFull; CreationTimeUtc = '2026-11-01T22:00:00Z'
    OnPerformanceTier = 'True'; OnCapacityTier = 'False'
}) 'backup copy of the vm-app-01 full'

# Imported: no job, IsImported, policy tag still names the agent job.
Assert-Row (Find-Row $run.Rp 'RestorePointId' $ids.PointImported) ([ordered]@{
    JobName = 'Imported-Agent-01'; JobType = 'EpAgentBackup'; JobId = [string][guid]::Empty
    JobLinkState = 'NoJob'; JobExists = 'False'; JobEnabled = $null; BackupIsImported = 'True'
    BackupPolicyTag = $ids.JobAgent; PolicyTagJobName = 'Job-Agent-01'; RepositoryName = 'Repo-Local-01'; RepositoryIsSobr = 'False'
}) 'imported agent backup'

# Orphaned: its job was deleted; the point is locked until 2099.
Assert-Row (Find-Row $run.Rp 'RestorePointId' $ids.PointOrphan) ([ordered]@{
    JobId = $ids.JobDeleted; JobLinkState = 'JobNotFound'; JobExists = 'False'; BackupIsImported = 'False'; PolicyTagJobName = $null
    IsImmutable = 'True'; ImmutableTillUtc = '2099-01-01T00:00:00Z'; RepositoryName = 'Repo-Local-01'
}) 'orphaned backup'

# Hypervisor plug-in backup (#40): the parent is refused directly, so its points come from its
# per-VM children. BackupId names the parent, PointBackupId the child; the job is the parent's.
Assert-Row (Find-Row $run.Rp 'RestorePointId' $ids.PointAhvFull) ([ordered]@{
    JobName = 'Job-AHV-01'; JobType = 'VmbApiPolicyTempJob'; JobId = $ids.JobAhv; JobLinkState = 'Linked'; JobExists = 'True'
    BackupName = 'Job-AHV-01'; BackupId = $ids.BackupAhv; PointBackupId = $ids.BackupAhvVm1; EnumeratedBackup = 'Job-AHV-01'
    RepositoryName = 'Repo-Local-01'; RepositoryIsSobr = 'False'; WorkloadName = 'ahv-vm-01'; ObjectId = $ids.WlAhv1
    CreationTimeUtc = '2026-11-05T21:00:00Z'; PointType = 'Full'; OnPerformanceTier = 'True'
    StorageId = 'e1000000-0000-0000-0000-000000000041'; BackupSizeBytes = '12884901888'; DataSizeBytes = '32212254720'
    SourceSizeBytes = '85899345920'; StorageFile = 'ahv-vm-01D2026-11-05T210000_AHV1.vbk'
}) 'AHV child point (parent refused)'
Assert-Row (Find-Row $run.Rp 'RestorePointId' $ids.PointAhvInc) ([ordered]@{
    BackupId = $ids.BackupAhv; PointBackupId = $ids.BackupAhvVm1; PointType = 'Increment'; BackupSizeBytes = '1073741824'
}) 'AHV child increment'
# The second child's read fails: no rows from it, and the run still completes (Log.ps1).
Assert-Equal 2 @($run.Rp | Where-Object { $_.BackupId -eq $ids.BackupAhv }).Count 'AHV rows come only from the readable child'
Assert-Equal @() @($run.Rp | Where-Object { $_.PointBackupId -eq $ids.BackupAhvVm2 }) 'no rows from the failing AHV child'

# ObjectStorageRestorePoints_*.csv
Assert-HeaderStartsWith $run.Files.ObjectStore @('VbrServer', 'Tier', 'JobName', 'JobId', 'RepositoryName', 'SobrName',
    'MatchedRestorePointId', 'RepositoryId', 'BackupId', 'WorkloadName', 'ObjectId', 'Id', 'CreationTimeUtc', 'PointType', 'IsCorrupted') 'ObjectStorageRestorePoints'
Assert-Equal 2 $run.ObjectStore.Count 'ObjectStorageRestorePoints row count'
# The object storage backup's JobId is all zeros, so job and SOBR come from the matched point.
Assert-Row (Find-Row $run.ObjectStore 'Id' $ids.OsPointCap) ([ordered]@{
    Tier = 'Capacity'; JobName = 'Job-VM-Daily'; JobId = $ids.JobVm; SobrName = 'SOBR-Main'; MatchedRestorePointId = $ids.PointAppFull
    RepositoryName = 'Cap-Object-01'; CreationTimeUtc = '2026-11-01T22:00:00Z'
}) 'capacity tier copy'
Assert-Row (Find-Row $run.ObjectStore 'Id' $ids.OsPointArch) ([ordered]@{
    Tier = 'Archive'; MatchedRestorePointId = $ids.PointAppYearly; SobrName = 'SOBR-Main'
}) 'archive tier copy'

# Encryption (#38): the job's encryption of the point's own file (CStorage.IsEncrypted).
Assert-Row (Find-Row $run.Rp 'RestorePointId' $ids.PointDbFull) ([ordered]@{ IsEncrypted = 'True' }) 'vm-db-01 full encrypted'
Assert-Row (Find-Row $run.Rp 'RestorePointId' $ids.PointDbInc1) ([ordered]@{ IsEncrypted = 'True' }) 'vm-db-01 increment encrypted'
Assert-Row (Find-Row $run.Rp 'RestorePointId' $ids.PointCopyFull) ([ordered]@{ IsEncrypted = 'True' }) 'copy full encrypted'
Assert-Row (Find-Row $run.Rp 'RestorePointId' $ids.PointCopyMonth) ([ordered]@{ IsEncrypted = 'False' }) 'copy monthly from before encryption'

# JobTypeName: the top-level backup's TypeToString (the console's label).
Assert-Row (Find-Row $run.Rp 'RestorePointId' $ids.PointCopyFull) ([ordered]@{ JobTypeName = 'Backup Copy' }) 'copy point job type label'
Assert-Row (Find-Row $run.Rp 'RestorePointId' $ids.PointAhvFull) ([ordered]@{ JobTypeName = 'Nutanix AHV Backup' }) 'AHV point job type label (from the parent)'

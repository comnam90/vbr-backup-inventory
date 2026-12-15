# NAS backups in Backups_*.csv (#53, spec #51), scenario tests/mock/scenarios/NasBackups.ps1: a
# parent row per Get-VBRUnstructuredBackup backup and a child row per share (one per CNasBackup),
# with the job looked up as for other backups and the repository from the job's target, else the
# extent holding data, else empty. Runs inside tests/Test-Collector.ps1 with $run and $ids.

$nas = @($run.Backups | Where-Object { $_.BackupId -like 'e4600000-*' })
$nasParents = @($nas | Where-Object { -not $_.ParentBackupId })
$nasChildren = @($nas | Where-Object { $_.ParentBackupId })
Assert-Equal 7 $nasParents.Count 'one parent row per NAS backup'
Assert-Equal 7 $nasChildren.Count 'one child row per share of each NAS backup'

# Storage-file columns stay empty on every NAS row: NAS backups have no storage files.
$noFiles = [ordered]@{ StorageFileCount = $null; FullFileCount = $null; OldestFileTime = $null; NewestFileTime = $null
    EncryptionRollup = $null; EncryptedFileCount = $null; ChainFormat = $null; PerVmStateRaw = $null; WorkloadCount = $null; PointsRead = 'Yes' }
$nasJob01 = [ordered]@{ JobName = 'Job-NAS-01'; JobType = 'NasBackup'; JobId = $ids.JobNas; JobLinkState = 'Linked'; JobExists = 'True'
    RepositoryName = 'Repo-Local-01'; RepositoryIsSobr = 'False'
    RetentionType = 'Days'; RetentionValue = '28'; LongTermRetentionType = 'Yearly'; LongTermRetentionValue = '3'; RetentionSource = 'Job' }

# NAS-Backup-01: linked to Job-NAS-01, repository from the job's target (its ShortTermBackupRepository,
# not Info.TargetRepositoryId); share-b's lookup throws, so the parent's size is unknown.
$p1 = 'e4600000-0000-0000-0000-000000000001'
Assert-Row (Find-Row $run.Backups 'BackupId' $p1) (Join-Expected $noFiles $nasJob01 @{
    BackupName = 'NAS-Backup-01'; ParentBackupId = $null; BackupSizeBytes = $null; OwnJobId = $ids.JobNas }) 'NAS-Backup-01 parent'
Assert-Row (Find-Row $run.Backups 'BackupId' 'e4600000-0000-0000-0000-000000000010') (Join-Expected $noFiles $nasJob01 @{
    BackupName = '\\nas-01\share-a'; ParentBackupId = $p1; ParentJobName = 'Job-NAS-01'; ParentJobId = $ids.JobNas
    BackupSizeBytes = '5120000000' }) 'NAS-Backup-01 share-a child: its CNasBackup Id and its size on the target'
Assert-Row (Find-Row $run.Backups 'BackupId' 'e4600000-0000-0000-0000-0000000000a2') (Join-Expected $noFiles $nasJob01 @{
    BackupName = '\\nas-01\share-b'; ParentBackupId = $p1; BackupSizeBytes = $null }) 'NAS-Backup-01 share-b child, whose lookup threw: keyed on its share Id'
Assert-True (@($run.Log | Where-Object { $_ -match '\[WARNING\].*NAS-Backup-01.*share-b.*e4600000-0000-0000-0000-0000000000a2' }).Count -eq 1) 'the share whose lookup threw is logged as a warning'

# NAS-Copy-01: a job no source lists, no points: no shares, so no repository and no size.
Assert-Row (Find-Row $run.Backups 'BackupId' 'e4600000-0000-0000-0000-000000000002') (Join-Expected $noFiles @{
    BackupName = 'NAS-Copy-01'; JobId = 'e4600000-0000-0000-0000-000000000003'; JobLinkState = 'JobNotFound'; JobExists = 'False'
    JobName = $null; JobType = $null; RepositoryName = $null; BackupSizeBytes = $null; RetentionSource = 'Unknown'; RetentionType = $null }) 'NAS-Copy-01: job gone, no points'
Assert-Equal 0 @($nasChildren | Where-Object { $_.ParentBackupId -eq 'e4600000-0000-0000-0000-000000000002' }).Count 'NAS-Copy-01 has no child rows'

# NAS-Archive-01: straight to a Vault Archive repository no cmdlet lists; the size is the target's,
# not the metadata on the cache repository.
$pa = 'e4600000-0000-0000-0000-000000000032'
$archive = [ordered]@{ JobName = 'Job-NAS-Archive-01'; JobType = 'NasBackup'; JobLinkState = 'Linked'; RepositoryName = 'Vault-Archive-01'; RepositoryIsSobr = 'False'
    RetentionType = 'Days'; RetentionValue = '180'; LongTermRetentionType = 'Yearly'; LongTermRetentionValue = '0'; RetentionSource = 'Job'; BackupSizeBytes = '3400000000' }
Assert-Row (Find-Row $run.Backups 'BackupId' $pa) (Join-Expected $noFiles $archive @{ BackupName = 'NAS-Archive-01' }) 'NAS-Archive-01 parent'
Assert-Row (Find-Row $run.Backups 'BackupId' 'e4600000-0000-0000-0000-000000000033') (Join-Expected $noFiles $archive @{
    BackupName = '\\nas-02\share-c'; ParentBackupId = $pa }) 'NAS-Archive-01 share-c child'

# NAS-Copy-Orphan-01: JobId all zeros (NoJob); the repository is the extent holding data.
$po = 'e4600000-0000-0000-0000-000000000041'
$orphan = [ordered]@{ JobId = [string][guid]::Empty; JobLinkState = 'NoJob'; JobName = $null; JobType = $null; OwnJobId = $null
    RepositoryName = 'Repo-Copy-01'; RepositoryIsSobr = 'False'; RetentionSource = 'Unknown'; RetentionType = $null; BackupSizeBytes = '4100000000' }
Assert-Row (Find-Row $run.Backups 'BackupId' $po) (Join-Expected $noFiles $orphan @{ BackupName = 'NAS-Copy-Orphan-01' }) 'NAS-Copy-Orphan-01 parent, repository from its extent'
Assert-Row (Find-Row $run.Backups 'BackupId' 'e4600000-0000-0000-0000-000000000042') (Join-Expected $noFiles $orphan @{
    BackupName = '\\nas-01\share-a'; ParentBackupId = $po }) 'NAS-Copy-Orphan-01 child: the same share as its source, its own CNasBackup'

# NAS-Copy-Orphan-02: no job, no extent: repository and sizes empty.
$po2 = 'e4600000-0000-0000-0000-000000000061'
$none = [ordered]@{ JobLinkState = 'NoJob'; RepositoryName = $null; RepositoryIsSobr = 'False'; BackupSizeBytes = $null; RetentionSource = 'Unknown' }
Assert-Row (Find-Row $run.Backups 'BackupId' $po2) (Join-Expected $noFiles $none @{ BackupName = 'NAS-Copy-Orphan-02' }) 'NAS-Copy-Orphan-02 parent, no repository'
Assert-Row (Find-Row $run.Backups 'BackupId' 'e4600000-0000-0000-0000-000000000062') (Join-Expected $noFiles $none @{
    BackupName = '\\nas-03\share-d'; ParentBackupId = $po2 }) 'NAS-Copy-Orphan-02 child, no size'

# NAS-LongTerm-01: the size is the target's, not the bytes on the long-term repository.
$pl = 'e4600000-0000-0000-0000-000000000051'
Assert-Row (Find-Row $run.Backups 'BackupId' $pl) (Join-Expected $noFiles @{ BackupName = 'NAS-LongTerm-01'; JobName = 'Job-NAS-LongTerm-01'
    RepositoryName = 'Repo-Local-01'; BackupSizeBytes = '2050000000'; RetentionValue = '30'; LongTermRetentionType = 'Monthly'; LongTermRetentionValue = '12' }) 'NAS-LongTerm-01 parent'
Assert-Row (Find-Row $run.Backups 'BackupId' 'e4600000-0000-0000-0000-000000000052') (Join-Expected $noFiles @{
    BackupName = '\\nas-03\share-e'; ParentBackupId = $pl; BackupSizeBytes = '2050000000' }) 'NAS-LongTerm-01 child'

# NAS-Copy-Gone-01: its job is gone (JobNotFound); the repository comes from its extent.
$pg = 'e4600000-0000-0000-0000-000000000071'
$gone = [ordered]@{ JobId = 'e4600000-0000-0000-0000-000000000070'; JobLinkState = 'JobNotFound'; JobExists = 'False'; JobType = $null
    RepositoryName = 'Repo-Local-01'; BackupSizeBytes = '310000000'; RetentionSource = 'Unknown'; OwnJobId = 'e4600000-0000-0000-0000-000000000070' }
Assert-Row (Find-Row $run.Backups 'BackupId' $pg) (Join-Expected $noFiles $gone @{ BackupName = 'NAS-Copy-Gone-01' }) 'NAS-Copy-Gone-01 parent'
Assert-Row (Find-Row $run.Backups 'BackupId' 'e4600000-0000-0000-0000-000000000072') (Join-Expected $noFiles $gone @{
    BackupName = '\\nas-01\share-b'; ParentBackupId = $pg; ParentJobId = 'e4600000-0000-0000-0000-000000000070' }) 'NAS-Copy-Gone-01 child'

# NAS rows add no StorageFiles rows (they have no files), and the default world's rows remain.
Assert-Equal 0 @($run.StorageFiles | Where-Object { $_.BackupId -like 'e4600000-*' }).Count 'no StorageFiles rows for NAS backups'
Assert-True ($null -ne (Find-Row $run.Backups 'BackupId' $ids.BackupVm)) 'listed backups still have their rows'
# A repository no cmdlet lists (the Vault Archive one) still has its Repositories row.
Assert-Row (Find-Row $run.Repo 'Id' 'e4600000-0000-0000-0000-000000000030') ([ordered]@{ Name = 'Vault-Archive-01'; Kind = 'ArchiveRepository' }) 'the Vault Archive repository a NAS backup names has a Repositories row'

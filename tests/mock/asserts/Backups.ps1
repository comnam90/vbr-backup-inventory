# Backups_*.csv: one row per backup object, parents and children (spec #27, ticket #36).
# Runs inside tests/Test-Collector.ps1 with $run (Get-MockRun) and $ids (MockIds.ps1).

Assert-HeaderStartsWith $run.Files.Backups @(
    'VbrServer', 'JobName', 'JobType', 'JobTypeName', 'JobId', 'JobLinkState', 'JobExists', 'JobEnabled', 'BackupIsImported',
    'BackupPolicyTag', 'PolicyTagJobName', 'BackupName', 'BackupId', 'RepositoryName', 'RepositoryIsSobr',
    'ParentBackupId', 'ParentJobName', 'ParentJobId', 'PointsRead',
    'RetentionType', 'RetentionValue', 'GfsWeekly', 'GfsMonthly', 'GfsYearly',
    'DeletedItemsRetentionEnabled', 'DeletedItemsRetentionDays', 'LongTermRetentionType', 'LongTermRetentionValue', 'RetentionSource',
    # #42 application policy matched by name
    'PolicyName', 'PolicyId',
    'StorageFileCount', 'BackupSizeBytes', 'FullFileCount', 'OldestFileTime', 'NewestFileTime',
    # #38 encryption rollup
    'EncryptionRollup', 'EncryptedFileCount',
    # #39 chain format
    'ChainFormat', 'PerVmStateRaw',
    # #41 workload count
    'WorkloadCount', 'OwnJobId', 'OwnParentJobId', 'LinkedJobId') 'Backups'

# Listed: VM parent, copy, imported, orphan, SQL, agent parent, agent child, broken, AHV parent
# (the tape backup is skipped). Found as children (Get-ChildBackupMap): the two per-VM children and the
# two AHV children. The agent child is both listed and found as a child, and appears once.
$expectedBackups = @($ids.BackupVm, $ids.BackupVmApp, $ids.BackupVmDb, $ids.BackupCopy, $ids.BackupImported,
    $ids.BackupOrphan, $ids.BackupSql, $ids.BackupAgent, $ids.BackupAgentHost, $ids.BackupBroken,
    $ids.BackupAhv, $ids.BackupAhvVm1, $ids.BackupAhvVm2, $ids.BackupDetached, $ids.BackupDetachedGet, $ids.BackupProxmox,
    $ids.BackupAhvNoJob, $ids.BackupPluginCopy)
foreach ($e in $expectedBackups) { Assert-Equal 1 @($run.Backups | Where-Object { $_.BackupId -eq $e }).Count "backup $e has one row" }
Assert-Equal @($run.Backups | ForEach-Object BackupId | Sort-Object -Unique).Count @($run.Backups).Count 'each backup appears once, locked ones included'
Assert-Equal $null (Find-Row $run.Backups 'BackupId' $ids.BackupTape) 'no row for the tape backup'

# Restore points join on their own backup (PointBackupId) and on their top-level backup (BackupId).
foreach ($col in 'PointBackupId', 'BackupId') {
    foreach ($o in @($run.Rp | ForEach-Object $col | Sort-Object -Unique)) { Assert-True ($null -ne (Find-Row $run.Backups 'BackupId' $o)) "RestorePoints.$col $o has a Backups row" }
}

# Per-machine parent: covers both children's files (4 + 2), each once.
Assert-Row (Find-Row $run.Backups 'BackupId' $ids.BackupVm) ([ordered]@{
    VbrServer = 'vbr-mock-01'; JobName = 'Job-VM-Daily'; JobType = 'PerVmParentBackup'; JobId = $ids.JobVm
    JobLinkState = 'Linked'; JobExists = 'True'; JobEnabled = 'True'; BackupIsImported = 'False'
    BackupPolicyTag = $ids.JobVm; PolicyTagJobName = 'Job-VM-Daily'; BackupName = 'Job-VM-Daily'
    RepositoryName = 'SOBR-Main'; RepositoryIsSobr = 'True'
    ParentBackupId = $null; ParentJobName = $null; ParentJobId = $null; PointsRead = 'Yes'
    StorageFileCount = '6'; BackupSizeBytes = '83751862272'; FullFileCount = '3'
    OldestFileTime = '2026-01-01T22:05:00Z'; NewestFileTime = '2026-11-03T22:05:00Z'
}) 'Job-VM-Daily parent'

# Per-machine child: its own identity, its parent and the parent's job; its own files only.
# Its points were read through the parent, so it takes the parent's PointsRead.
Assert-Row (Find-Row $run.Backups 'BackupId' $ids.BackupVmApp) ([ordered]@{
    JobName = 'Job-VM-Daily'; JobType = 'PerVmParentBackup'; JobId = $ids.JobVm; JobLinkState = 'Linked'
    BackupName = 'Job-VM-Daily - vm-app-01'; RepositoryName = 'SOBR-Main'; RepositoryIsSobr = 'True'
    ParentBackupId = $ids.BackupVm; ParentJobName = 'Job-VM-Daily'; ParentJobId = $ids.JobVm; PointsRead = 'Yes'
    StorageFileCount = '4'; BackupSizeBytes = '48318382080'; FullFileCount = '2'
    OldestFileTime = '2026-01-01T22:05:00Z'; NewestFileTime = '2026-11-03T22:05:00Z'
}) 'vm-app-01 child'
Assert-Row (Find-Row $run.Backups 'BackupId' $ids.BackupVmDb) ([ordered]@{
    BackupName = 'Job-VM-Daily - vm-db-01'; ParentBackupId = $ids.BackupVm; PointsRead = 'Yes'
    StorageFileCount = '2'; BackupSizeBytes = '35433480192'; FullFileCount = '1'
    OldestFileTime = '2026-11-01T22:10:00Z'; NewestFileTime = '2026-11-02T22:10:00Z'
}) 'vm-db-01 child'

Assert-Row (Find-Row $run.Backups 'BackupId' $ids.BackupCopy) ([ordered]@{
    JobName = 'Job-Copy-01'; JobType = 'SimpleBackupCopyPolicy'; JobId = $ids.JobCopy; JobEnabled = 'False'
    RepositoryName = 'Repo-Copy-01'; RepositoryIsSobr = 'False'; ParentBackupId = $null; PointsRead = 'Yes'
    StorageFileCount = '2'; BackupSizeBytes = '42949672960'; FullFileCount = '2'
    OldestFileTime = '2026-10-01T01:00:00Z'; NewestFileTime = '2026-11-02T01:00:00Z'
}) 'Job-Copy-01'

Assert-Row (Find-Row $run.Backups 'BackupId' $ids.BackupImported) ([ordered]@{
    JobLinkState = 'NoJob'; BackupIsImported = 'True'; BackupPolicyTag = $ids.JobAgent; PolicyTagJobName = 'Job-Agent-01'
    BackupName = 'Imported-Agent-01'; RepositoryName = 'Repo-Local-01'; PointsRead = 'Yes'
    StorageFileCount = '1'; BackupSizeBytes = '8589934592'; FullFileCount = '1'
    OldestFileTime = '2025-06-01T10:05:00Z'; NewestFileTime = '2025-06-01T10:05:00Z'
}) 'imported backup'

Assert-Row (Find-Row $run.Backups 'BackupId' $ids.BackupOrphan) ([ordered]@{
    JobId = $ids.JobDeleted; JobLinkState = 'JobNotFound'; JobExists = 'False'; BackupIsImported = 'False'
    PointsRead = 'Yes'; StorageFileCount = '1'; BackupSizeBytes = '5368709120'; FullFileCount = '1'
}) 'orphaned backup'

# SQL plug-in backup: Get-VBRRestorePoint refuses it, so PointsRead reads RefusedPlugin and
# WorkloadCount stays empty (#41); its files are still summarised.
Assert-Row (Find-Row $run.Backups 'BackupId' $ids.BackupSql) ([ordered]@{
    JobType = 'MSSQLPluginBackup'; PointsRead = 'RefusedPlugin'; WorkloadCount = $null
    StorageFileCount = '2'; BackupSizeBytes = '13958643712'; FullFileCount = '1'
    OldestFileTime = '2026-11-01T23:00:00Z'; NewestFileTime = '2026-11-02T23:00:00Z'
}) 'SQL plug-in backup'

# Agent pair: Get-VBRBackup lists the child, whose IsChildBackup reads False; ParentBackupId still
# makes it a child. The parent's GetAllStorages() returns the child's files too; each counts once.
Assert-Row (Find-Row $run.Backups 'BackupId' $ids.BackupAgentHost) ([ordered]@{
    JobName = 'Job-Agent-01'; JobType = 'EpAgentBackup'; JobId = $ids.JobAgent; JobLinkState = 'Linked'
    BackupName = 'Job-Agent-01 - host-agent-01'; ParentBackupId = $ids.BackupAgent
    ParentJobName = 'Job-Agent-01'; ParentJobId = $ids.JobAgent; PointsRead = 'Yes'
    StorageFileCount = '2'; BackupSizeBytes = '11811160064'; FullFileCount = '1'
    OldestFileTime = '2026-11-05T01:00:00Z'; NewestFileTime = '2026-11-06T01:00:00Z'
}) 'agent child (listed, IsChildBackup False)'
Assert-Row (Find-Row $run.Backups 'BackupId' $ids.BackupAgent) ([ordered]@{
    BackupName = 'Job-Agent-01'; ParentBackupId = $null; PointsRead = 'Yes'
    StorageFileCount = '2'; BackupSizeBytes = '11811160064'; FullFileCount = '1'
}) 'agent parent'

# Restore points and storage files both unreadable: PointsRead Error, summary cells empty
# (not 0), and the run still completes.
Assert-Row (Find-Row $run.Backups 'BackupId' $ids.BackupBroken) ([ordered]@{
    BackupName = 'Broken-Files-01'; PointsRead = 'Error'
    StorageFileCount = $null; BackupSizeBytes = $null; FullFileCount = $null; OldestFileTime = $null; NewestFileTime = $null
}) 'backup with unreadable points and files'

# Hypervisor plug-in backup: refused directly but read through its children, so the parent reads
# Yes; each child has its own result. The child with no files reads 0, not empty.
Assert-Row (Find-Row $run.Backups 'BackupId' $ids.BackupAhv) ([ordered]@{
    JobName = 'Job-AHV-01'; JobType = 'VmbApiPolicyTempJob'; JobId = $ids.JobAhv; ParentBackupId = $null; PointsRead = 'Yes'
    StorageFileCount = '2'; BackupSizeBytes = '13958643712'; FullFileCount = '1'
    OldestFileTime = '2026-11-05T21:05:00Z'; NewestFileTime = '2026-11-06T21:05:00Z'
}) 'AHV parent'
Assert-Row (Find-Row $run.Backups 'BackupId' $ids.BackupAhvVm1) ([ordered]@{
    BackupName = 'Job-AHV-01 - ahv-vm-01'; ParentBackupId = $ids.BackupAhv; ParentJobName = 'Job-AHV-01'; ParentJobId = $ids.JobAhv
    PointsRead = 'Yes'; StorageFileCount = '2'; BackupSizeBytes = '13958643712'; FullFileCount = '1'
}) 'AHV child read'
Assert-Row (Find-Row $run.Backups 'BackupId' $ids.BackupAhvVm2) ([ordered]@{
    BackupName = 'Job-AHV-01 - ahv-vm-02'; ParentBackupId = $ids.BackupAhv; PointsRead = 'Error'
    StorageFileCount = '0'; BackupSizeBytes = '0'; FullFileCount = '0'; OldestFileTime = $null; NewestFileTime = $null
}) 'AHV child whose read fails, with no files'

# Totals: rows with no parent count every file once (6 + 2 + 1 + 1 + 2 + 2 + 2 files).
$top = @($run.Backups | Where-Object { -not $_.ParentBackupId -and $expectedBackups -contains $_.BackupId })
Assert-Equal 16 (($top | Where-Object { $_.StorageFileCount } | Measure-Object StorageFileCount -Sum).Sum) 'files counted once across rows with no parent'

# ---- Retention (#37): flows down from the parent's job. Expected values are the Jobs asserts'.
$noRetention = [ordered]@{
    RetentionType = $null; RetentionValue = $null; GfsWeekly = $null; GfsMonthly = $null; GfsYearly = $null
    DeletedItemsRetentionEnabled = $null; DeletedItemsRetentionDays = $null; LongTermRetentionType = $null; LongTermRetentionValue = $null }

# Linked: the parent and both per-machine children (all-zero JobId of their own) read the job's values.
$vmRetention = [ordered]@{
    RetentionType = 'Days'; RetentionValue = '14'; GfsWeekly = '4'; GfsMonthly = '12'; GfsYearly = '0'
    DeletedItemsRetentionEnabled = 'True'; DeletedItemsRetentionDays = '30'; LongTermRetentionType = $null; LongTermRetentionValue = $null }
foreach ($b in @($ids.BackupVm, $ids.BackupVmApp, $ids.BackupVmDb)) {
    Assert-Row (Find-Row $run.Backups 'BackupId' $b) (Join-Expected ([ordered]@{ RetentionSource = 'Job' }) $vmRetention) "linked retention $b"
}
Assert-Row (Find-Row $run.Backups 'BackupId' $ids.BackupCopy) (Join-Expected ([ordered]@{ RetentionSource = 'Job' }) ([ordered]@{
    RetentionType = 'RestorePoints'; RetentionValue = '10'; GfsWeekly = '0'; GfsMonthly = '0'; GfsYearly = '0'
    DeletedItemsRetentionEnabled = 'False'; DeletedItemsRetentionDays = '14' })) 'linked copy retention'

# Detached: the former job's current settings, whether the job is listed or only found by its Id.
Assert-Row (Find-Row $run.Backups 'BackupId' $ids.BackupDetached) (Join-Expected ([ordered]@{ RetentionSource = 'FormerJob' }) ([ordered]@{
    JobLinkState = 'NoJob'; BackupIsImported = 'False'
    RetentionType = 'RestorePoints'; RetentionValue = '10'; GfsWeekly = '0'; GfsMonthly = '0'; GfsYearly = '0'
    DeletedItemsRetentionEnabled = 'False'; DeletedItemsRetentionDays = '14'; LongTermRetentionType = $null; LongTermRetentionValue = $null })) 'detached from a listed job'
Assert-Row (Find-Row $run.Backups 'BackupId' $ids.BackupDetachedGet) (Join-Expected ([ordered]@{ RetentionSource = 'FormerJob' }) ([ordered]@{
    JobLinkState = 'NoJob'; RetentionType = 'Days'; RetentionValue = '5'; GfsWeekly = '2'; GfsMonthly = '0'; GfsYearly = '1'
    DeletedItemsRetentionEnabled = 'False'; DeletedItemsRetentionDays = '14' })) 'detached from a job only CBackupJob::Get finds'

# Imported: None, even though its policy tag names a job that still exists. Orphaned: Unknown.
Assert-Row (Find-Row $run.Backups 'BackupId' $ids.BackupImported) (Join-Expected ([ordered]@{ RetentionSource = 'None' }) $noRetention) 'imported retention'
Assert-Row (Find-Row $run.Backups 'BackupId' $ids.BackupOrphan) (Join-Expected ([ordered]@{ RetentionSource = 'Unknown' }) $noRetention) 'orphaned retention'

# Hypervisor plug-in backups take their job's values like a VM backup. AHV's GFS can't be read:
# empty cells, the run completes. Children take the parent's values.
Assert-Row (Find-Row $run.Backups 'BackupId' $ids.BackupProxmox) (Join-Expected ([ordered]@{ RetentionSource = 'Job' }) ([ordered]@{
    RetentionType = 'Days'; RetentionValue = '21'; GfsWeekly = '0'; GfsMonthly = '3'; GfsYearly = '0'
    DeletedItemsRetentionEnabled = 'False'; DeletedItemsRetentionDays = '14' })) 'linked Proxmox retention'
foreach ($b in @($ids.BackupAhv, $ids.BackupAhvVm1, $ids.BackupAhvVm2)) {
    Assert-Row (Find-Row $run.Backups 'BackupId' $b) (Join-Expected ([ordered]@{ RetentionSource = 'Job' }) ([ordered]@{
        RetentionType = 'Days'; RetentionValue = '9'; GfsWeekly = $null; GfsMonthly = $null; GfsYearly = $null
        DeletedItemsRetentionEnabled = 'False'; DeletedItemsRetentionDays = '14' })) "AHV retention (GFS unreadable) $b"
}
# Linked to a job whose retention can't be read (listed only by a typed cmdlet): Job, cells empty.
foreach ($b in @($ids.BackupAgent, $ids.BackupAgentHost)) {
    Assert-Row (Find-Row $run.Backups 'BackupId' $b) (Join-Expected ([ordered]@{ RetentionSource = 'Job' }) $noRetention) "agent retention unreadable $b"
}
# Managed application plug-in backup (#42): its JobId is the per-host plug-in job
# 'Policy-SQL-01\host-sql-01 ...'; the text before the first backslash names Policy-SQL-01 exactly,
# so it takes that policy's retention (14 days, weekly 2; the Jobs asserts' values).
$sqlExpected = Join-Expected ([ordered]@{ RetentionSource = 'PolicyByName' }) ([ordered]@{
    RetentionType = 'Days'; RetentionValue = '14'; GfsWeekly = '2'; GfsMonthly = '0'; GfsYearly = '0'
    DeletedItemsRetentionEnabled = $null; DeletedItemsRetentionDays = $null; LongTermRetentionType = $null; LongTermRetentionValue = $null })
$sqlExpected.PolicyName = 'Policy-SQL-01'
$sqlExpected.PolicyId = $ids.JobSqlPolicy
Assert-Row (Find-Row $run.Backups 'BackupId' $ids.BackupSql) $sqlExpected 'managed SQL plug-in backup: policy matched by name'
# PolicyName and PolicyId are filled only on a policy match.
foreach ($b in @($ids.BackupVm, $ids.BackupVmApp, $ids.BackupCopy, $ids.BackupImported, $ids.BackupOrphan, $ids.BackupDetached, $ids.BackupAhv, $ids.BackupPluginCopy)) {
    Assert-Row (Find-Row $run.Backups 'BackupId' $b) ([ordered]@{ PolicyName = $null; PolicyId = $null }) "no policy on backup $b"
}
# No job Id and no policy tag: Unknown.
Assert-Row (Find-Row $run.Backups 'BackupId' $ids.BackupBroken) (Join-Expected ([ordered]@{ RetentionSource = 'Unknown' }) $noRetention) 'no job link retention'
# Unknown, not FormerJob, although each policy tag names a live job: an AHV backup with no job Id,
# and a plug-in backup copy whose job isn't found.
Assert-Row (Find-Row $run.Backups 'BackupId' $ids.BackupAhvNoJob) (Join-Expected ([ordered]@{ RetentionSource = 'Unknown' }) $noRetention) 'AHV backup with no job Id'
Assert-Row (Find-Row $run.Backups 'BackupId' $ids.BackupPluginCopy) (Join-Expected ([ordered]@{ RetentionSource = 'Unknown' }) $noRetention) 'plug-in backup copy, job not found'

# Encryption rollup (#38): from each file's own CStorage.IsEncrypted, each file once; a parent
# covers its children's files. vm-db-01's files are encrypted, vm-app-01's are not.
Assert-Row (Find-Row $run.Backups 'BackupId' $ids.BackupVm) ([ordered]@{ EncryptionRollup = 'Partial'; EncryptedFileCount = '2' }) 'parent rollup covers its children'
Assert-Row (Find-Row $run.Backups 'BackupId' $ids.BackupVmApp) ([ordered]@{ EncryptionRollup = 'None'; EncryptedFileCount = '0' }) 'unencrypted child'
Assert-Row (Find-Row $run.Backups 'BackupId' $ids.BackupVmDb) ([ordered]@{ EncryptionRollup = 'All'; EncryptedFileCount = '2' }) 'encrypted child'
# Encryption switched on partway: the newer file is encrypted, the older monthly is not.
Assert-Row (Find-Row $run.Backups 'BackupId' $ids.BackupCopy) ([ordered]@{ EncryptionRollup = 'Partial'; EncryptedFileCount = '1' }) 'copy encrypted partway'
Assert-Row (Find-Row $run.Backups 'BackupId' $ids.BackupSql) ([ordered]@{ EncryptionRollup = 'None'; EncryptedFileCount = '0' }) 'refused plug-in backup still rolls up its files'
# Files couldn't be listed: both empty. No files at all: nothing to roll up, count 0.
Assert-Row (Find-Row $run.Backups 'BackupId' $ids.BackupBroken) ([ordered]@{ EncryptionRollup = $null; EncryptedFileCount = $null }) 'unreadable files'
Assert-Row (Find-Row $run.Backups 'BackupId' $ids.BackupAhvVm2) ([ordered]@{ EncryptionRollup = $null; EncryptedFileCount = '0' }) 'backup with no files'

# ---- #39 chain format: read on the parent, copied to its children; VM and backup copy jobs only.
$perVmRaw = 'TruePerVm (JobLvl backup and all child is TruePerVm)'
foreach ($e in @($ids.BackupVm, $ids.BackupVmApp, $ids.BackupVmDb)) {
    Assert-Row (Find-Row $run.Backups 'BackupId' $e) ([ordered]@{ ChainFormat = 'PerMachine'; PerVmStateRaw = $perVmRaw }) "chain format of Job-VM-Daily backup $e"
}
Assert-Row (Find-Row $run.Backups 'BackupId' $ids.BackupCopy) ([ordered]@{ ChainFormat = 'PerMachine'; PerVmStateRaw = $perVmRaw }) 'chain format of Job-Copy-01'
Assert-Row (Find-Row $run.Backups 'BackupId' $ids.BackupOrphan) ([ordered]@{
    ChainFormat = 'SingleFile'; PerVmStateRaw = 'Legacy (JobLvl backup is not TruePerVm container); SingleStorage (SplitState by actual backup)'
}) 'chain format of a single-file Backup job'
# GetPerVmState() throws and the parent isn't a per-machine container: both empty, run completes.
Assert-Row (Find-Row $run.Backups 'BackupId' $ids.BackupBroken) ([ordered]@{ ChainFormat = $null; PerVmStateRaw = $null }) 'chain format unreadable'
# Hypervisor plug-in backups reading BackupPlatform.IsVmbAPIPlatform True: PerMachine by structure
# (a parent with one child per VM), whatever GetPerVmState() reads; its text is still kept.
foreach ($e in @($ids.BackupAhv, $ids.BackupAhvVm1, $ids.BackupAhvVm2, $ids.BackupProxmox, $ids.BackupAhvNoJob)) {
    Assert-Row (Find-Row $run.Backups 'BackupId' $e) ([ordered]@{
        ChainFormat = 'PerMachine'; PerVmStateRaw = 'Legacy (JobLvl backup is not TruePerVm container); SingleStorage (SplitState by actual backup)'
    }) "hypervisor plug-in chain format $e"
}
# Agent, imported agent and application plug-in backups: not applicable.
foreach ($e in @($ids.BackupAgent, $ids.BackupAgentHost, $ids.BackupImported, $ids.BackupSql)) {
    Assert-Row (Find-Row $run.Backups 'BackupId' $e) ([ordered]@{ ChainFormat = $null; PerVmStateRaw = $null }) "no chain format on backup $e"
}

# ---- #43 locked imported backups: one row per Get-VBREncryptedBackup result. Its
# VBRImportedEncryptedBackup gives Id and Name (13.1.2.57, 13.2.0.193): BackupId and BackupName.
# Known besides: imported (the cmdlet returns only imported backups), points not readable,
# retention None as for any imported backup. Everything else is empty: unknown, not False or 0.
$lockedExpected = @{ $ids.BackupLocked1 = 'Locked-Import-01'; $ids.BackupLocked2 = 'Locked-Import-02' }
$locked = @($run.Backups | Where-Object { $_.PointsRead -eq 'Locked' })
Assert-Equal 2 $locked.Count 'one Locked row per locked backup'
foreach ($lid in $lockedExpected.Keys) {
    Assert-Row (Find-Row $run.Backups 'BackupId' $lid) (Join-Expected ([ordered]@{ RetentionSource = 'None' }) ([ordered]@{
        VbrServer = 'vbr-mock-01'; JobName = $null; JobType = $null; JobId = $null; JobLinkState = $null
        JobExists = $null; JobEnabled = $null; BackupIsImported = 'True'; BackupPolicyTag = $null; PolicyTagJobName = $null
        BackupName = $lockedExpected[$lid]; BackupId = $lid; RepositoryName = $null; RepositoryIsSobr = $null
        ParentBackupId = $null; ParentJobName = $null; ParentJobId = $null; PointsRead = 'Locked'
        RetentionType = $null; RetentionValue = $null; GfsWeekly = $null; GfsMonthly = $null; GfsYearly = $null
        DeletedItemsRetentionEnabled = $null; DeletedItemsRetentionDays = $null; LongTermRetentionType = $null; LongTermRetentionValue = $null
        StorageFileCount = $null; BackupSizeBytes = $null; FullFileCount = $null; OldestFileTime = $null; NewestFileTime = $null
        EncryptionRollup = $null; EncryptedFileCount = $null; ChainFormat = $null; PerVmStateRaw = $null; WorkloadCount = $null
    })) "locked imported backup $lid"
}

# JobTypeName: the top-level backup's TypeToString; a child takes its parent's; a backup with
# none takes its job's.
Assert-Row (Find-Row $run.Backups 'BackupId' $ids.BackupVm) ([ordered]@{ JobType = 'PerVmParentBackup'; JobTypeName = 'VMware Backup' }) 'VM parent job type label'
Assert-Row (Find-Row $run.Backups 'BackupId' $ids.BackupVmApp) ([ordered]@{ JobTypeName = 'VMware Backup' }) 'VM child takes the parent label'
Assert-Row (Find-Row $run.Backups 'BackupId' $ids.BackupProxmox) ([ordered]@{ JobTypeName = 'Proxmox Backup' }) 'label from the job when the backup has none'

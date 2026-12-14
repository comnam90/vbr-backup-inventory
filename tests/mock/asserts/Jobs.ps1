# Jobs_*.csv: one row per job, from CBackupJob.GetAll() and the typed job cmdlets.
# Runs inside tests/Test-Collector.ps1 with $run (Get-MockRun) and $ids (MockIds.ps1).

$retentionColumns = @('RetentionType', 'RetentionValue', 'GfsWeekly', 'GfsMonthly', 'GfsYearly',
    'DeletedItemsRetentionEnabled', 'DeletedItemsRetentionDays', 'LongTermRetentionType', 'LongTermRetentionValue')
$moveColumns = @('EncryptionEnabled', 'BackupMethod', 'SyntheticFullEnabled', 'CompactFullEnabled')
# Spec #27 order: copy (#33), target (#32), agent (#33).
$copyTargetAgentColumns = @('CopyMode', 'CopySourceJobNames', 'CopySourceJobIds', 'CopySourceRepositoryNames', 'CopySourceRepositoryIds',
    'TargetRepositoryName', 'TargetRepositoryId', 'AgentJobMode')
Assert-HeaderStartsWith $run.Files.Jobs (@('JobId', 'JobName', 'JobType', 'Enabled', 'Source') + $retentionColumns + $moveColumns + $copyTargetAgentColumns + @('JobTypeName')) 'Jobs'
# JobTypeName: the job object's TypeToString; empty when the source has none (the tape job).
Assert-Row (Find-Row $run.Jobs 'JobId' $ids.JobVm) ([ordered]@{ JobTypeName = 'VMware Backup' }) 'VM job type label'
Assert-Row (Find-Row $run.Jobs 'JobId' $ids.JobAhv) ([ordered]@{ JobTypeName = 'Nutanix AHV Backup' }) 'AHV job type label'
Assert-Row (Find-Row $run.Jobs 'JobId' $ids.JobTape) ([ordered]@{ JobTypeName = $null }) 'tape job has no label'
# Job-VM-Daily is returned by GetAll() and Get-VBRJob, and three more jobs by GetAll() and a
# typed cmdlet: one row each, from the first source.
Assert-Equal 16 $run.Jobs.Count 'Jobs row count (a job listed by two sources counts once)'

Assert-Row (Find-Row $run.Jobs 'JobId' $ids.JobVm) ([ordered]@{ JobName = 'Job-VM-Daily'; JobType = 'Backup'; Enabled = 'True'; Source = 'CBackupJob.GetAll' }) 'VM job'
Assert-Row (Find-Row $run.Jobs 'JobId' $ids.JobCopy) ([ordered]@{ JobName = 'Job-Copy-01'; JobType = 'SimpleBackupCopyPolicy'; Enabled = 'False'; Source = 'CBackupJob.GetAll' }) 'disabled copy job'
Assert-Row (Find-Row $run.Jobs 'JobId' $ids.JobAhv) ([ordered]@{ JobName = 'Job-AHV-01'; JobType = 'VmbApiPolicyTempJob'; Enabled = 'True'; Source = 'CBackupJob.GetAll' }) 'hypervisor plug-in job'
Assert-Row (Find-Row $run.Jobs 'JobId' $ids.JobAgent) ([ordered]@{ JobName = 'Job-Agent-01'; JobType = 'Windows'; Enabled = 'True'; Source = 'Get-VBRComputerBackupJob' }) 'agent job (typed cmdlet)'
Assert-Row (Find-Row $run.Jobs 'JobId' $ids.JobSqlPolicy) ([ordered]@{ JobName = 'Policy-SQL-01'; JobType = 'MSSQL'; Enabled = 'True'; Source = 'Get-VBRApplicationBackupJob' }) 'application policy'
Assert-Row (Find-Row $run.Jobs 'JobId' $ids.JobSqlHost) ([ordered]@{ JobName = 'Policy-SQL-01\host-sql-01 db backup (Repo-Local-01)'; JobType = 'MSSQLPluginBackup'; Enabled = 'True'; Source = 'Get-VBRPluginJob' }) 'per-host plug-in job'
Assert-Row (Find-Row $run.Jobs 'JobId' $ids.JobNas) ([ordered]@{ JobName = 'Job-NAS-01'; JobType = 'NasBackup'; Source = 'CBackupJob.GetAll' }) 'NAS job (GetAll first)'
Assert-Row (Find-Row $run.Jobs 'JobId' $ids.JobAgentManaged) ([ordered]@{ JobType = 'EpAgentBackup'; Source = 'CBackupJob.GetAll' }) 'agent job (GetAll first)'

# --- Retention (#31) ---
# Option tree, GFS policy on: a period counts only when its own switch is on too.
Assert-Row (Find-Row $run.Jobs 'JobId' $ids.JobVm) ([ordered]@{
    RetentionType = 'Days'; RetentionValue = '14'; GfsWeekly = '4'; GfsMonthly = '12'; GfsYearly = '0'
    DeletedItemsRetentionEnabled = 'True'; DeletedItemsRetentionDays = '30'; LongTermRetentionType = $null; LongTermRetentionValue = $null }) 'VM job retention'
# Cycles -> RestorePoints from RetainCycles; GFS policy off overrides a period switched on.
Assert-Row (Find-Row $run.Jobs 'JobId' $ids.JobCopy) ([ordered]@{
    RetentionType = 'RestorePoints'; RetentionValue = '10'; GfsWeekly = '0'; GfsMonthly = '0'; GfsYearly = '0'
    DeletedItemsRetentionEnabled = 'False'; DeletedItemsRetentionDays = '14'; LongTermRetentionType = $null; LongTermRetentionValue = $null }) 'copy job retention'
# GfsPolicy unreadable: GFS cells empty, the rest still read, the run completes.
Assert-Row (Find-Row $run.Jobs 'JobId' $ids.JobAhv) ([ordered]@{
    RetentionType = 'Days'; RetentionValue = '9'; GfsWeekly = $null; GfsMonthly = $null; GfsYearly = $null
    DeletedItemsRetentionEnabled = 'False'; DeletedItemsRetentionDays = '14' }) 'hypervisor plug-in job retention (GFS unreadable)'
Assert-Row (Find-Row $run.Jobs 'JobId' $ids.JobAgentManaged) ([ordered]@{
    RetentionType = 'Days'; RetentionValue = '30'; GfsWeekly = '0'; GfsMonthly = '0'; GfsYearly = '5' }) 'agent job retention'
# NAS: from Get-VBRUnstructuredBackupJob (28 days), not the GetAll option tree (7 days).
Assert-Row (Find-Row $run.Jobs 'JobId' $ids.JobNas) ([ordered]@{
    RetentionType = 'Days'; RetentionValue = '28'; GfsWeekly = $null; GfsMonthly = $null; GfsYearly = $null
    DeletedItemsRetentionEnabled = $null; DeletedItemsRetentionDays = $null; LongTermRetentionType = 'Yearly'; LongTermRetentionValue = '3' }) 'NAS job retention'
# NAS job only the NAS cmdlet lists, long-term off: 0, not the filler period.
Assert-Row (Find-Row $run.Jobs 'JobId' $ids.JobNasOnly) ([ordered]@{
    Source = 'Get-VBRUnstructuredBackupJob'; RetentionType = 'Days'; RetentionValue = '60'; LongTermRetentionType = 'Yearly'; LongTermRetentionValue = '0' }) 'NAS job retention (long-term off)'
# NAS job the NAS cmdlet didn't return: unreadable, so empty rather than the wrong option tree.
Assert-Row (Find-Row $run.Jobs 'JobId' $ids.JobNasMissing) ([ordered]@{
    RetentionType = $null; RetentionValue = $null; GfsWeekly = $null; LongTermRetentionType = $null; LongTermRetentionValue = $null }) 'NAS job retention (NAS cmdlet missing it)'
# Application policy: RetentionPolicy as Days, GFS from GFSOptions.
Assert-Row (Find-Row $run.Jobs 'JobId' $ids.JobSqlPolicy) ([ordered]@{
    RetentionType = 'Days'; RetentionValue = '14'; GfsWeekly = '2'; GfsMonthly = '0'; GfsYearly = '0'
    DeletedItemsRetentionEnabled = $null; DeletedItemsRetentionDays = $null; LongTermRetentionType = $null; LongTermRetentionValue = $null }) 'application policy retention'
# Per-host plug-in job, replica and a typed-only job: retention doesn't apply / can't be read.
foreach ($c in @(@($ids.JobSqlHost, 'per-host plug-in job'), @($ids.JobReplica, 'replica'), @($ids.JobAgent, 'typed-only agent job'))) {
    Assert-Row (Find-Row $run.Jobs 'JobId' $c[0]) ([ordered]@{
        RetentionType = $null; RetentionValue = $null; GfsWeekly = $null; GfsMonthly = $null; GfsYearly = $null
        DeletedItemsRetentionEnabled = $null; DeletedItemsRetentionDays = $null }) "$($c[1]) retention empty"
}

# --- Settings that block a Move (#32) ---
# VM job: encrypted, incremental with synthetic fulls, compact full on.
Assert-Row (Find-Row $run.Jobs 'JobId' $ids.JobVm) ([ordered]@{
    EncryptionEnabled = 'True'; BackupMethod = 'Incremental'; SyntheticFullEnabled = 'True'; CompactFullEnabled = 'True' }) 'VM job move settings'
# Hypervisor plug-in job, no synthetic and no active full: forever forward incremental.
Assert-Row (Find-Row $run.Jobs 'JobId' $ids.JobAhv) ([ordered]@{
    EncryptionEnabled = 'False'; BackupMethod = 'ForeverIncremental'; SyntheticFullEnabled = 'False'; CompactFullEnabled = 'False' }) 'hypervisor plug-in job move settings'
# Copy job: no backup method or synthetic full setting; encryption and compact full read.
Assert-Row (Find-Row $run.Jobs 'JobId' $ids.JobCopy) ([ordered]@{
    EncryptionEnabled = 'False'; BackupMethod = $null; SyntheticFullEnabled = $null; CompactFullEnabled = 'False' }) 'copy job move settings'
# Agent job: synthetic and compact from the agent's own options (the tree says synthetic on);
# the tree has no BackupTargetOptions, so the method is unreadable and the run completes.
Assert-Row (Find-Row $run.Jobs 'JobId' $ids.JobAgentManaged) ([ordered]@{
    EncryptionEnabled = 'False'; BackupMethod = $null; SyntheticFullEnabled = 'False'; CompactFullEnabled = 'True' }) 'agent job move settings (own options)'
# Typed-only agent job: no option tree (encryption, method unreadable); blank CompactFullOptions.
Assert-Row (Find-Row $run.Jobs 'JobId' $ids.JobAgent) ([ordered]@{
    EncryptionEnabled = $null; BackupMethod = $null; SyntheticFullEnabled = 'True'; CompactFullEnabled = $null }) 'typed-only agent job move settings'
# Replica, NAS, application policy, per-host plug-in job: don't apply / not known.
foreach ($c in @(@($ids.JobReplica, 'replica'), @($ids.JobNas, 'NAS job'), @($ids.JobSqlPolicy, 'application policy'), @($ids.JobSqlHost, 'per-host plug-in job'))) {
    Assert-Row (Find-Row $run.Jobs 'JobId' $c[0]) ([ordered]@{
        EncryptionEnabled = $null; BackupMethod = $null; SyntheticFullEnabled = $null; CompactFullEnabled = $null }) "$($c[1]) move settings empty"
}

# --- Copy job settings (#33) ---
# Get-VBRBackupCopyJob's Mode wins over the continuous flag; a deleted source job reads
# (not found), a deleted source repository too; lists keep the Id order.
Assert-Row (Find-Row $run.Jobs 'JobId' $ids.JobCopy) ([ordered]@{
    CopyMode = 'Periodic'
    CopySourceJobNames = 'Job-VM-Daily;(not found)'
    CopySourceJobIds = 'c1000000-0000-0000-0000-000000000001;c1000000-0000-0000-0000-0000000000ff'
    CopySourceRepositoryNames = 'SOBR-Main;(not found)'
    CopySourceRepositoryIds = 'a1000000-0000-0000-0000-000000000010;a1000000-0000-0000-0000-0000000000fe' }) 'copy job sources and mode'
# Worker (GetAll only): continuous flag on = Immediate; no LinkedRepositoryIds = empty.
Assert-Row (Find-Row $run.Jobs 'JobId' $ids.JobCopyWorker) ([ordered]@{
    JobType = 'SimpleBackupCopyParentWorker'; CopyMode = 'Immediate'
    CopySourceJobNames = 'Job-Agent-Managed-01'; CopySourceJobIds = 'c1000000-0000-0000-0000-000000000008'
    CopySourceRepositoryNames = $null; CopySourceRepositoryIds = $null }) 'copy worker: mode from the continuous flag'
# Legacy BackupSync: LegacyPeriodic; sources from Get-VBRLegacyBackupCopySourceJob.
Assert-Row (Find-Row $run.Jobs 'JobId' $ids.JobCopyLegacy) ([ordered]@{
    CopyMode = 'LegacyPeriodic'; CopySourceJobNames = 'Job-VM-Daily'; CopySourceJobIds = 'c1000000-0000-0000-0000-000000000001' }) 'legacy periodic copy job'
# Nothing readable: empty cells, the run completes.
Assert-Row (Find-Row $run.Jobs 'JobId' $ids.JobCopyBlank) ([ordered]@{
    CopyMode = $null; CopySourceJobNames = $null; CopySourceJobIds = $null; CopySourceRepositoryNames = $null; CopySourceRepositoryIds = $null
    TargetRepositoryName = $null; TargetRepositoryId = $null; AgentJobMode = $null }) 'copy job with unreadable settings'
# Copy columns don't apply to other jobs.
foreach ($c in @(@($ids.JobVm, 'VM job'), @($ids.JobAgentManaged, 'agent job'), @($ids.JobNas, 'NAS job'), @($ids.JobSqlPolicy, 'application policy'))) {
    Assert-Row (Find-Row $run.Jobs 'JobId' $c[0]) ([ordered]@{
        CopyMode = $null; CopySourceJobNames = $null; CopySourceJobIds = $null; CopySourceRepositoryNames = $null; CopySourceRepositoryIds = $null }) "$($c[1]) copy columns empty"
}

# --- Target repository (#32) ---
# SOBR target: the SOBR's Id, which joins to Repositories.
Assert-Row (Find-Row $run.Jobs 'JobId' $ids.JobVm) ([ordered]@{ TargetRepositoryName = 'SOBR-Main'; TargetRepositoryId = 'a1000000-0000-0000-0000-000000000010' }) 'VM job target (SOBR)'
Assert-True ($null -ne (Find-Row $run.Repo 'Id' 'a1000000-0000-0000-0000-000000000010')) 'SOBR target Id joins to Repositories'
Assert-Row (Find-Row $run.Jobs 'JobId' $ids.JobCopy) ([ordered]@{ TargetRepositoryName = 'Repo-Copy-01'; TargetRepositoryId = 'a1000000-0000-0000-0000-000000000002' }) 'copy job target'
Assert-Row (Find-Row $run.Jobs 'JobId' $ids.JobAgentManaged) ([ordered]@{ TargetRepositoryName = 'Repo-Local-01'; TargetRepositoryId = 'a1000000-0000-0000-0000-000000000001' }) 'agent job target'
# A repository that no longer exists: Id kept, name empty.
Assert-Row (Find-Row $run.Jobs 'JobId' $ids.JobAhv) ([ordered]@{ TargetRepositoryName = $null; TargetRepositoryId = 'a1000000-0000-0000-0000-0000000000fe' }) 'target repository not found'
# NAS jobs: the NAS cmdlet's ShortTermBackupRepository wins over an Info.TargetRepositoryId that
# names no repository, and is read on a job only the NAS cmdlet lists.
Assert-Row (Find-Row $run.Jobs 'JobId' $ids.JobNas) ([ordered]@{ TargetRepositoryName = 'Repo-Local-01'; TargetRepositoryId = 'a1000000-0000-0000-0000-000000000001' }) 'NAS job target from ShortTermBackupRepository'
Assert-Row (Find-Row $run.Jobs 'JobId' $ids.JobNasOnly) ([ordered]@{ TargetRepositoryName = 'Repo-Copy-01'; TargetRepositoryId = 'a1000000-0000-0000-0000-000000000002' }) 'NAS-cmdlet-only job target'
# Empty Guid (replica), no Info and no NAS object (NAS job the cmdlet misses) and typed-only jobs: empty.
foreach ($c in @(@($ids.JobReplica, 'replica'), @($ids.JobNasMissing, 'NAS job without Info'), @($ids.JobAgent, 'typed-only agent job'), @($ids.JobSqlPolicy, 'application policy'))) {
    Assert-Row (Find-Row $run.Jobs 'JobId' $c[0]) ([ordered]@{ TargetRepositoryName = $null; TargetRepositoryId = $null }) "$($c[1]) target empty"
}

# --- Agent job mode (#33) ---
Assert-Row (Find-Row $run.Jobs 'JobId' $ids.JobAgentManaged) ([ordered]@{ AgentJobMode = 'ManagedByBackupServer' }) 'agent job mode (VBR-managed)'
Assert-Row (Find-Row $run.Jobs 'JobId' $ids.JobAgent) ([ordered]@{ AgentJobMode = 'ManagedByAgent' }) 'agent job mode (agent-managed)'
foreach ($c in @(@($ids.JobVm, 'VM job'), @($ids.JobCopy, 'copy job'), @($ids.JobSqlPolicy, 'application policy'))) {
    Assert-Row (Find-Row $run.Jobs 'JobId' $c[0]) ([ordered]@{ AgentJobMode = $null }) "$($c[1]) agent mode empty"
}

# --- Tape (spec #27) ---
# Listed by Get-VBRTapeJob only: one row, and every retention, move, copy, target and agent cell empty.
$tapeEmpty = [ordered]@{ JobName = 'Tape-Weekly'; JobType = 'BackupToTape'; Enabled = 'True'; Source = 'Get-VBRTapeJob' }
foreach ($c in ($retentionColumns + $moveColumns + $copyTargetAgentColumns)) { $tapeEmpty[$c] = $null }
Assert-Row (Find-Row $run.Jobs 'JobId' $ids.JobTape) $tapeEmpty 'tape job'
Assert-Equal 1 @($run.Jobs | Where-Object { $_.JobId -eq $ids.JobTape }).Count 'tape job has one row'

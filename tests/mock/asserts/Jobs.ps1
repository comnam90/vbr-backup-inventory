# Jobs_*.csv: one row per job, from CBackupJob.GetAll() and the typed job cmdlets.
# Runs inside tests/Test-Collector.ps1 with $run (Get-MockRun) and $ids (MockIds.ps1).

$retentionColumns = @('RetentionType', 'RetentionValue', 'GfsWeekly', 'GfsMonthly', 'GfsYearly',
    'DeletedItemsRetentionEnabled', 'DeletedItemsRetentionDays', 'LongTermRetentionType', 'LongTermRetentionValue')
Assert-HeaderStartsWith $run.Files.Jobs (@('JobId', 'JobName', 'JobType', 'Enabled', 'Source') + $retentionColumns) 'Jobs'
# Job-VM-Daily is returned by GetAll() and Get-VBRJob, and three more jobs by GetAll() and a
# typed cmdlet: one row each, from the first source.
Assert-Equal 12 $run.Jobs.Count 'Jobs row count (a job listed by two sources counts once)'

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

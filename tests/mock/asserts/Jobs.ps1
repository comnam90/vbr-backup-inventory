# Jobs_*.csv: one row per job, from CBackupJob.GetAll() and the typed job cmdlets.
# Runs inside tests/Test-Collector.ps1 with $run (Get-MockRun) and $ids (MockIds.ps1).

Assert-HeaderStartsWith $run.Files.Jobs @('JobId', 'JobName', 'JobType', 'Enabled', 'Source') 'Jobs'
# Job-VM-Daily is returned by GetAll() and Get-VBRJob: one row, from the first source.
Assert-Equal 6 $run.Jobs.Count 'Jobs row count (a job listed by two sources counts once)'

Assert-Row (Find-Row $run.Jobs 'JobId' $ids.JobVm) ([ordered]@{ JobName = 'Job-VM-Daily'; JobType = 'Backup'; Enabled = 'True'; Source = 'CBackupJob.GetAll' }) 'VM job'
Assert-Row (Find-Row $run.Jobs 'JobId' $ids.JobCopy) ([ordered]@{ JobName = 'Job-Copy-01'; JobType = 'SimpleBackupCopyPolicy'; Enabled = 'False'; Source = 'CBackupJob.GetAll' }) 'disabled copy job'
Assert-Row (Find-Row $run.Jobs 'JobId' $ids.JobAhv) ([ordered]@{ JobName = 'Job-AHV-01'; JobType = 'VmbApiPolicyTempJob'; Enabled = 'True'; Source = 'CBackupJob.GetAll' }) 'hypervisor plug-in job'
Assert-Row (Find-Row $run.Jobs 'JobId' $ids.JobAgent) ([ordered]@{ JobName = 'Job-Agent-01'; JobType = 'Windows'; Enabled = 'True'; Source = 'Get-VBRComputerBackupJob' }) 'agent job (typed cmdlet)'
Assert-Row (Find-Row $run.Jobs 'JobId' $ids.JobSqlPolicy) ([ordered]@{ JobName = 'Policy-SQL-01'; JobType = 'MSSQL'; Enabled = 'True'; Source = 'Get-VBRApplicationBackupJob' }) 'application policy'
Assert-Row (Find-Row $run.Jobs 'JobId' $ids.JobSqlHost) ([ordered]@{ JobName = 'Policy-SQL-01\host-sql-01 db backup (Repo-Local-01)'; JobType = 'MSSQLPluginBackup'; Enabled = 'True'; Source = 'Get-VBRPluginJob' }) 'per-host plug-in job'

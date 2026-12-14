# Backups_*.csv RetentionSource for plug-in jobs (#42), scenario tests/mock/scenarios/PolicyByName.ps1.
# Runs inside tests/Test-Collector.ps1 with $run (Get-MockRun) and $ids (MockIds.ps1).

$pbEmpty = [ordered]@{
    RetentionType = $null; RetentionValue = $null; GfsWeekly = $null; GfsMonthly = $null; GfsYearly = $null
    DeletedItemsRetentionEnabled = $null; DeletedItemsRetentionDays = $null; LongTermRetentionType = $null; LongTermRetentionValue = $null
    PolicyName = $null; PolicyId = $null }

# The default world's match still holds alongside the new jobs.
Assert-Row (Find-Row $run.Backups 'BackupId' $ids.BackupSql) ([ordered]@{
    RetentionSource = 'PolicyByName'; RetentionType = 'Days'; RetentionValue = '14'; GfsWeekly = '2'
    PolicyName = 'Policy-SQL-01'; PolicyId = $ids.JobSqlPolicy }) 'managed SQL backup still matched'

# Standalone plug-in job: retention lives on the plug-in side, even though its name starts with a policy's.
Assert-Row (Find-Row $run.Backups 'BackupId' $ids.BackupPlugStandalone) (Join-Expected $pbEmpty ([ordered]@{ RetentionSource = 'PluginSide' })) 'standalone plug-in job'
# Per-host job whose prefix names no policy: Unknown, never guessed.
Assert-Row (Find-Row $run.Backups 'BackupId' $ids.BackupPlugNoPolicy) (Join-Expected $pbEmpty ([ordered]@{ RetentionSource = 'Unknown' })) 'prefix matches no policy'
# The match is exact: a prefix that differs from Policy-SQL-01 only in case matches nothing.
Assert-Row (Find-Row $run.Backups 'BackupId' $ids.BackupPlugCase) (Join-Expected $pbEmpty ([ordered]@{ RetentionSource = 'Unknown' })) 'prefix differs only in case'
# A plug-in job whose name carries no policy prefix: no policy, so plug-in side.
Assert-Row (Find-Row $run.Backups 'BackupId' $ids.BackupPlugNoPrefix) (Join-Expected $pbEmpty ([ordered]@{ RetentionSource = 'PluginSide' })) 'plug-in job name without a policy prefix'
# IsStandalone can't be read: standalone and managed can't be told apart, so the cell stays empty.
Assert-Row (Find-Row $run.Backups 'BackupId' $ids.BackupPlugUnread) (Join-Expected $pbEmpty ([ordered]@{ RetentionSource = $null })) 'IsStandalone unreadable'

# Backups_*.csv when the application policy list can't be read (#42), scenario
# tests/mock/scenarios/PolicyList-Unreadable.ps1. Runs inside tests/Test-Collector.ps1.

# The per-host job is linked, but there's no policy list to match its name against: empty
# RetentionSource (not Unknown), empty retention and policy cells; the run completes.
Assert-Row (Find-Row $run.Backups 'BackupId' $ids.BackupSql) ([ordered]@{
    JobLinkState = 'Linked'; RetentionSource = $null; RetentionType = $null; RetentionValue = $null
    GfsWeekly = $null; GfsMonthly = $null; GfsYearly = $null; PolicyName = $null; PolicyId = $null
}) 'policy list unreadable'
# Other backups are unaffected.
Assert-Row (Find-Row $run.Backups 'BackupId' $ids.BackupVm) ([ordered]@{ RetentionSource = 'Job'; RetentionValue = '14' }) 'VM backup still linked'

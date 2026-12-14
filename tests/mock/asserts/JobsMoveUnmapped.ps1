# Jobs_*.csv move-blocking settings (#32) in the Jobs-MoveUnmapped scenario.
# Runs inside tests/Test-Collector.ps1 with $run (Get-MockRun) and $ids (MockIds.ps1).

Assert-Row (Find-Row $run.Jobs 'JobId' $ids.JobVm) ([ordered]@{
    EncryptionEnabled = 'True'; BackupMethod = $null; SyntheticFullEnabled = 'True'; CompactFullEnabled = $null }) 'VM job: unmapped Algorithm, compact full unreadable'
Assert-Row (Find-Row $run.Jobs 'JobId' $ids.JobAhv) ([ordered]@{
    BackupMethod = $null; SyntheticFullEnabled = 'False'; CompactFullEnabled = 'False' }) 'hypervisor plug-in job: active full without synthetic'

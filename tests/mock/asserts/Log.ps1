# Log_*.txt and Probe_*.txt. The collector swallows read errors (Get-Safe), so the log may hold
# only the warnings this list expects; anything else fails. Add a pattern here only for a
# warning the mock data sets out to cause.
# Runs inside tests/Test-Collector.ps1 with $run (Get-MockRun) and $ids (MockIds.ps1).

$expectedWarnings = @(
    # The SQL plug-in backup is refused by Get-VBRRestorePoint (Backups.ps1).
    "^Backup 'Policy-SQL-01\\host-sql-01 db backup \(Repo-Local-01\)' \[$($ids.BackupSql)\] skipped, restore points could not be read: .*enterprise application plug-in",
    # The plug-in backup copy is refused too (StorageFiles.ps1); its child isn't listed.
    "^Backup 'Copy-Plugin-01' \[$($ids.BackupPlugCopy)\] skipped, restore points could not be read: .*enterprise application plug-in",
    # One child of the AHV backup fails to read (RestorePoints.ps1); the other child is still read.
    "^Child backup 'Job-AHV-01 - ahv-vm-02' \[$($ids.BackupAhvVm2)\] of 'Job-AHV-01' skipped, restore points could not be read: Mock child read failure\.$",
    # Broken-Files-01 (Backups.ps1): its points and its storage files both fail to read.
    "^Backup 'Broken-Files-01' \[$($ids.BackupBroken)\] skipped, restore points could not be read: The backup metadata could not be read\.$",
    "^Backup 'Broken-Files-01' \[$($ids.BackupBroken)\]: storage files could not be read: .*Storage metadata unavailable\."
)

Assert-True ($run.Log.Count -gt 0) 'log written'
$problems = @($run.Log | Where-Object { $_ -match '\[(WARNING|ERROR)\] ' })
foreach ($line in $problems) {
    $msg = $line -replace '^\S+ \[\w+\] ', ''
    Assert-True (@($expectedWarnings | Where-Object { $msg -match $_ }).Count -gt 0) "unexpected log line: $line"
}
foreach ($p in $expectedWarnings) {
    Assert-True (@($problems | Where-Object { ($_ -replace '^\S+ \[\w+\] ', '') -match $p }).Count -eq 1) "expected warning logged once: $p"
}
Assert-True (@($run.Log | Where-Object { $_ -match "\[INFO\] Connected to vbr-mock-01 \(files named 'vbr-mock-01'\)\. VBR build: 13\.2\.0\.193$" }).Count -eq 1) 'log names the server and build'
Assert-True (@($run.Log | Where-Object { $_ -match '\[INFO\] Found 16 jobs \(CBackupJob\.GetAll=11, Get-VBRJob=1, Get-VBRBackupCopyJob=1, Get-VBRComputerBackupJob=2, Get-VBRComputerBackupCopyJob=0, Get-VBRUnstructuredBackupJob=2, .*Get-VBRTapeJob=1\)\.$' }).Count -eq 1) 'log counts the jobs per source'
Assert-True (@($run.Log | Where-Object { $_ -match '\[INFO\] Exported 12 restore points to ' }).Count -eq 1) 'log counts the restore points'
Assert-True (@($run.Log | Where-Object { $_ -match "\[INFO\] Backup 'Job-AHV-01' \[$($ids.BackupAhv)\] is a hypervisor plug-in backup: reading its restore points through 2 child backups\.$" }).Count -eq 1) 'log notes the hypervisor plug-in child route'
Assert-True (@($run.Log | Where-Object { $_ -match '\[INFO\] Done\.' }).Count -eq 1) 'log ends with Done'
# The default data has refused backups, so the one-call read fails and points are read backup by backup.
Assert-True (@($run.Log | Where-Object { $_ -match '\[INFO\] Restore points: the one-call read failed, reading backup by backup instead: Mock sweep failed: ' }).Count -eq 1) 'log names the per-backup fallback'
Assert-True (@($run.Log | Where-Object { $_ -match '\[INFO\] Restore points: read backup by backup \(per-backup fallback\): 12 points\.$' }).Count -eq 1) 'log counts the fallback points'
Assert-True ($run.Probe -match '==== Restore point path: per-backup fallback \(sweep failed: Mock sweep failed: ') 'probe names the fallback path'
Assert-True ($run.Probe -match '==== Tape exclusion: Get-VBRTapeBackup=0 tape backups, Get-VBRTapeJob=1 tape jobs') 'probe counts tape backups and jobs'

# The collector connected through Connect-VBRServer with -Server (the session wasn't open).
Assert-True (@($run.Calls) -contains 'Connect-VBRServer -Server vbr-mock-01') 'Connect-VBRServer called with -Server'
Assert-True (@($run.Calls) -contains 'CStorage::FindShadowStorageByOriginalStorageId') 'capacity shadow lookup went through the fake CStorage'

# Probe file: written, and no section failed against the mock.
Assert-True ($run.Probe.Length -gt 1000) 'probe file written'
Assert-True ($run.Probe -notmatch "Probe section '[^']+' failed") 'no probe section failed'
# vHC's GetSourceJob() probe: a sample per JobType compared with each row's JobId.
Assert-True ($run.Probe -match '==== GetSourceJob: \d+ points sampled across \d+ JobTypes') 'probe samples GetSourceJob'
Assert-True ($run.Probe -match 'Same=\d+') 'GetSourceJob agrees with the row on mock points'

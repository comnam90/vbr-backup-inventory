# Log_*.txt and Probe_*.txt. The collector swallows read errors (Get-Safe), so the log may hold
# only the warnings this list expects; anything else fails. Add a pattern here only for a
# warning the mock data sets out to cause.
# Runs inside tests/Test-Collector.ps1 with $run (Get-MockRun), $ids (MockIds.ps1) and $sc (the scenario).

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
# Get-VBREncryptedBackup throws (tests/mock/scenarios/LockedBackups-Unreadable.ps1): the locked
# backup sample (S5, #80) reads it unguarded, so its probe section fails.
$lockedSampleFailure = "^Probe section 'Locked backup sample' failed: "
if ($sc.Name -eq 'LockedBackups-Unreadable') { $expectedWarnings += $lockedSampleFailure }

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
$failedSections = @([regex]::Matches($run.Probe, "Probe section '([^']+)' failed") | ForEach-Object { $_.Groups[1].Value })
if ($sc.Name -eq 'LockedBackups-Unreadable') { $failedSections = @($failedSections | Where-Object { $_ -ne 'Locked backup sample' }) }
Assert-True ($failedSections.Count -eq 0) "no probe section failed (failed: $($failedSections -join ', '))"

# The probe file's section list, pinned (#77): every name the collector passed to
# Invoke-ProbeSection in the default run. Adding or removing a section fails here until this list
# is updated, which is a step of both checklists in docs/probe-sections.md.
$expectedProbeSections = @(
    'Job samples'
    'NAS samples'
    'Repository sample (S2)'
    'Retention: job options (#5)'
    'Retention: typed jobs (#5)'
    'Move settings: jobs (#32)'
    'Retention: orphaned and imported backups (#5)'
    'Encryption (#6)'
    'Chain format (#7)'
    'Scale-out tier settings (#8)'
    'Tier immutability and extent types (#8)'
    'Backup copy jobs (#9)'
    'Plug-in backups (#10)'
    'Vault move and copy facts (#11)'
    'Backup nesting (#4)'
    'Encryption methods (#22)'
    'Chain format methods (#22)'
    'Retention methods (#22)'
    'Backup copy links (#22)'
    'Child backup parent links (#22)'
    'Application Backup Repository (ABR)'
    'External repositories and unresolved repository Ids'
    'Hidden jobs (OwnJobId not in Jobs)'
    'Repository space and used space'
    'Child backup samples'
    'Locked backup sample'
    'Backup server OS (#24)'
    'Refused backup samples'
    'Backup server sample'
)
if ($sc.Name -eq 'default') {
    $ranSections = @($run.Log | ForEach-Object { if ($_ -match "\[INFO\] Probe section '(.+)' took [\d.,]+s\.$") { $Matches[1] } })
    $addedSections = @($ranSections | Where-Object { $expectedProbeSections -cnotcontains $_ } | Sort-Object -Unique)
    $missingSections = @($expectedProbeSections | Where-Object { $ranSections -cnotcontains $_ })
    $repeatedSections = @($ranSections | Group-Object | Where-Object { $_.Count -gt 1 } | ForEach-Object { $_.Name })
    $sectionMsg = 'probe section list matches the pinned list in tests/mock/asserts/Log.ps1'
    if ($addedSections.Count -or $missingSections.Count -or $repeatedSections.Count) {
        $parts = @()
        if ($addedSections.Count) { $parts += "added: '" + ($addedSections -join "', '") + "'" }
        if ($missingSections.Count) { $parts += "missing: '" + ($missingSections -join "', '") + "'" }
        if ($repeatedSections.Count) { $parts += "run more than once: '" + ($repeatedSections -join "', '") + "'" }
        $sectionMsg = "probe sections differ from the pinned list in tests/mock/asserts/Log.ps1 ({0}). Follow the 'Adding a section or sample' or 'Removing a section' checklist in docs/probe-sections.md, which ends with updating this list." -f ($parts -join '; ')
    }
    Assert-True ($addedSections.Count -eq 0 -and $missingSections.Count -eq 0 -and $repeatedSections.Count -eq 0) $sectionMsg
}

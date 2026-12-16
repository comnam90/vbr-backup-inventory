# A sample's top-level read throws (S1 #78, S2 #79): its probe section is logged as failed, not
# read as zero, and the probe sections after it are still written. One scenario per read:
# tests/mock/scenarios/JobSample-Unreadable.ps1, RepositorySample-Unreadable.ps1 and
# RepositorySample-ScaleOutUnreadable.ps1. Runs inside tests/Test-Collector.ps1 with $run and $sc.

$failingSection = @{
    'JobSample-Unreadable'                = 'Job samples'
    'RepositorySample-Unreadable'         = 'Repository sample (S2)'
    'RepositorySample-ScaleOutUnreadable' = 'Repository sample (S2)'
}[$sc.Name]
Assert-True ([bool]$failingSection) "scenario $($sc.Name) names the probe section it fails"
$escaped = [regex]::Escape($failingSection)
Assert-True ($run.Probe -match "(?m)^==== Probe section '$escaped' failed: .*Mock: |(?m)^==== Probe section '$escaped' failed: .*mock: ") "the $failingSection section is noted as a failed probe section, with the read's message"
Assert-Equal 1 @($run.Log | Where-Object { $_ -match "\[WARNING\] Probe section '$escaped' failed: " }).Count 'the failed section is logged once'
$otherFailed = @([regex]::Matches($run.Probe, "Probe section '([^']+)' failed") | ForEach-Object { $_.Groups[1].Value } | Where-Object { $_ -ne $failingSection })
Assert-True ($otherFailed.Count -eq 0) "no other probe section failed (failed: $($otherFailed -join ', '))"
# The sections after it still ran: the last one's header is in the file, and the run finished.
Assert-True ($run.Probe -match '(?m)^==== Backup server sample\r?$') 'the probe sections after it are still written'
Assert-True (@($run.Log | Where-Object { $_ -match '\[INFO\] Done\.' }).Count -eq 1) 'the run still finishes'

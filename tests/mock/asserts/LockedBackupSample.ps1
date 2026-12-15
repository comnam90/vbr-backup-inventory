# Probe_*.txt locked backup sample (S5, #80): the count Get-VBREncryptedBackup returned and its
# first object, dumped whole; a world with no locked backups says none were returned. Checks the
# shape and count, not the values, which the mock only echoes back. Runs inside
# tests/Test-Collector.ps1 with $run and $sc (the scenario).

$lockedText = [regex]::Match($run.Probe, '(?s)==== Locked backup sample: .*?(?=\r?\n==== |\z)').Value
Assert-True ($lockedText -ne '') 'the probe has a locked backup sample part'
if ($sc.Name -eq 'LockedBackups-None') {
    Assert-True ($lockedText -match '^==== Locked backup sample: Get-VBREncryptedBackup returned 0 locked backups, none to dump\r?$') 'the sample says no locked backup was returned'
    Assert-True ($lockedText -notmatch '(?m)^-- ') 'nothing is dumped when none was returned'
} else {
    # Two locked imported backups in the default world (tests/mock/data/Backups.ps1).
    Assert-True ($lockedText -match '^==== Locked backup sample: Get-VBREncryptedBackup returned 2 locked backups\r?\n') 'the sample counts the locked backups'
    Assert-Equal 1 @([regex]::Matches($lockedText, '(?m)^-- Get-VBREncryptedBackup \(first locked backup\)\r?$')).Count 'one locked backup is dumped, under its heading'
    Assert-True ($lockedText -match '(?m)^Path\s*:') 'the locked backup is dumped whole'
}

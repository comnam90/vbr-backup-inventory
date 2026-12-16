# Probe_*.txt backup samples: one raw CBackup per [JobType|JobLinkState], each followed by its
# GetPerVmState() object under its own heading (PerVmStateRaw holds only its text). A read that
# throws is named on its heading. Shape only. Runs inside tests/Test-Collector.ps1 with $run.

$sampleBlocks = @([regex]::Matches($run.Probe, '(?s)==== Backup sample \[JobType\|JobLinkState\] = (\S+)\r?\n.*?(?=\r?\n==== |\z)') | ForEach-Object { $_ })
Assert-True ($sampleBlocks.Count -gt 0) 'the probe has backup samples'
foreach ($b in $sampleBlocks) {
    Assert-True ($b.Value -match '(?m)^-- CBackup\.GetPerVmState\(\)') "backup sample $($b.Groups[1].Value) has a GetPerVmState() heading"
}
# Job-VM-Daily's parent reads TruePerVm; Broken-Files-01's read throws (tests/mock/data/Backups.ps1).
Assert-True ($run.Probe -match '(?m)^-- CBackup\.GetPerVmState\(\)\r?\n\s*\r?\nPerVmState\s*:') 'GetPerVmState() is dumped raw'
Assert-True ($run.Probe -match '(?m)^-- CBackup\.GetPerVmState\(\) threw: ') 'a GetPerVmState() that throws is named'

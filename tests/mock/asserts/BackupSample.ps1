# Probe_*.txt backup samples: one raw CBackup per [JobType|JobLinkState], each followed by its
# GetPerVmState() object (PerVmStateRaw holds only its text) and its BackupPlatform (read on the
# parent for JobLinkState and ChainFormat, #87), each under its own heading. A read that throws
# is named on its heading. Shape only. Runs inside tests/Test-Collector.ps1 with $run.

$sampleBlocks = @([regex]::Matches($run.Probe, '(?s)==== Backup sample \[JobType\|JobLinkState\] = (\S+)\r?\n.*?(?=\r?\n==== |\z)') | ForEach-Object { $_ })
Assert-True ($sampleBlocks.Count -gt 0) 'the probe has backup samples'
foreach ($b in $sampleBlocks) {
    Assert-True ($b.Value -match '(?m)^-- CBackup\.GetPerVmState\(\)') "backup sample $($b.Groups[1].Value) has a GetPerVmState() heading"
    Assert-True ($b.Value -match '(?m)^-- CBackup\.BackupPlatform(: none)?\r?$') "backup sample $($b.Groups[1].Value) has a BackupPlatform heading"
}
# Job-VM-Daily's parent reads TruePerVm; Broken-Files-01's read throws (tests/mock/data/Backups.ps1).
Assert-True ($run.Probe -match '(?m)^-- CBackup\.GetPerVmState\(\)\r?\n\s*\r?\nPerVmState\s*:') 'GetPerVmState() is dumped raw'
Assert-True ($run.Probe -match '(?m)^-- CBackup\.GetPerVmState\(\) threw: ') 'a GetPerVmState() that throws is named'
# The AHV parent (VmbApiPolicyTempJob|Linked) has a BackupPlatform; a VM parent has none (MockHelpers).
$ahvSample = @($sampleBlocks | Where-Object { $_.Groups[1].Value -eq 'VmbApiPolicyTempJob|Linked' })
Assert-True ($ahvSample.Count -eq 1 -and $ahvSample[0].Value -match '(?m)^-- CBackup\.BackupPlatform\r?\n\s*\r?\n(?:.*\r?\n)*?IsVmbAPIPlatform\s*:') 'the AHV parent sample dumps its BackupPlatform raw'
$vmSample = @($sampleBlocks | Where-Object { $_.Groups[1].Value -eq 'PerVmParentBackup|Linked' })
Assert-True ($vmSample.Count -eq 1 -and $vmSample[0].Value -match '(?m)^-- CBackup\.BackupPlatform: none\r?$') 'a parent with no BackupPlatform says none'

# Probe_*.txt job samples (S1, #78): one raw CBackupJob per JobType from CBackupJob.GetAll(),
# capped at 25, each with its option tree dumped under '-- <path>' headings, so a Jobs row's
# retention, GFS, backup method or copy mode can be checked against what VBR returned. Shape
# only: the mock echoes its own values back. Also the typed "Job sample from <cmdlet>" dumps,
# which expand GFSOptions, StorageOptions, SyntheticFullOptions and CompactFullOptions. Runs
# inside tests/Test-Collector.ps1 with $run and $sc.

$jobSampleText = [regex]::Match($run.Probe, '(?s)==== Job samples: .*?(?=\r?\n==== (?!Job sample \[)|\z)').Value
Assert-True ($jobSampleText -ne '') 'the probe has a job samples part'

$sampleHeaders = @([regex]::Matches($jobSampleText, "(?m)^==== Job sample \[JobType\] = (\S*)  \(job '[^']*', Id [0-9a-f-]+\)\r?$") | ForEach-Object { $_.Groups[1].Value })
$repeated = @($sampleHeaders | Group-Object | Where-Object { $_.Count -gt 1 } | ForEach-Object { $_.Name })
Assert-True ($repeated.Count -eq 0) "one job sample per JobType (repeated: $($repeated -join ', '))"
Assert-True ($sampleHeaders.Count -le 25) "no more than 25 job samples ($($sampleHeaders.Count))"

if ($sc.Name -eq 'JobSampleCap') {
    # 8 JobTypes in the default world plus 22 added: the cap stops at 25.
    Assert-True ($sampleHeaders.Count -eq 25) "the job samples stop at the cap of 25 ($($sampleHeaders.Count))"
    Assert-True ($jobSampleText -match '(?m)^==== Job samples: 25 JobTypes of 33 CBackupJob\.GetAll\(\) jobs \(cap 25\)') 'the job samples part counts the samples, the jobs and the cap'
} else {
    # Every JobType CBackupJob.GetAll() returns in the default world has a sample; a job only
    # CBackupJob::Get(Id) finds (Job-VM-Former) and typed-only jobs don't.
    $expectedTypes = @('Backup', 'SimpleBackupCopyPolicy', 'VmbApiPolicyTempJob', 'EpAgentBackup', 'Replica', 'NasBackup', 'SimpleBackupCopyParentWorker', 'BackupSync')
    foreach ($t in $expectedTypes) { Assert-True ($sampleHeaders -ccontains $t) "JobType '$t' has a job sample" }
    Assert-True ($sampleHeaders.Count -eq $expectedTypes.Count) "only GetAll() JobTypes have a job sample ($($sampleHeaders -join ', '))"
    Assert-True ($jobSampleText -match '(?m)^==== Job samples: 8 JobTypes of 11 CBackupJob\.GetAll\(\) jobs \(cap 25\)') 'the job samples part counts the samples, the jobs and the cap'
    Assert-True ($jobSampleText -notmatch "job 'Job-VM-Former'") 'a job GetAll() does not return is never a sample'
    # The first job of each JobType is its sample: Job-Copy-01 before Job-Copy-02.
    Assert-True ($jobSampleText -match "==== Job sample \[JobType\] = SimpleBackupCopyPolicy  \(job 'Job-Copy-01', ") 'the first job of a JobType is its sample'
}

# Each sample: the job, then its option tree under headings that name the full SDK path.
$copyTypes = @('SimpleBackupCopyPolicy', 'SimpleBackupCopyParentWorker', 'SimpleBackupCopyWorker', 'BackupSync')
$parts = @('-- CBackupJob', '-- CBackupJob.Options.BackupStorageOptions', '-- CBackupJob.Options.GfsPolicy',
    '-- CBackupJob.Options.GfsPolicy.Weekly', '-- CBackupJob.Options.GfsPolicy.Monthly', '-- CBackupJob.Options.GfsPolicy.Yearly',
    '-- CBackupJob.Options.BackupTargetOptions', '-- CBackupJob.Options.GenerationPolicy', '-- CBackupJob.Info')
foreach ($t in $sampleHeaders) {
    $block = [regex]::Match($jobSampleText, "(?s)==== Job sample \[JobType\] = $([regex]::Escape($t))  .*?(?=\r?\n==== |\z)").Value
    $headings = @([regex]::Matches($block, '(?m)^-- (\S+)') | ForEach-Object { '-- ' + $_.Groups[1].Value.TrimEnd(':') })
    foreach ($p in $parts) { Assert-True ($headings -ccontains $p) "the $t job sample has '$p'" }
    $hasContinuous = $headings -ccontains '-- CBackupJob.ScheduleOptions.OptionsContinuous'
    if ($copyTypes -contains $t) { Assert-True $hasContinuous "the $t copy job sample has '-- CBackupJob.ScheduleOptions.OptionsContinuous'" }
    else { Assert-True (-not $hasContinuous) "the $t job sample (not a copy job) has no ScheduleOptions.OptionsContinuous dump" }
}
if ($sc.Name -ne 'JobSampleCap') {
    # A part that is there is dumped whole; one that isn't says so on its heading.
    $copy = [regex]::Match($jobSampleText, '(?s)==== Job sample \[JobType\] = SimpleBackupCopyPolicy  .*?(?=\r?\n==== |\z)').Value
    Assert-True ($copy -match '(?m)^-- CBackupJob\.ScheduleOptions\.OptionsContinuous\r?\n\s*\r?\nEnabled\s*:') 'the copy job''s continuous-schedule options are dumped'
    Assert-True ($copy -match '(?m)^-- CBackupJob\.Options\.BackupTargetOptions\r?\n\s*\r?\nAlgorithm\s*:') 'the backup target options are dumped raw'
    $agent = [regex]::Match($jobSampleText, '(?s)==== Job sample \[JobType\] = EpAgentBackup  .*?(?=\r?\n==== |\z)').Value
    Assert-True ($agent -match '(?m)^-- CBackupJob\.Options\.BackupTargetOptions: none\r?$') 'a missing part is named as none'
}

# One option-tree path only (docs/vbr-sdk-notes.md). GenerationPolicy is read from Options only:
# its EnableCompactFull feeds CompactFullEnabled; GetOptions()'s copy is default filler.
Assert-True ($jobSampleText -notmatch '(?m)^-- (CBackupJob\.)?(GetOptions\(\)\.)?BackupStorageOptions') 'the identical BackupStorageOptions paths are not dumped again'
Assert-True ($jobSampleText -notmatch '(?m)^-- \S*GetOptions\(\)\.GenerationPolicy') 'GetOptions().GenerationPolicy is left out'
if ($sc.Name -ne 'JobSampleCap') {
    $vmJob = [regex]::Match($jobSampleText, '(?s)==== Job sample \[JobType\] = Backup  .*?(?=\r?\n==== |\z)').Value
    Assert-True ($vmJob -match '(?m)^-- CBackupJob\.Options\.GenerationPolicy\r?\n\s*\r?\nEnableCompactFull\s*:') 'the generation policy is dumped raw'
}

# Typed job samples expand GFSOptions where the object has one: the application policy does.
if ($sc.Name -ne 'JobSampleCap') {
    $typed = [regex]::Match($run.Probe, '(?s)==== Job sample from Get-VBRApplicationBackupJob\r?\n.*?(?=\r?\n==== |\z)').Value
    Assert-True ($typed -ne '') 'the probe has the Get-VBRApplicationBackupJob job sample'
    foreach ($p in '-- Get-VBRApplicationBackupJob.GFSOptions', '-- Get-VBRApplicationBackupJob.GFSOptions.WeeklyOptions',
            '-- Get-VBRApplicationBackupJob.GFSOptions.MonthlyOptions', '-- Get-VBRApplicationBackupJob.GFSOptions.YearlyOptions') {
        Assert-True ($typed -match ('(?m)^' + [regex]::Escape($p) + '\r?$')) "the typed job sample has '$p'"
    }
    $noGfs = [regex]::Match($run.Probe, '(?s)==== Job sample from Get-VBRPluginJob\r?\n.*?(?=\r?\n==== |\z)').Value
    Assert-True ($noGfs -ne '' -and $noGfs -notmatch 'GFSOptions') 'a typed job sample with no GFSOptions has no GFSOptions heading'

    # The other nested options the Jobs columns read from typed jobs, each under its own heading
    # where the object has the property: an agent job's synthetic and compact full options
    # (SyntheticFullEnabled, CompactFullEnabled), a copy job's storage options (EncryptionEnabled).
    $agentTyped = [regex]::Match($run.Probe, '(?s)==== Job sample from Get-VBRComputerBackupJob\r?\n.*?(?=\r?\n==== |\z)').Value
    Assert-True ($agentTyped -match '(?m)^-- Get-VBRComputerBackupJob\.SyntheticFullOptions\r?\n\s*\r?\nEnabled\s*:') 'the agent job sample dumps SyntheticFullOptions'
    Assert-True ($agentTyped -match '(?m)^-- Get-VBRComputerBackupJob\.CompactFullOptions\r?\n\s*\r?\nEnabled\s*:') 'the agent job sample dumps CompactFullOptions'
    $copyTyped = [regex]::Match($run.Probe, '(?s)==== Job sample from Get-VBRBackupCopyJob\r?\n.*?(?=\r?\n==== |\z)').Value
    Assert-True ($copyTyped -match '(?m)^-- Get-VBRBackupCopyJob\.StorageOptions\r?\n\s*\r?\nEncryptionEnabled\s*:') 'the copy job sample dumps StorageOptions'
    Assert-True ($noGfs -notmatch '(?m)^-- \S*\.(StorageOptions|SyntheticFullOptions|CompactFullOptions)') 'a typed job sample without those options has no heading for them'
}

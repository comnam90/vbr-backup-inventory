# Probe_*.txt child backup samples (S3, #80): for each backup sample key [JobType|JobLinkState],
# the first child backup of that sample's backup, dumped whole, with the child's BackupPlatform under
# its own heading. A sample with no child says so. Checks the shape and counts, not the values,
# which the mock only echoes back. Runs inside tests/Test-Collector.ps1 with $run.

$childText = [regex]::Match($run.Probe, '(?s)==== Child backup samples: .*?(?=\r?\n==== (?!Child backup sample )|\z)').Value
Assert-True ($childText -ne '') 'the probe has a child backup samples part'
# 12 backup samples in the default world; 4 of their backups have children: Job-VM-Daily
# (PerVmParentBackup|Linked, 2 VM children), Job-Agent-01 (EpAgentBackup|Linked, 1 agent child),
# Copy-Plugin-01 (PluginBackupCopyPolicy|NoJob, 1 worker) and Job-AHV-01 (VmbApiPolicyTempJob|Linked,
# 2 per-VM children).
Assert-True ($run.Probe -match '==== Child backup samples: 4 of 12 backup samples have a child backup') 'the child samples part counts the samples with a child'

$headers = @([regex]::Matches($childText, '(?m)^==== Child backup sample \[JobType\|JobLinkState\] = ([^\s:]+)') | ForEach-Object { $_.Groups[1].Value })
Assert-Equal 12 $headers.Count 'one child sample heading per backup sample key'
Assert-Equal 12 @($headers | Sort-Object -Unique).Count 'no backup sample key has two child samples'
$withChild = @([regex]::Matches($childText, '(?m)^==== Child backup sample \[JobType\|JobLinkState\] = \S+  \(parent ''[^'']+'', \d+ child backups?\)\r?$')).Count
$noChild = @([regex]::Matches($childText, '(?m)^==== Child backup sample \[JobType\|JobLinkState\] = \S+: no child backup  \(parent ''[^'']+''\)\r?$')).Count
Assert-Equal 4 $withChild 'four samples dump a child'
Assert-Equal 7 $noChild 'seven say they have none'
# Broken-Files-01 (Backup|NoJob): both child calls throw, so its sample names the errors rather
# than claiming no child.
Assert-True ($childText -match '(?m)^==== Child backup sample \[JobType\|JobLinkState\] = Backup\|NoJob: child backups could not be read  \(parent ''Broken-Files-01''\): GetAllChildBackupsIncludingThis threw: .+; FindChildBackups threw: .+$') 'a sample whose child calls throw names the errors'

# The AHV backup's sample: its first child dumped, then its BackupPlatform under its own heading.
$ahvHeader = [regex]::Escape("==== Child backup sample [JobType|JobLinkState] = VmbApiPolicyTempJob|Linked  (parent 'Job-AHV-01', 2 child backups)")
$ahv = [regex]::Match($childText, "(?s)$ahvHeader.*?(?=\r?\n==== |\z)").Value
Assert-True ($ahv -ne '') 'the AHV backup sample names its parent and child count'
Assert-True ($ahv -match '(?m)^-- CBackup\.\{GetAllChildBackupsIncludingThis\(\), FindChildBackups\(\)\}\[0\]\r?$') 'the AHV sample has the child heading, naming both child calls'
Assert-True ($ahv -match '(?m)^-- CBackup\.\{GetAllChildBackupsIncludingThis\(\), FindChildBackups\(\)\}\[0\]\.BackupPlatform\r?$') 'the AHV sample has the BackupPlatform heading'
Assert-True ($ahv -match '(?m)^ParentBackupId\s*:') 'the child is dumped whole'
Assert-True ($ahv -match '(?m)^IsVmbAPIPlatform\s*:') 'BackupPlatform is dumped under its heading'
Assert-Equal 1 @([regex]::Matches($ahv, '(?m)^-- CBackup\.\{GetAllChildBackupsIncludingThis\(\), FindChildBackups\(\)\}\[\d+\]\r?$')).Count 'only the first child is dumped'

# A child with no BackupPlatform property (the VM children in the mock) says so.
$vm = [regex]::Match($childText, '(?s)==== Child backup sample \[JobType\|JobLinkState\] = PerVmParentBackup\|Linked  .*?(?=\r?\n==== |\z)').Value
Assert-True ($vm -match '(?m)^-- CBackup\.\{GetAllChildBackupsIncludingThis\(\), FindChildBackups\(\)\}\[0\]\r?$') 'the VM sample dumps its child'
Assert-True ($vm -match '(?m)^-- CBackup\.\{GetAllChildBackupsIncludingThis\(\), FindChildBackups\(\)\}\[0\]\.BackupPlatform: none\r?$') 'a child with no BackupPlatform says none'

# A sample with no child dumps nothing under it.
$orphan = [regex]::Match($childText, '(?s)==== Child backup sample \[JobType\|JobLinkState\] = Backup\|JobNotFound: no child backup.*?(?=\r?\n==== |\z)').Value
Assert-True ($orphan -ne '' -and $orphan -notmatch '(?m)^-- ') 'a sample with no child has no dump'

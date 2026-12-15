# Probe_*.txt NAS samples, scenario tests/mock/scenarios/NasBackups.ps1: the raw objects behind the
# NAS rows, so a customer run that looks wrong can be read without a second run. One sample per
# [JobType|JobLinkState], from the first NAS backup of that kind with a readable share: the backup,
# that share's newest point, its CNasBackup, the point's CNasBackupPoint, and the short-term and
# long-term parts. Runs inside tests/Test-Collector.ps1 with $run.

$nasSampleText = [regex]::Match($run.Probe, '(?s)==== NAS samples: .*?(?=\r?\n==== (?!NAS sample )|\z)').Value
Assert-True ($nasSampleText -ne '') 'the probe has a NAS samples part'
Assert-True ($run.Probe -match '==== NAS samples: 3 of 7 NAS backups') 'the NAS samples part counts the samples and the NAS backups'

# Linked: NAS-Backup-01, the first of its kind; share-a, since share-b's CNasBackup can't be read.
$linkedHeader = [regex]::Escape("==== NAS sample [JobType|JobLinkState] = NasBackup|Linked  (backup 'NAS-Backup-01', share '\\nas-01\share-a')")
$linked = [regex]::Match($nasSampleText, "(?s)$linkedHeader.*?(?=\r?\n==== |\z)").Value
Assert-True ($linked -ne '') 'the linked sample is the first linked NAS backup, on its readable share'
foreach ($part in '-- Get-VBRUnstructuredBackup', '-- Get-VBRUnstructuredBackupRestorePoint (newest point of the share)',
        '-- CNasBackup', '-- CNasBackup.Info', '-- CNasBackupPoint', '-- CNasBackupPoint.Info',
        '-- Short-term part (GetNasBackupShortTerm)', '-- Short-term part .Info', '-- Short-term extents (GetNasBackupTermExtentInfo)',
        '-- Long-term part (FindNasBackupLongTerm): none') {
    Assert-True ($linked.Contains($part)) "the linked sample has '$part'"
}
# The newest point of share-a is ...022 (the cmdlet lists ...021 first), and its CNasBackupPoint
# comes from the same GetNasPoints() read as the rows, so its ProtectedSize shows.
Assert-True ($linked -match 'e4600000-0000-0000-0000-000000000022') 'the sample point is the share''s newest'
Assert-True ($linked -notmatch 'e4600000-0000-0000-0000-000000000021') 'only the newest point is dumped'
Assert-True ($linked -match 'ProtectedSize\s*:\s*9100000000') 'the CNasBackupPoint.Info is dumped'
Assert-True ($linked -match 'ExtentId\s*:\s*' + [regex]::Escape([string]$ids.RepoLocal)) 'the short-term extents are dumped'

# The other kinds: an orphaned copy (NoJob) and a copy whose job is gone (JobNotFound). NAS-Copy-01
# comes first among JobNotFound but has no shares, so NAS-Copy-Gone-01 is the sample.
Assert-True ($nasSampleText -match "==== NAS sample \[JobType\|JobLinkState\] = \|NoJob  \(backup 'NAS-Copy-Orphan-01', ") 'the orphaned copy has a sample'
Assert-True ($nasSampleText -match "==== NAS sample \[JobType\|JobLinkState\] = \|JobNotFound  \(backup 'NAS-Copy-Gone-01', ") 'a backup with no readable share is passed over for its kind'
Assert-True ($nasSampleText -notmatch "backup 'NAS-Copy-01'") 'a NAS backup with no shares is never a sample'

# A CNasBackup's Salt, on it and on its Info, is left out of every dump. (The mock's Info prints
# its fields on its parent's Info line, Salt too; the real Info's summary line has no Salt.)
Assert-True ($run.Probe -notmatch '(?m)^\s*Salt\s*:') 'no Salt property is dumped'
Assert-True ($nasSampleText -match '(?m)^-- CNasBackup\.Info\s+BackupId\s*:') 'the CNasBackup.Info dump still shows its other properties'

# The samples stay out of the joins tool's NAS probe parsing: its probe checks still skip.
Assert-True ($nasSampleText -notmatch '(?m)^== NAS backup Id=|^\s+(newest|oldest) point ') 'the samples share no line shape with the removed NAS probe section'

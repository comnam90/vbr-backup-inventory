# Probe_*.txt refused backup samples (S4, #81): one backup per JobType among those Get-VBRRestorePoint
# refuses (PointsRead RefusedPlugin, their files in StorageFiles_*.csv), dumped whole, then its first
# GetAllStorages() file and its first child backup, if any, each under its own heading. The default
# world refuses an SQL plug-in backup (no child) and a plug-in backup copy (one child worker).
# Runs inside tests/Test-Collector.ps1 with $run and $ids.

$refusedText = [regex]::Match($run.Probe, '(?s)==== Refused backup samples: .*?(?=\r?\n==== (?!Refused backup sample )|\z)').Value
Assert-True ($refusedText -ne '') 'the probe has a refused backup samples part'
Assert-True ($run.Probe -notmatch "Probe section 'Refused backup samples' failed") 'the refused backup samples section did not fail'
Assert-True ($refusedText -match '==== Refused backup samples: 2 of 2 refused backups') 'the part counts the samples and the refused backups'

function Get-RefusedSample([string]$JobType) {
    [regex]::Match($refusedText, "(?s)==== Refused backup sample \[JobType\] = $JobType  \(backup '[^']*'\).*?(?=\r?\n==== |\z)").Value
}
$sql = Get-RefusedSample 'MSSQLPluginBackup'
$copy = Get-RefusedSample 'PluginBackupCopyPolicy'
Assert-True ($sql -ne '') 'the SQL plug-in backup has a sample'
Assert-True ($copy -ne '') 'the plug-in backup copy has a sample'
Assert-Equal 2 ([regex]::Matches($refusedText, '(?m)^==== Refused backup sample \[JobType\] = ').Count) 'one sample per refused JobType'
# Only refused backups: a hypervisor plug-in parent (refused, but read through its children) and a
# backup whose read failed for another reason are not samples.
Assert-True ($refusedText -notmatch '\[JobType\] = (VmbApiPolicyTempJob|OracleRMANBackupCopyWorker) ') 'only refused top-level backups are samples'

foreach ($s in @($sql, $copy)) {
    Assert-True ($s -match '(?m)^-- CBackup\r?$') 'each sample dumps the backup'
    Assert-True ($s.Contains('-- CBackup.GetAllStorages()[0]')) 'each sample dumps its first storage file'
    Assert-True ($s -match '(?m)^-- CBackup\.GetAllStorages\(\)\[0\]  \(of \d+\)\r?\n\s*\r?\n\w+\s*:') 'the storage file dump is not empty'
}
Assert-True ($sql -match [regex]::Escape([string]$ids.StorageSqlFull)) 'the SQL sample''s storage file is its first'
Assert-True ($sql.Contains('-- CBackup.{GetAllChildBackupsIncludingThis(), FindChildBackups()}: none')) 'a backup with no child says so, naming both child calls'
Assert-True ($copy.Contains('-- CBackup.{GetAllChildBackupsIncludingThis(), FindChildBackups()}[0]')) 'the plug-in copy dumps its first child, naming both child calls'
Assert-True ($copy -match [regex]::Escape([string]$ids.BackupPlugCopyWk)) 'the child dumped is the copy worker'

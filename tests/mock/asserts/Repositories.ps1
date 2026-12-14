# Repositories_*.csv: one row per repository, SOBR and extent.
# Runs inside tests/Test-Collector.ps1 with $run (Get-MockRun) and $ids (MockIds.ps1).

Assert-HeaderStartsWith $run.Files.Repo @('Kind', 'Name', 'Id', 'Type', 'Sobr',
    'CapacityTierEnabled', 'CapacityTierCopy', 'CapacityTierMove', 'OperationalRestoreDays',
    'CapacityOverrideEnabled', 'CapacityOverrideThresholdPct', 'ArchiveTierEnabled', 'ArchiveTierCopy',
    'ArchiveTierMove', 'ArchiveOlderThanDays', 'CostOptimizedArchive', 'ArchiveFullBackupMode',
    'CapacityTierEncryptionEnabled', 'ArchiveTierEncryptionEnabled', 'IsVault') 'Repositories'
Assert-Equal 9 $run.Repo.Count 'Repositories row count'

# SOBR tier columns, empty on every row that isn't a SOBR.
$tierEmpty = [ordered]@{
    CapacityTierEnabled = $null; CapacityTierCopy = $null; CapacityTierMove = $null; OperationalRestoreDays = $null
    CapacityOverrideEnabled = $null; CapacityOverrideThresholdPct = $null; ArchiveTierEnabled = $null; ArchiveTierCopy = $null
    ArchiveTierMove = $null; ArchiveOlderThanDays = $null; CostOptimizedArchive = $null; ArchiveFullBackupMode = $null
    CapacityTierEncryptionEnabled = $null; ArchiveTierEncryptionEnabled = $null
}
function Join-Expected { param($A, $B) $o = [ordered]@{}; foreach ($k in $A.Keys) { $o[$k] = $A[$k] }; foreach ($k in $B.Keys) { $o[$k] = $B[$k] }; $o }

Assert-Row (Find-Row $run.Repo 'Id' $ids.RepoLocal) (Join-Expected ([ordered]@{ Kind = 'Repository'; Name = 'Repo-Local-01'; Type = 'WinLocal'; Sobr = $null; IsVault = 'False' }) $tierEmpty) 'simple repository'
Assert-Row (Find-Row $run.Repo 'Id' $ids.RepoCopy) (Join-Expected ([ordered]@{ Kind = 'Repository'; Name = 'Repo-Copy-01'; Type = 'LinuxHardened'; Sobr = $null; IsVault = 'False' }) $tierEmpty) 'copy target repository'
Assert-Row (Find-Row $run.Repo 'Id' $ids.PerfExtent) (Join-Expected ([ordered]@{ Kind = 'PerformanceExtent'; Name = 'Extent-Perf-01'; Type = 'WinLocal'; Sobr = 'SOBR-Main'; IsVault = 'False' }) $tierEmpty) 'performance extent'
Assert-Row (Find-Row $run.Repo 'Id' $ids.CapExtent) (Join-Expected ([ordered]@{ Kind = 'CapacityExtent'; Name = 'Cap-Object-01'; Type = 'AmazonS3'; Sobr = 'SOBR-Main'; IsVault = 'False' }) $tierEmpty) 'capacity extent'
Assert-Row (Find-Row $run.Repo 'Id' $ids.ArchExtent) (Join-Expected ([ordered]@{ Kind = 'ArchiveExtent'; Name = 'Arch-Glacier-01'; Type = 'AmazonS3Glacier'; Sobr = 'SOBR-Main'; IsVault = 'False' }) $tierEmpty) 'archive extent'

# SOBR-Main: both tiers on; capacity copies, archive moves.
Assert-Row (Find-Row $run.Repo 'Id' $ids.Sobr) ([ordered]@{
    Kind = 'SOBR'; Name = 'SOBR-Main'; Type = 'ScaleOut'; Sobr = 'SOBR-Main'
    CapacityTierEnabled = 'True'; CapacityTierCopy = 'True'; CapacityTierMove = 'False'; OperationalRestoreDays = '14'
    CapacityOverrideEnabled = 'True'; CapacityOverrideThresholdPct = '80'; ArchiveTierEnabled = 'True'; ArchiveTierCopy = 'False'
    ArchiveTierMove = 'True'; ArchiveOlderThanDays = '30'; CostOptimizedArchive = 'True'; ArchiveFullBackupMode = 'False'
    CapacityTierEncryptionEnabled = 'True'; ArchiveTierEncryptionEnabled = 'False'; IsVault = 'False'
}) 'SOBR with both tiers on'

# SOBR-Vault: both tiers off with every copy/move flag left True (effective values read False),
# ArchivePeriod 90 (empty: archive tier off), and an override threshold that throws (empty).
Assert-Row (Find-Row $run.Repo 'Id' $ids.SobrVault) ([ordered]@{
    Kind = 'SOBR'; Name = 'SOBR-Vault'; Type = 'ScaleOut'; Sobr = 'SOBR-Vault'
    CapacityTierEnabled = 'False'; CapacityTierCopy = 'False'; CapacityTierMove = 'False'; OperationalRestoreDays = '7'
    CapacityOverrideEnabled = 'False'; CapacityOverrideThresholdPct = $null; ArchiveTierEnabled = 'False'; ArchiveTierCopy = 'False'
    ArchiveTierMove = 'False'; ArchiveOlderThanDays = $null; CostOptimizedArchive = 'False'; ArchiveFullBackupMode = 'False'
    CapacityTierEncryptionEnabled = 'False'; ArchiveTierEncryptionEnabled = 'False'; IsVault = 'False'
}) 'SOBR with both tiers off'

# The same Vault reports VeeamVault as a performance extent and DataCloudVault as a capacity extent.
Assert-Row (Find-Row $run.Repo 'Id' $ids.VaultPerfExtent) (Join-Expected ([ordered]@{ Kind = 'PerformanceExtent'; Name = 'Vault-Perf-01'; Type = 'VeeamVault'; Sobr = 'SOBR-Vault'; IsVault = 'True' }) $tierEmpty) 'Vault performance extent'
Assert-Row (Find-Row $run.Repo 'Id' $ids.VaultCapExtent) (Join-Expected ([ordered]@{ Kind = 'CapacityExtent'; Name = 'Vault-Cap-01'; Type = 'DataCloudVault'; Sobr = 'SOBR-Vault'; IsVault = 'True' }) $tierEmpty) 'Vault capacity extent'

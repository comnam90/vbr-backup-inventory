# Repositories_*.csv: one row per repository, SOBR and extent.
# Runs inside tests/Test-Collector.ps1 with $run (Get-MockRun) and $ids (MockIds.ps1).

Assert-HeaderStartsWith $run.Files.Repo @('Kind', 'Name', 'Id', 'Type', 'Sobr',
    'CapacityTierEnabled', 'CapacityTierCopy', 'CapacityTierMove', 'OperationalRestoreDays',
    'CapacityOverrideEnabled', 'CapacityOverrideThresholdPct', 'ArchiveTierEnabled', 'ArchiveTierCopy',
    'ArchiveTierMove', 'ArchiveOlderThanDays', 'CostOptimizedArchive', 'ArchiveFullBackupMode',
    'CapacityTierEncryptionEnabled', 'ArchiveTierEncryptionEnabled',
    'ImmutabilityEnabled', 'ImmutabilityDays', 'ImmutabilityMode', 'ExtentStatus', 'SizeLimitGB',
    'IsVault', 'StandaloneEncryptionEnabled', 'CapacityBytes', 'FreeBytes', 'UsedBytes') 'Repositories'
# Access permission users, types and keys are never collected.
$repoHeader = @(Get-CsvHeader $run.Files.Repo)
foreach ($c in 'Users', 'PermissionType', 'EncryptionKey') { Assert-True (-not ($repoHeader -contains $c)) "Repositories has no $c column" }
Assert-Equal 10 $run.Repo.Count 'Repositories row count'

# SOBR tier columns, empty on every row that isn't a SOBR.
$tierEmpty = [ordered]@{
    CapacityTierEnabled = $null; CapacityTierCopy = $null; CapacityTierMove = $null; OperationalRestoreDays = $null
    CapacityOverrideEnabled = $null; CapacityOverrideThresholdPct = $null; ArchiveTierEnabled = $null; ArchiveTierCopy = $null
    ArchiveTierMove = $null; ArchiveOlderThanDays = $null; CostOptimizedArchive = $null; ArchiveFullBackupMode = $null
    CapacityTierEncryptionEnabled = $null; ArchiveTierEncryptionEnabled = $null
}

# Immutability, status, size limit and standalone encryption by row (#35).
# Repo-Local-01: immutability settings and access permissions both throw (unreadable: empty).
# Repo-Copy-01: hardened, immutable 30 days; standalone encryption on.
# Extent-Perf-01: VBR 12 shaped settings (no ImmutabilityMode), immutability off, in maintenance.
# Cap-Object-01: object repository with an explicit flag (True), 2048 GiB limit.
# Arch-Glacier-01: explicit flag False with a 90-day period (Days empty).
# Vault-Perf-01: settings on, 7 days. Vault-Cap-01: no flag, 14-day period (True), limit off.
$immSobr = [ordered]@{ ImmutabilityEnabled = $null; ImmutabilityDays = $null; ImmutabilityMode = $null; ExtentStatus = $null; SizeLimitGB = $null; StandaloneEncryptionEnabled = $null }
Assert-Row (Find-Row $run.Repo 'Id' $ids.RepoLocal) ([ordered]@{ ImmutabilityEnabled = $null; ImmutabilityDays = $null; ImmutabilityMode = $null; ExtentStatus = $null; SizeLimitGB = $null; StandaloneEncryptionEnabled = $null }) 'simple repository: unreadable immutability and permissions'
Assert-Row (Find-Row $run.Repo 'Id' $ids.RepoCopy) ([ordered]@{ ImmutabilityEnabled = 'True'; ImmutabilityDays = '30'; ImmutabilityMode = 'ByRetentionSettings'; ExtentStatus = $null; SizeLimitGB = $null; StandaloneEncryptionEnabled = 'True' }) 'hardened repository immutability'
Assert-Row (Find-Row $run.Repo 'Id' $ids.PerfExtent) ([ordered]@{ ImmutabilityEnabled = 'False'; ImmutabilityDays = $null; ImmutabilityMode = $null; ExtentStatus = 'Maintenance'; SizeLimitGB = $null; StandaloneEncryptionEnabled = $null }) 'performance extent immutability (VBR 12 shape)'
Assert-Row (Find-Row $run.Repo 'Id' $ids.CapExtent) ([ordered]@{ ImmutabilityEnabled = 'True'; ImmutabilityDays = '30'; ImmutabilityMode = 'RepositoryRetention'; ExtentStatus = 'Normal'; SizeLimitGB = '2048'; StandaloneEncryptionEnabled = $null }) 'capacity extent with flag and size limit'
Assert-Row (Find-Row $run.Repo 'Id' $ids.ArchExtent) ([ordered]@{ ImmutabilityEnabled = 'False'; ImmutabilityDays = $null; ImmutabilityMode = 'BackupRetention'; ExtentStatus = 'Normal'; SizeLimitGB = $null; StandaloneEncryptionEnabled = $null }) 'archive extent with flag off and a period'
Assert-Row (Find-Row $run.Repo 'Id' $ids.VaultPerfExtent) ([ordered]@{ ImmutabilityEnabled = 'True'; ImmutabilityDays = '7'; ImmutabilityMode = 'ByRepositorySettings'; ExtentStatus = 'Normal'; SizeLimitGB = $null; StandaloneEncryptionEnabled = $null }) 'Vault performance extent immutability'
Assert-Row (Find-Row $run.Repo 'Id' $ids.VaultCapExtent) ([ordered]@{ ImmutabilityEnabled = 'True'; ImmutabilityDays = '14'; ImmutabilityMode = 'BackupRetention'; ExtentStatus = 'Normal'; SizeLimitGB = $null; StandaloneEncryptionEnabled = $null }) 'Vault capacity extent: period without a flag'
Assert-Row (Find-Row $run.Repo 'Id' $ids.Sobr) (Join-Expected ([ordered]@{ StandaloneEncryptionEnabled = 'False' }) ([ordered]@{
    ImmutabilityEnabled = $null; ImmutabilityDays = $null; ImmutabilityMode = $null; ExtentStatus = $null; SizeLimitGB = $null })) 'SOBR row: no immutability or status; standalone encryption read on the SOBR'
Assert-Row (Find-Row $run.Repo 'Id' $ids.SobrVault) $immSobr 'Vault SOBR row: no immutability or status'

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

# Capacity and free space from GetContainer() (CachedTotalSpace, CachedFreeSpace), in bytes.
# Empty when the container can't be read, on SOBR rows, and on object repositories with no size
# limit (the console shows N/A there).
Assert-Row (Find-Row $run.Repo 'Id' $ids.RepoCopy) ([ordered]@{ CapacityBytes = '2199023255552'; FreeBytes = '1374389534720' }) 'repository space in bytes'
Assert-Row (Find-Row $run.Repo 'Id' $ids.PerfExtent) ([ordered]@{ CapacityBytes = '536870912000'; FreeBytes = '214748364800' }) 'extent space from InGigabytes when InBytes is absent'
Assert-Row (Find-Row $run.Repo 'Id' $ids.CapExtent) ([ordered]@{ CapacityBytes = '2199023255552'; FreeBytes = '1649267441664' }) 'object extent with a size limit: space read'
Assert-Row (Find-Row $run.Repo 'Id' $ids.VaultCapExtent) ([ordered]@{ CapacityBytes = $null; FreeBytes = $null }) 'object extent with no size limit: space empty'
Assert-Row (Find-Row $run.Repo 'Id' $ids.RepoLocal) ([ordered]@{ CapacityBytes = $null; FreeBytes = $null }) 'unreadable container: space empty'
Assert-Row (Find-Row $run.Repo 'Id' $ids.Sobr) ([ordered]@{ CapacityBytes = $null; FreeBytes = $null }) 'SOBR row: no space'
# The probe dumps one repository of each Type for the console's Used Space source.
Assert-True ($run.Probe -match "==== Space: 'Repo-Copy-01' Type LinuxHardened") 'probe dumps repository space'
Assert-True ($run.Probe -match 'CachedTotalSpace') 'probe dumps the container sizes'
Assert-Row (Find-Row $run.Repo 'Id' $ids.VaultPerfExtent) ([ordered]@{ CapacityBytes = $null; FreeBytes = $null }) 'unlimited Vault: -1 reads empty'
Assert-Row (Find-Row $run.Repo 'Id' $ids.VaultAwsRepo) ([ordered]@{ Type = 'VeeamVaultAws'; IsVault = 'True' }) 'Vault on AWS is a Vault'
# UsedBytes: the console's Used Space, read for the repository's own Id (an extent's repository).
Assert-Row (Find-Row $run.Repo 'Id' $ids.RepoCopy) ([ordered]@{ UsedBytes = '3298534883328' }) 'repository used space'
Assert-Row (Find-Row $run.Repo 'Id' $ids.VaultPerfExtent) ([ordered]@{ CapacityBytes = $null; UsedBytes = '22763326259' }) 'unlimited Vault extent: used space without capacity'
Assert-Row (Find-Row $run.Repo 'Id' $ids.RepoLocal) ([ordered]@{ UsedBytes = $null }) 'unreadable used space: empty'
Assert-Row (Find-Row $run.Repo 'Id' $ids.Sobr) ([ordered]@{ UsedBytes = $null }) 'SOBR row: no used space'
# Capacity and archive extents: the method doesn't count data offloaded to them, so they read empty, not 0.
Assert-Row (Find-Row $run.Repo 'Id' $ids.CapExtent) ([ordered]@{ UsedBytes = $null }) 'capacity extent: no used space'
Assert-Row (Find-Row $run.Repo 'Id' $ids.ArchExtent) ([ordered]@{ UsedBytes = $null }) 'archive extent: no used space'
Assert-Row (Find-Row $run.Repo 'Id' $ids.VaultCapExtent) ([ordered]@{ UsedBytes = $null }) 'Vault capacity extent: no used space'

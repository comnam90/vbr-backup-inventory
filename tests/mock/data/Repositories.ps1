# Mock data: repositories, the scale-out repository and its extents (Repositories_*.csv).
# SOBR-Main: performance extent Extent-Perf-01, capacity extent Cap-Object-01, archive extent
# Arch-Glacier-01. Capacity and archive extent Ids equal their repository Ids (sdk notes).

# Block repositories have GetImmutabilitySettings(); pass -Immutability to set what it returns
# (default: off, 7 days, ByRepositorySettings). Object storage repositories (capacity and
# archive tiers) have no such method on a real server: pass -NoImmutabilitySettings and give
# their BackupImmutabilityEnabled / ImmutabilityPeriod / ImmutabilityMode through -Extra.
function New-MockRepository {
    param([string]$Id, [string]$Name, [string]$Type, [hashtable]$Extra, [System.Collections.IDictionary]$Immutability, [switch]$NoImmutabilitySettings)
    $r = [pscustomobject][ordered]@{ Id = [guid]$Id; Name = $Name; Type = $Type }
    if ($Extra) { foreach ($k in $Extra.Keys) { $r | Add-Member -NotePropertyName $k -NotePropertyValue $Extra[$k] -Force } }
    if (-not $NoImmutabilitySettings) {
        if (-not $Immutability) { $Immutability = [ordered]@{ IsEnabled = $false; IntervalDays = 7; ImmutabilityMode = 'ByRepositorySettings' } }
        $r | Add-Member -NotePropertyName MockImmutability -NotePropertyValue ([pscustomobject]$Immutability)
        Add-MockMethod $r 'GetImmutabilitySettings' { $this.MockImmutability }
    }
    $r
}

# A repository's GetContainer() result: CachedTotalSpace and CachedFreeSpace sizes, as vHC reads
# them. -GigabytesOnly gives sizes with InGigabytes but no InBytes, the fallback the collector reads.
function Add-MockContainer {
    param($Repo, [long]$TotalBytes, [long]$FreeBytes, [switch]$GigabytesOnly)
    $size = {
        param([long]$b)
        if ($GigabytesOnly) { [pscustomobject]@{ InGigabytes = [double]($b / 1GB) } }
        else { [pscustomobject]@{ InBytes = $b; InGigabytes = [double]($b / 1GB) } }
    }
    $Repo | Add-Member -NotePropertyName MockContainer -NotePropertyValue ([pscustomobject]@{
        CachedTotalSpace = & $size $TotalBytes; CachedFreeSpace = & $size $FreeBytes }) -Force
    Add-MockMethod $Repo 'GetContainer' { $this.MockContainer }
}

# Vault-Aws-01: a Veeam Data Cloud Vault on AWS (Type VeeamVaultAws, 13.1.2.57).
$global:MockVbr.Repositories.Add((New-MockRepository $ids.VaultAwsRepo 'Vault-Aws-01' 'VeeamVaultAws'))

# Repo-Local-01: immutability settings and access permissions can't be read (both throw).
$repoLocal = New-MockRepository $ids.RepoLocal 'Repo-Local-01' 'WinLocal'
Add-MockMethod $repoLocal 'GetImmutabilitySettings' { throw 'mock: immutability settings unreadable' }
Add-MockMethod $repoLocal 'GetContainer' { throw 'mock: container unreadable' }
$global:MockVbr.Repositories.Add($repoLocal)
$global:MockVbr.EPPermissions[$ids.RepoLocal] = 'throw'
# Repo-Copy-01: hardened repository, immutable for 30 days; standalone encryption on. The
# permission object also carries the users and type the collector must not export.
$repoCopy = New-MockRepository $ids.RepoCopy 'Repo-Copy-01' 'LinuxHardened' -Immutability ([ordered]@{ IsEnabled = $true; IntervalDays = 30; ImmutabilityMode = 'ByRetentionSettings' })
# Its Options (the probe's repository sample only) hold settings worth reading, such as
# Uncompress, and the object storage identifiers the probe dump must leave out (13.2.0.193).
$repoCopy | Add-Member -NotePropertyName Options -NotePropertyValue ([pscustomobject][ordered]@{
    OneBackupFilePerVm = $true; Uncompress = $false; StorageClass = 'Standard'
    ClientId = 'mock-client-id'; ServicePoint = 'https://mock-endpoint.invalid'
    IamEndpoint = 'https://mock-iam.invalid'; StsEndpoint = 'https://mock-sts.invalid'
    BucketName = 'mock-bucket'; ContainerName = 'mock-container'; FolderName = 'mock-folder'
    VaultId = 'mock-vault-id'; VaultName = 'mock-vault-name'
})
# 2 TiB capacity, 1.25 TiB free.
Add-MockContainer $repoCopy 2199023255552 1374389534720
$global:MockVbr.Repositories.Add($repoCopy)
$global:MockVbr.EPPermissions[$ids.RepoCopy] = [pscustomobject][ordered]@{ RepositoryId = [guid]$ids.RepoCopy; PermissionType = 'Everyone'; Users = @('MOCK\user1'); IsEncryptionEnabled = $true; EncryptionKey = 'mock-key' }
# SOBR-Main: Get-VBREPPermission -Repository <SOBR> returns IsEncryptionEnabled False, no error
# (13.1.2.57, 13.2.0.193). SOBR-Vault has no permission object: empty. SOBR-Main's carries users,
# a type and a key, which the probe's repository sample must not print.
$global:MockVbr.EPPermissions[$ids.Sobr] = [pscustomobject][ordered]@{ RepositoryId = [guid]$ids.Sobr; PermissionType = 'Custom'; Users = @('MOCK\user2'); IsEncryptionEnabled = $false; EncryptionKey = 'mock-sobr-key' }

# Extent-Perf-01: VBR 12 shaped settings (no ImmutabilityMode), immutability off; in maintenance.
$perfRepo = New-MockRepository $ids.PerfExtentRepo 'Extent-Perf-01' 'WinLocal' -Immutability ([ordered]@{ IsEnabled = $false; IntervalDays = 7 })
# Space sizes with InGigabytes only: 500 GiB capacity, 200 GiB free.
Add-MockContainer $perfRepo 536870912000 214748364800 -GigabytesOnly
$perfExtent = [pscustomobject][ordered]@{ Id = [guid]$ids.PerfExtent; Name = 'Extent-Perf-01'; Repository = $perfRepo; Status = 'Maintenance' }
$sobr = [pscustomobject][ordered]@{
    Id                 = [guid]$ids.Sobr
    Name               = 'SOBR-Main'
    Extent             = @($perfExtent)
    # Tier policy (undocumented VBRScaleOutBackupRepository properties, docs/vbr-sdk-notes.md).
    EnableCapacityTier            = $true
    CapacityTierCopyPolicyEnabled = $true
    CapacityTierMovePolicyEnabled = $false
    OperationalRestorePeriod      = 14
    OverridePolicyEnabled         = $true
    OverrideSpaceThreshold        = 80
    ArchiveTierEnabled            = $true
    ArchiveTierCopyPolicyEnabled  = $false
    ArchiveTierMovePolicyEnabled  = $true
    ArchivePeriod                 = 30
    CostOptimizedArchiveEnabled   = $true
    ArchiveFullBackupModeEnabled  = $false
    EncryptionEnabled             = $true
    ArchiveTierEncryptionEnabled  = $false
}
$global:MockVbr.ScaleOut.Add($sobr)

# Object repositories with an explicit immutability flag. Archive: flag False with a period set.
$capRepo = New-MockRepository $ids.CapExtent 'Cap-Object-01' 'AmazonS3' -NoImmutabilitySettings -Extra @{
    BackupImmutabilityEnabled = $true; ImmutabilityPeriod = 30; ImmutabilityMode = 'RepositoryRetention'; SizeLimitEnabled = $true; SizeLimit = 2048 }
# Get-VBRCapacityExtent's Repository is a PowerShell info object with no GetContainer() (13.1.2.57);
# the collector reads the space from the core object CBackupRepository.Get returns for its Id.
# Size limit set: capacity and free read (2048 GiB, 1536 GiB free).
$capCore = New-MockObject ([ordered]@{ Id = [guid]$ids.CapExtent; Name = 'Cap-Object-01'; Type = 'AmazonS3' })
Add-MockContainer $capCore 2199023255552 1649267441664
[MockVbr.Store]::RepoById[$ids.CapExtent] = $capCore
$global:MockVbr.CapacityExtents[$ids.Sobr] = @(New-MockObject ([ordered]@{ Id = [guid]$ids.CapExtent; Repository = $capRepo; Status = 'Normal' }))

$archRepo = New-MockRepository $ids.ArchExtent 'Arch-Glacier-01' 'AmazonS3Glacier' -NoImmutabilitySettings -Extra @{
    ArchiveType = 'AmazonS3Glacier'; BackupImmutabilityEnabled = $false; ImmutabilityPeriod = 90; ImmutabilityMode = 'BackupRetention' }
$global:MockVbr.ArchiveExtents[$ids.Sobr] = @(New-MockObject ([ordered]@{ Id = [guid]$ids.ArchExtent; Repository = $archRepo; Status = 'Normal' }))

# SOBR-Vault: a Vault performance extent (Type VeeamVault) and the same Vault as its capacity
# extent (Type DataCloudVault). Both tiers are off but VBR leaves every copy/move flag True and
# ArchivePeriod at 90. OverrideSpaceThreshold throws when read (an unreadable source).
$vaultPerfRepo = New-MockRepository $ids.VaultPerfRepo 'Vault-Perf-01' 'VeeamVault' -Immutability ([ordered]@{ IsEnabled = $true; IntervalDays = 7; ImmutabilityMode = 'ByRepositorySettings' })
# No size limit: VBR caches -1 for capacity and free (13.1.2.57, 13.2.0.193).
Add-MockContainer $vaultPerfRepo -1 -1
$vaultPerfExtent = New-MockObject ([ordered]@{ Id = [guid]$ids.VaultPerfExtent; Name = 'Vault-Perf-01'; Repository = $vaultPerfRepo; Status = 'Normal' })
$sobrVault = [pscustomobject][ordered]@{
    Id                            = [guid]$ids.SobrVault
    Name                          = 'SOBR-Vault'
    Extent                        = @($vaultPerfExtent)
    EnableCapacityTier            = $false
    CapacityTierCopyPolicyEnabled = $true
    CapacityTierMovePolicyEnabled = $true
    OperationalRestorePeriod      = 7
    OverridePolicyEnabled         = $false
    ArchiveTierEnabled            = $false
    ArchiveTierCopyPolicyEnabled  = $true
    ArchiveTierMovePolicyEnabled  = $true
    ArchivePeriod                 = 90
    CostOptimizedArchiveEnabled   = $false
    ArchiveFullBackupModeEnabled  = $false
    EncryptionEnabled             = $false
    ArchiveTierEncryptionEnabled  = $false
}
$sobrVault | Add-Member -MemberType ScriptProperty -Name OverrideSpaceThreshold -Value { throw 'mock: OverrideSpaceThreshold unreadable' }
$global:MockVbr.ScaleOut.Add($sobrVault)

# A DataCloudVault capacity repository has no immutability flag, only a period; size limit off.
$vaultCapRepo = New-MockRepository $ids.VaultCapExtent 'Vault-Cap-01' 'DataCloudVault' -NoImmutabilitySettings -Extra @{
    ImmutabilityPeriod = 14; ImmutabilityMode = 'BackupRetention'; SizeLimitEnabled = $false; SizeLimit = 10240 }
# No size limit: the console shows N/A, so the container's figures are not exported.
Add-MockContainer $vaultCapRepo 0 0
$global:MockVbr.CapacityExtents[$ids.SobrVault] = @(New-MockObject ([ordered]@{ Id = [guid]$ids.VaultCapExtent; Repository = $vaultCapRepo; Status = 'Normal' }))

# The console's Used Space, from CBackupRepository.GetRepositoryBackupsSize(<repository Id>).
# Repo-Copy-01: 3 TiB of backups on 768 GiB of disk (a dedupe appliance's shape).
# Vault-Perf-01: unlimited Vault, still has a used figure. Others have no entry and throw.
[MockVbr.Store]::BackupsSizeById[$ids.RepoCopy] = 3298534883328
[MockVbr.Store]::BackupsSizeById[$ids.VaultPerfRepo] = 22763326259
# Capacity and archive extents: VBR's method reads 0 for them on 12.3 and 13.1 although the extent holds data.
[MockVbr.Store]::BackupsSizeById[$ids.CapExtent] = 0
[MockVbr.Store]::BackupsSizeById[$ids.ArchExtent] = 0

# Mock data: repositories, the scale-out repository and its extents (Repositories_*.csv).
# SOBR-Main: performance extent Extent-Perf-01, capacity extent Cap-Object-01, archive extent
# Arch-Glacier-01. Capacity and archive extent Ids equal their repository Ids (sdk notes).

function New-MockRepository {
    param([string]$Id, [string]$Name, [string]$Type, [hashtable]$Extra)
    $r = [pscustomobject][ordered]@{ Id = [guid]$Id; Name = $Name; Type = $Type }
    if ($Extra) { foreach ($k in $Extra.Keys) { $r | Add-Member -NotePropertyName $k -NotePropertyValue $Extra[$k] -Force } }
    Add-MockMethod $r 'GetImmutabilitySettings' { [pscustomobject]@{ IsEnabled = $false; IntervalDays = 7; ImmutabilityMode = 'RepositorySettings' } }
    $r
}

$global:MockVbr.Repositories.Add((New-MockRepository $ids.RepoLocal 'Repo-Local-01' 'WinLocal'))
$global:MockVbr.Repositories.Add((New-MockRepository $ids.RepoCopy 'Repo-Copy-01' 'LinuxHardened'))

$perfRepo = New-MockRepository $ids.PerfExtentRepo 'Extent-Perf-01' 'WinLocal'
$perfExtent = [pscustomobject][ordered]@{ Id = [guid]$ids.PerfExtent; Name = 'Extent-Perf-01'; Repository = $perfRepo; Status = 'Normal' }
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

$capRepo = New-MockRepository $ids.CapExtent 'Cap-Object-01' 'AmazonS3'
$global:MockVbr.CapacityExtents[$ids.Sobr] = @(New-MockObject ([ordered]@{ Id = [guid]$ids.CapExtent; Repository = $capRepo; Status = 'Normal' }))

$archRepo = New-MockRepository $ids.ArchExtent 'Arch-Glacier-01' 'AmazonS3Glacier' @{ ArchiveType = 'AmazonS3Glacier' }
$global:MockVbr.ArchiveExtents[$ids.Sobr] = @(New-MockObject ([ordered]@{ Id = [guid]$ids.ArchExtent; Repository = $archRepo; Status = 'Normal' }))

# SOBR-Vault: a Vault performance extent (Type VeeamVault) and the same Vault as its capacity
# extent (Type DataCloudVault). Both tiers are off but VBR leaves every copy/move flag True and
# ArchivePeriod at 90. OverrideSpaceThreshold throws when read (an unreadable source).
$vaultPerfRepo = New-MockRepository $ids.VaultPerfRepo 'Vault-Perf-01' 'VeeamVault'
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

$vaultCapRepo = New-MockRepository $ids.VaultCapExtent 'Vault-Cap-01' 'DataCloudVault'
$global:MockVbr.CapacityExtents[$ids.SobrVault] = @(New-MockObject ([ordered]@{ Id = [guid]$ids.VaultCapExtent; Repository = $vaultCapRepo; Status = 'Normal' }))

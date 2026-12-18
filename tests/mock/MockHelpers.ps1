# Builders for the mock VBR world, used by tests/mock/data/*.ps1 in the child process that
# runs the collector. Objects are [pscustomobject]s with the properties the collector reads,
# named as on a real server (docs/vbr-sdk-notes.md). Methods are ScriptMethods that look the
# answer up in $global:MockVbr when called, so data files can be loaded in any order.

# The store every stub and fake class reads. Lists are filled by the data files.
$global:MockVbr = @{
    Connected            = $false        # Get-VBRServerSession returns nothing until Connect-VBRServer
    Session              = $null
    ServerInfo           = $null
    Servers              = (New-Object System.Collections.Generic.List[object])
    Localhost            = $null
    ServersError         = $null         # message Get-VBRServer throws, for a list that can't be read
    Repositories         = (New-Object System.Collections.Generic.List[object])
    ScaleOut             = (New-Object System.Collections.Generic.List[object])
    CapacityExtents      = @{}           # SOBR Id -> capacity extents
    ArchiveExtents       = @{}           # SOBR Id -> archive extents
    EPPermissions        = @{}           # repository Id -> Get-VBREPPermission result ('throw' to throw)
    TypedJobs            = @{}           # cmdlet name -> jobs it returns
    TypedJobsError       = @{}           # cmdlet name -> message it throws, for a job list that can't be read
    LegacyCopySources    = @{}           # copy job Id -> source jobs
    Backups              = (New-Object System.Collections.Generic.List[object])   # what Get-VBRBackup lists
    AllBackups           = (New-Object System.Collections.Generic.List[object])   # listed and child backups
    RefusedBackups       = @{}           # backup Id -> message Get-VBRRestorePoint throws
    Points               = (New-Object System.Collections.Generic.List[object])
    ForeignPoints        = @{}           # backup Id -> other backups' points its Get-VBRRestorePoint also returns
    ReturnsAllPoints     = @{}           # backup Id -> $true: Get-VBRRestorePoint -Backup returns every point (empty backup, 13.1.2.57)
    SweepOmitsRefused    = $false        # Get-VBRRestorePoint (no -Backup) succeeds without refused backups' points (13.2.0.193)
    SweepError           = $null         # message Get-VBRRestorePoint (no -Backup) throws; it also throws while any backup is refused
    TapeBackups          = (New-Object System.Collections.Generic.List[object])   # what Get-VBRTapeBackup lists
    TapeBackupsThrow     = $false        # Get-VBRTapeBackup throws (scenario)
    Storages             = @{}           # storage Id -> storage
    StoragesByBackup     = @{}           # backup Id -> its storages, for GetAllStorages()
    ObjectStorageBackups = (New-Object System.Collections.Generic.List[object])
    ObjectStoragePoints  = (New-Object System.Collections.Generic.List[object])
    ObjectStoragePointBackup = @{}       # object storage point Id -> the Get-VBRSOBRObjectStorageBackup Id that -Backup returns it under
    ObjectStorageReturnsAll  = @{}       # object storage backup Id -> $true: -Backup returns every point (as Get-VBRRestorePoint does for an empty backup), or the point Ids it returns (scenario)
    ObjectStorageReadThrows  = @{}       # object storage backup Id -> $true: -Backup throws (scenario)
    UnstructuredBackups  = (New-Object System.Collections.Generic.List[object])
    UnstructuredPoints   = (New-Object System.Collections.Generic.List[object])   # what Get-VBRUnstructuredBackupRestorePoint lists
    RepositoriesThrow    = $null         # Get-VBRBackupRepository throws (scenario): 'Plain' without -ScaleOut, 'ScaleOut' with it
    EncryptedBackups     = (New-Object System.Collections.Generic.List[object])
    EncryptedBackupsThrow = $false       # Get-VBREncryptedBackup throws (scenario)
    ExternalRepositories = (New-Object System.Collections.Generic.List[object])   # what Get-VBRExternalRepository lists
    ExternalRepositoriesThrow = $false   # Get-VBRExternalRepository throws (scenario)
    Calls                = (New-Object System.Collections.Generic.List[string])
}
foreach ($c in 'Get-VBRJob', 'Get-VBRBackupCopyJob', 'Get-VBRComputerBackupJob', 'Get-VBRComputerBackupCopyJob',
    'Get-VBRUnstructuredBackupJob', 'Get-VBRNASBackupCopyJob', 'Get-VBRPluginJob', 'Get-VBRApplicationBackupJob', 'Get-VBRTapeJob') {
    $global:MockVbr.TypedJobs[$c] = (New-Object System.Collections.Generic.List[object])
}

# A mock object with a .NET base type, so a lone one still reads .Count = 1 on Windows
# PowerShell 5.1, as a real VBR object does. Use it for objects the collector unrolls from a
# one-item array and then counts (scale-out extents); [pscustomobject] reads $null there.
function New-MockObject {
    param([Parameter(Mandatory = $true)][System.Collections.IDictionary]$Property)
    $o = New-Object MockVbr.MockObject
    foreach ($k in $Property.Keys) { Add-Member -InputObject $o -MemberType NoteProperty -Name $k -Value $Property[$k] }
    $o
}

function Add-MockMethod {
    param($Object, [string]$Name, [scriptblock]$Script)
    $Object | Add-Member -MemberType ScriptMethod -Name $Name -Value $Script -Force
}

# A UTC DateTime from an ISO string ('2026-11-01T22:00:00Z').
function ConvertTo-MockUtc {
    param([string]$When)
    if (-not $When) { return $null }
    [datetime]::SpecifyKind([datetime]::Parse($When.TrimEnd('Z'), [System.Globalization.CultureInfo]::InvariantCulture), [System.DateTimeKind]::Utc)
}

function Get-MockBackupById {
    param([string]$Id)
    @($global:MockVbr.AllBackups | Where-Object { [string]$_.Id -eq $Id }) | Select-Object -First 1
}

# A CBackupJob, returned by [Veeam.Backup.Core.CBackupJob]::GetAll() unless -NotInGetAll
# (Get(Id) still finds it). -Typed adds it to a typed cmdlet's list as well.
function Add-MockJob {
    param([Parameter(Mandatory = $true)]$Job, [switch]$NotInGetAll, [string[]]$Typed)
    if (-not $NotInGetAll) { [void][MockVbr.Store]::Jobs.Add($Job) }
    [MockVbr.Store]::JobById[([string]$Job.Id).ToLowerInvariant()] = $Job
    foreach ($t in $Typed) { $global:MockVbr.TypedJobs[$t].Add($Job) }
    $Job
}

# A typed-cmdlet job object (VBRComputerBackupJob, VBRApplicationBackupJob, ...), returned
# only by that cmdlet.
function Add-MockTypedJob {
    param([Parameter(Mandatory = $true)][string]$Cmdlet, [Parameter(Mandatory = $true)]$Job)
    $global:MockVbr.TypedJobs[$Cmdlet].Add($Job)
    $Job
}

# A CExternalRepository, returned by [Veeam.Backup.ExternalRepository.CExternalRepository]::GetAll()
# unless -NotInGetAll (Get(Id) and Find(Id) still find it). Shape as on 13.1.2.57: Id, Name,
# Description, Type, Group ExternalRepository, Path/FriendlyPath, ObjectLockEnabled, IsReadOnly.
function Add-MockExternalRepository {
    param([Parameter(Mandatory = $true)][string]$Id, [Parameter(Mandatory = $true)][string]$Name,
        [string]$Type = 'VeeamVaultAzureExternal', [switch]$NotInGetAll, [switch]$NoObjectLock)
    $path = 'azureBlob://vault-mock/' + $Name.ToLowerInvariant()
    $props = [ordered]@{ Id = [guid]$Id; Name = $Name; Description = ''; Type = $Type; Group = 'ExternalRepository'
        Path = $path; FriendlyPath = $path; ObjectLockEnabled = $true; IsReadOnly = $true }
    if ($NoObjectLock) { $props.Remove('ObjectLockEnabled') }
    $repo = New-MockObject $props
    if (-not $NotInGetAll) { [void][MockVbr.Store]::ExternalRepos.Add($repo) }
    [MockVbr.Store]::ExternalRepoById[$Id.ToLowerInvariant()] = $repo
    $repo
}

# A CBackup. -Listed: Get-VBRBackup returns it (children usually aren't). Methods follow the
# SDK: GetParentOrThis, FindChildBackups, GetAllChildBackupsIncludingThis, GetAllStorages,
# GetAllChildrenStorages, GetJob (throws when the job doesn't exist), GetLastOibs, GetPerVmState,
# IsMixedSplitVmSingleStorageBackup.
function New-MockBackup {
    param(
        [Parameter(Mandatory = $true)][string]$Id,
        [Parameter(Mandatory = $true)][string]$Name,
        [Parameter(Mandatory = $true)][string]$JobType,
        [string]$JobId = [string][guid]::Empty,
        [string]$JobName,
        [string]$RepositoryId,
        [string]$ParentBackupId = [string][guid]::Empty,
        [string]$BackupPolicyTag = [string][guid]::Empty,
        [bool]$IsImported = $false,
        [bool]$IsTruePerVmContainer = $false,
        [bool]$IsTapeBackup = $false,
        [string]$TypeToString,
        # CBackup.BackupPlatform.IsVmbAPIPlatform: True on Proxmox, AHV and Morpheus backups, False
        # on Azure IaaS (13.1.2.57, 13.2.0.193). $null leaves BackupPlatform off the backup.
        $VmbApiPlatform = $null,
        [hashtable]$Extra,
        [switch]$Listed,
        [string]$RefuseMessage
    )
    $b = [pscustomobject][ordered]@{
        Id                   = [guid]$Id
        Name                 = $Name
        JobId                = [guid]$JobId
        JobName              = if ($JobName) { $JobName } else { $Name }
        JobType              = $JobType
        TypeToString         = if ($TypeToString) { $TypeToString } else { $JobType }
        RepositoryId         = if ($RepositoryId) { [guid]$RepositoryId } else { [guid]::Empty }
        ParentBackupId       = [guid]$ParentBackupId
        IsChildBackup        = ($ParentBackupId -ne [string][guid]::Empty)
        BackupPolicyTag      = [guid]$BackupPolicyTag
        IsImported           = $IsImported
        IsTruePerVmContainer = $IsTruePerVmContainer
        IsTapeBackup         = $IsTapeBackup
        EncryptionState      = 'Unencrypted'
        VmCount              = 0
    }
    if ($null -ne $VmbApiPlatform) {
        $b | Add-Member -NotePropertyName 'BackupPlatform' -NotePropertyValue ([pscustomobject][ordered]@{
            Platform = if ($VmbApiPlatform) { 'EVmb' } else { 'EAzure' }; PlatformId = [guid]::NewGuid(); IsVmbAPIPlatform = [bool]$VmbApiPlatform })
    }
    if ($Extra) { foreach ($k in $Extra.Keys) { $b | Add-Member -NotePropertyName $k -NotePropertyValue $Extra[$k] -Force } }
    Add-MockMethod $b 'GetParentOrThis' {
        if ($this.ParentBackupId -ne [guid]::Empty) { $p = Get-MockBackupById ([string]$this.ParentBackupId); if ($p) { return $p } }
        $this
    }
    Add-MockMethod $b 'FindChildBackups' { $id = [string]$this.Id; @($global:MockVbr.AllBackups | Where-Object { [string]$_.ParentBackupId -eq $id }) }
    Add-MockMethod $b 'GetAllChildBackupsIncludingThis' { @($this) + @($this.FindChildBackups()) }
    # Emit items one by one: returning @(<List[object]>) from a script method throws "Argument
    # types do not match", which Get-Safe would swallow.
    Add-MockMethod $b 'GetAllStorages' { $id = [string]$this.Id; if ($global:MockVbr.StoragesByBackup.ContainsKey($id)) { foreach ($s in $global:MockVbr.StoragesByBackup[$id]) { $s } } }
    Add-MockMethod $b 'GetAllChildrenStorages' { @($this.FindChildBackups() | ForEach-Object { $_.GetAllStorages() }) }
    Add-MockMethod $b 'GetJob' {
        $j = [Veeam.Backup.Core.CBackupJob]::Get($this.JobId)
        if ($null -eq $j) { throw 'Unable to get job for backup' }
        $j
    }
    Add-MockMethod $b 'GetLastOibs' { @() }
    # As read on 12.3.2.3617 and 13.x: TruePerVm carries no SplitState; Legacy always has one.
    Add-MockMethod $b 'GetPerVmState' {
        if ($this.IsTruePerVmContainer) { [pscustomobject]@{ PerVmState = 'TruePerVm (JobLvl backup and all child is TruePerVm)' } }
        else { [pscustomobject]@{ PerVmState = 'Legacy (JobLvl backup is not TruePerVm container)'; SplitState = 'SingleStorage (SplitState by actual backup)' } }
    }
    Add-MockMethod $b 'IsMixedSplitVmSingleStorageBackup' { $false }
    $global:MockVbr.AllBackups.Add($b)
    if ($Listed) { $global:MockVbr.Backups.Add($b) }
    if ($RefuseMessage) { $global:MockVbr.RefusedBackups[$Id] = $RefuseMessage }
    $b
}

# A CStorage (backup file). Tier flags as on a real server: IsContentInternal = performance,
# IsContentExternal = capacity, IsContentFrozen = archive. -ShadowOn adds a capacity-tier
# shadow copy on that capacity extent, found through CStorage.FindShadowStorageByOriginalStorageId.
function New-MockStorage {
    param(
        [Parameter(Mandatory = $true)][string]$Id,
        [Parameter(Mandatory = $true)][string]$BackupId,
        [Parameter(Mandatory = $true)][string]$CreationUtc,
        [string]$FilePath,
        [bool]$Internal = $true,
        [bool]$External = $false,
        [bool]$Frozen = $false,
        [string]$GfsPeriod = 'None',
        [int64]$BackupSize = 0,
        [int64]$DataSize = 0,
        [int]$DedupRatio = 0,
        [int]$CompressRatio = 0,
        [bool]$IsEncrypted = $false,
        [bool]$IsAvailable = $true,
        # CStorage.IsFull: True on .vbk files, False on .vib and plug-in .vab files (lab probes).
        $IsFull = $null,
        [string]$ShadowOn,
        [string]$ShadowId,
        # CStorage.ImmutableTillUtc (the file's lock date) and CStorage.ObjectId, all zeros on
        # plug-in .vab files (13.2.0.193 lab probe).
        [string]$ImmutableTillUtc,
        [string]$ObjectId = [string][guid]::Empty
    )
    $s = [pscustomobject][ordered]@{
        Id                = [guid]$Id
        BackupId          = [guid]$BackupId
        FilePath          = $FilePath
        CreationTime      = ConvertTo-MockUtc $CreationUtc
        IsContentInternal = $Internal
        IsContentExternal = $External
        IsContentFrozen   = $Frozen
        GfsPeriod         = $GfsPeriod
        GfsDates          = @()
        IsAvailable       = $IsAvailable
        IsFull            = if ($null -ne $IsFull) { [bool]$IsFull } else { [bool]($FilePath -like '*.vbk') }
        IsEncrypted       = $IsEncrypted
        IsImmutable       = $false
        ImmutableTillUtc  = ConvertTo-MockUtc $ImmutableTillUtc
        ObjectId          = [guid]$ObjectId
        Stats             = [pscustomobject]@{ BackupSize = $BackupSize; DataSize = $DataSize; DedupRatio = $DedupRatio; CompressRatio = $CompressRatio }
    }
    Add-MockMethod $s 'FindStorageGfsDates' { [pscustomobject]@{ IsEmpty = $true } }
    Add-MockMethod $s 'FindRetentionHold' { $null }
    $global:MockVbr.Storages[$Id] = $s
    if (-not $global:MockVbr.StoragesByBackup.ContainsKey($BackupId)) { $global:MockVbr.StoragesByBackup[$BackupId] = New-Object System.Collections.Generic.List[object] }
    $global:MockVbr.StoragesByBackup[$BackupId].Add($s)
    if ($ShadowOn) {
        $shadow = [pscustomobject][ordered]@{
            Id = [guid]$ShadowId; BackupId = [guid]$BackupId; CreationTime = $s.CreationTime
            IsContentInternal = $false; IsContentExternal = $true; IsContentFrozen = $false; IsEncrypted = $IsEncrypted
        }
        [MockVbr.Store]::ShadowStorages[[MockVbr.Store]::ShadowKey([guid]$Id, [guid]$ShadowOn)] = $shadow
    }
    $s
}

# A COib (restore point) whose file is the storage -StorageId. CreationTime (server local
# time) is CreationTimeUtc shifted by -LocalOffsetHours, with an Unspecified kind as VBR
# returns it.
function New-MockPoint {
    param(
        [Parameter(Mandatory = $true)][string]$Id,
        [Parameter(Mandatory = $true)][string]$BackupId,
        [Parameter(Mandatory = $true)][string]$StorageId,
        [Parameter(Mandatory = $true)][string]$Name,
        [Parameter(Mandatory = $true)][string]$ObjectId,
        [Parameter(Mandatory = $true)][string]$CreationUtc,
        [string]$Type = 'Increment',
        [string]$OriginalOibId,
        [int]$LocalOffsetHours = 10,
        [string]$ImmutableTillUtc,
        [int64]$ApproxSize = 0,
        [bool]$IsCorrupted = $false
    )
    $utc = ConvertTo-MockUtc $CreationUtc
    $p = [pscustomobject][ordered]@{
        Id                  = [guid]$Id
        BackupId            = [guid]$BackupId
        Name                = $Name
        ObjectId            = [guid]$ObjectId
        OriginalOibId       = if ($OriginalOibId) { [guid]$OriginalOibId } else { [guid]$Id }
        CreationTimeUtc     = $utc
        CreationTime        = [datetime]::SpecifyKind($utc.AddHours($LocalOffsetHours), [System.DateTimeKind]::Unspecified)
        Type                = $Type
        IsShadowArchiveTier = $false
        ImmutableTillUtc    = ConvertTo-MockUtc $ImmutableTillUtc
        IsCorrupted         = $IsCorrupted
        IsConsistent        = $true
        HealthStatus        = 'Ok'
        ApproxSize          = $ApproxSize
        StorageId           = [guid]$StorageId
    }
    Add-MockMethod $p 'GetStorage' { $global:MockVbr.Storages[[string]$this.StorageId] }
    Add-MockMethod $p 'GetBackup' { Get-MockBackupById ([string]$this.BackupId) }
    $global:MockVbr.Points.Add($p)
    $p
}

# A CPhysicalHost, as GetPhysicalHost() returns it: OsType (EHostOsType name) and
# UnixBasedOsInfo.{Type, DistribVersion}; OsWindowsVersion has no readable properties.
function New-MockPhysicalHost {
    param([string]$OsType, [string]$UnixType, [string]$DistribVersion)
    [pscustomobject][ordered]@{
        OsType           = $OsType
        OsPlatform       = 'X64'
        UnixBasedOsInfo  = [pscustomobject]@{ Type = $UnixType; DistribVersion = $DistribVersion }
        OsWindowsVersion = (New-Object psobject)
    }
}

# A host record as Get-VBRServer / Get-VBRLocalhost return it, with GetPhysicalHost().
# -PhysicalHostError makes GetPhysicalHost() throw that message.
function New-MockServerHost {
    param([string]$Id, [string]$Name, [string]$Type, $PhysicalHost, [string]$PhysicalHostError)
    $h = [pscustomobject][ordered]@{ Id = [guid]$Id; Name = $Name; Type = $Type; TypeDescription = 'Backup server' }
    if ($PhysicalHostError) {
        $msg = $PhysicalHostError
        Add-MockMethod $h 'GetPhysicalHost' { throw $msg }.GetNewClosure()
    } else {
        $ph = $PhysicalHost
        Add-MockMethod $h 'GetPhysicalHost' { $ph }.GetNewClosure()
    }
    $h
}

# Mock Veeam.Backup.PowerShell module for tests/Test-Collector.ps1. Every *-VBR* cmdlet the
# collector calls has a stub here (the test's surface check enforces it). Stubs return what
# the mock data put in $global:MockVbr (tests/mock/data) and record each call in
# $global:MockVbr.Calls. [CmdletBinding()] gives each stub -WarningAction like the real cmdlets.

function Add-MockCall {
    param([string]$Name)
    $global:MockVbr.Calls.Add($Name)
}

# Items of a list in the store, or nothing when the data never filled it.
function Get-MockList {
    param([string]$Key)
    if ($global:MockVbr.ContainsKey($Key) -and $null -ne $global:MockVbr[$Key]) { $global:MockVbr[$Key] }
}

#region Session
function Get-VBRServerSession {
    [CmdletBinding()] param()
    Add-MockCall 'Get-VBRServerSession'
    if ($global:MockVbr.Connected) { $global:MockVbr.Session }
}

function Connect-VBRServer {
    [CmdletBinding()] param([string]$Server, [System.Management.Automation.PSCredential]$Credential)
    Add-MockCall "Connect-VBRServer -Server $Server"
    $global:MockVbr.Connected = $true
}

function Get-VBRBackupServerInfo {
    [CmdletBinding()] param()
    Add-MockCall 'Get-VBRBackupServerInfo'
    $global:MockVbr.ServerInfo
}

function Get-VBRServer {
    [CmdletBinding()] param([string]$Type, [string]$Name)
    Add-MockCall 'Get-VBRServer'
    if ($global:MockVbr.ServersError) { throw $global:MockVbr.ServersError }
    Get-MockList 'Servers' | Where-Object { (-not $Type -or [string]$_.Type -eq $Type) -and (-not $Name -or $_.Name -like $Name) }
}

function Get-VBRLocalhost {
    [CmdletBinding()] param()
    Add-MockCall 'Get-VBRLocalhost'
    $global:MockVbr.Localhost
}
#endregion

#region Repositories
function Get-VBRBackupRepository {
    [CmdletBinding()] param([switch]$ScaleOut, [string[]]$Name)
    Add-MockCall 'Get-VBRBackupRepository'
    $form = if ($ScaleOut) { 'ScaleOut' } else { 'Plain' }
    if ($global:MockVbr.RepositoriesThrow -eq $form) { throw "Mock: repositories ($form) could not be listed." }
    if ($ScaleOut) { Get-MockList 'ScaleOut' } else { Get-MockList 'Repositories' }
}

function Get-VBRCapacityExtent {
    [CmdletBinding()] param($Repository)
    Add-MockCall 'Get-VBRCapacityExtent'
    $global:MockVbr.CapacityExtents[[string]$Repository.Id]
}

function Get-VBREPPermission {
    [CmdletBinding()] param($Repository)
    Add-MockCall 'Get-VBREPPermission'
    $p = $global:MockVbr.EPPermissions[[string]$Repository.Id]
    if ($p -is [string] -and $p -eq 'throw') { throw 'mock: access permissions unreadable' }
    $p
}

function Get-VBRArchiveExtent {
    [CmdletBinding()] param($Repository)
    Add-MockCall 'Get-VBRArchiveExtent'
    $global:MockVbr.ArchiveExtents[[string]$Repository.Id]
}
#endregion

#region Jobs (each typed cmdlet returns its own list from $global:MockVbr.TypedJobs)
function Get-MockTypedJobs {
    param([string]$Cmdlet)
    Add-MockCall $Cmdlet
    if ($global:MockVbr.TypedJobsError.ContainsKey($Cmdlet)) { throw $global:MockVbr.TypedJobsError[$Cmdlet] }
    $global:MockVbr.TypedJobs[$Cmdlet]
}
function Get-VBRJob                     { [CmdletBinding()] param([string[]]$Name) Get-MockTypedJobs 'Get-VBRJob' }
function Get-VBRBackupCopyJob           { [CmdletBinding()] param([string[]]$Name) Get-MockTypedJobs 'Get-VBRBackupCopyJob' }
function Get-VBRComputerBackupJob       { [CmdletBinding()] param([string[]]$Name) Get-MockTypedJobs 'Get-VBRComputerBackupJob' }
function Get-VBRComputerBackupCopyJob   { [CmdletBinding()] param([string[]]$Name) Get-MockTypedJobs 'Get-VBRComputerBackupCopyJob' }
function Get-VBRUnstructuredBackupJob   { [CmdletBinding()] param([string[]]$Name) Get-MockTypedJobs 'Get-VBRUnstructuredBackupJob' }
function Get-VBRNASBackupCopyJob        { [CmdletBinding()] param([string[]]$Name) Get-MockTypedJobs 'Get-VBRNASBackupCopyJob' }
function Get-VBRPluginJob               { [CmdletBinding()] param([string[]]$Name) Get-MockTypedJobs 'Get-VBRPluginJob' }
function Get-VBRApplicationBackupJob    { [CmdletBinding()] param([string[]]$Name) Get-MockTypedJobs 'Get-VBRApplicationBackupJob' }
function Get-VBRTapeJob                 { [CmdletBinding()] param([string[]]$Name) Get-MockTypedJobs 'Get-VBRTapeJob' }

function Get-VBRLegacyBackupCopySourceJob {
    [CmdletBinding()] param($Job)
    Add-MockCall 'Get-VBRLegacyBackupCopySourceJob'
    $global:MockVbr.LegacyCopySources[[string]$Job.Id]
}
#endregion

#region Backups and restore points
function Get-VBRBackup {
    [CmdletBinding()] param([string[]]$Name)
    Add-MockCall 'Get-VBRBackup'
    Get-MockList 'Backups'
}

# Points of the backup and of its children (a parent lists its children's points, as on a
# real server), plus any ForeignPoints listed for it. A backup in RefusedBackups throws, like a
# plug-in backup does; one in ReturnsAllPoints returns every point, as an empty backup does
# (13.1.2.57). With no -Backup, every point on the server; that call fails as a whole while any
# backup can't be read (any RefusedBackups entry) or SweepError is set.
function Get-VBRRestorePoint {
    [CmdletBinding()] param($Backup, [string[]]$Name)
    if (-not $PSBoundParameters.ContainsKey('Backup')) {
        Add-MockCall 'Get-VBRRestorePoint (all)'
        if ($global:MockVbr.SweepError) { throw $global:MockVbr.SweepError }
        # SweepOmitsRefused: as on 13.2.0.193, the call succeeds and just leaves out the points
        # of the backups -Backup refuses. Otherwise it throws while any backup is refused.
        if ($global:MockVbr.SweepOmitsRefused) {
            foreach ($p in $global:MockVbr.Points) { if (-not $global:MockVbr.RefusedBackups.ContainsKey([string]$p.BackupId)) { $p } }
            return
        }
        foreach ($k in $global:MockVbr.RefusedBackups.Keys) { throw ('Mock sweep failed: ' + $global:MockVbr.RefusedBackups[$k]) }
        foreach ($p in $global:MockVbr.Points) { $p }
        return
    }
    Add-MockCall 'Get-VBRRestorePoint'
    $bid = [string]$Backup.Id
    if ($global:MockVbr.RefusedBackups.ContainsKey($bid)) { throw $global:MockVbr.RefusedBackups[$bid] }
    if ($global:MockVbr.ReturnsAllPoints.ContainsKey($bid)) { foreach ($p in $global:MockVbr.Points) { $p }; return }
    $owners = @($bid) + @($global:MockVbr.AllBackups | Where-Object { [string]$_.ParentBackupId -eq $bid } | ForEach-Object { [string]$_.Id })
    $global:MockVbr.Points | Where-Object { $owners -contains [string]$_.BackupId }
    # Other backups' points, as Get-VBRRestorePoint -Backup can return on a real server.
    if ($global:MockVbr.ForeignPoints.ContainsKey($bid)) { foreach ($p in $global:MockVbr.ForeignPoints[$bid]) { $p } }
}

# Application Backup Repository (ABR): none in the default world.
function Get-VBRApplicationBackupRepository {
    [CmdletBinding()] param()
    Add-MockCall 'Get-VBRApplicationBackupRepository'
    Get-MockList 'AbrRepositories'
}
function Get-VBRApplicationBackupSnapshot {
    [CmdletBinding()] param()
    Add-MockCall 'Get-VBRApplicationBackupSnapshot'
    Get-MockList 'AbrSnapshots'
}

# Tape-held parent backups (obsolete on 13.1: it may disappear, so a scenario makes it throw).
function Get-VBRTapeBackup {
    [CmdletBinding()] param()
    Add-MockCall 'Get-VBRTapeBackup'
    if ($global:MockVbr.TapeBackupsThrow) { throw 'Mock: tape backups could not be listed.' }
    Get-MockList 'TapeBackups'
}

function Get-VBRSOBRObjectStorageBackup {
    [CmdletBinding()] param()
    Add-MockCall 'Get-VBRSOBRObjectStorageBackup'
    Get-MockList 'ObjectStorageBackups'
}

function Get-VBRSOBRObjectStorageRestorePoint {
    # The documented parameter sets: Name (the tier switches) and Backup. A point's own BackupId
    # is not the Id of the backup -Backup returns it under (13.1.2.57, 13.2.0.193), so the mock
    # keeps that link apart, in ObjectStoragePointBackup.
    [CmdletBinding(DefaultParameterSetName = 'Name')]
    param([Parameter(ParameterSetName = 'Name')][switch]$CapacityTier, [Parameter(ParameterSetName = 'Name')][switch]$ArchiveTier,
        [Parameter(ParameterSetName = 'Backup', Mandatory = $true)]$Backup)
    Add-MockCall 'Get-VBRSOBRObjectStorageRestorePoint'
    if ($PSCmdlet.ParameterSetName -eq 'Backup') {
        $bid = [string]$Backup.Id
        if ($global:MockVbr.ObjectStorageReadThrows.ContainsKey($bid)) { throw 'Mock: object storage backup could not be read.' }
        if ($global:MockVbr.ObjectStorageReturnsAll.ContainsKey($bid)) {
            $only = $global:MockVbr.ObjectStorageReturnsAll[$bid]
            return Get-MockList 'ObjectStoragePoints' | Where-Object { $only -eq $true -or [string]$_.Id -in @($only) }
        }
        return Get-MockList 'ObjectStoragePoints' | Where-Object { $global:MockVbr.ObjectStoragePointBackup[[string]$_.Id] -eq $bid }
    }
    Get-MockList 'ObjectStoragePoints' | Where-Object { (-not $CapacityTier -or $_.IsCapacity) -and (-not $ArchiveTier -or $_.IsArchive) }
}

function Get-VBRUnstructuredBackup {
    [CmdletBinding()] param()
    Add-MockCall 'Get-VBRUnstructuredBackup'
    Get-MockList 'UnstructuredBackups'
}

# NAS restore points (#46), shaped as on 13.1.2.57 and 13.2.0.193 (docs/vbr-sdk-notes.md, NAS
# Backups); the data is synthetic. -Backup returns the points whose mock-only BackupId is that
# backup's Id; with no parameter, every point.
function Get-VBRUnstructuredBackupRestorePoint {
    [CmdletBinding(DefaultParameterSetName = 'All')]
    param(
        [Parameter(ParameterSetName = 'Id', Mandatory = $true)][guid[]]$Id,
        [Parameter(ParameterSetName = 'NasBackup', Mandatory = $true)][object[]]$Backup,
        [Parameter(ParameterSetName = 'NasBackup')][object[]]$Server
    )
    Add-MockCall 'Get-VBRUnstructuredBackupRestorePoint'
    $all = @(Get-MockList 'UnstructuredPoints')
    if ($PSCmdlet.ParameterSetName -eq 'Id') { return $all | Where-Object { $Id -contains $_.Id } }
    if ($PSCmdlet.ParameterSetName -eq 'NasBackup') {
        $bids = @($Backup | ForEach-Object { [string]$_.Id })
        return $all | Where-Object { $bids -contains [string]$_.BackupId }
    }
    # The unscoped call can be made to throw (#53, scenario NasBackups-PointsUnreadable).
    if ($global:MockVbr.UnstructuredPointsThrow) { throw 'Mock: NAS restore points could not be listed.' }
    $all
}

function Get-VBREncryptedBackup {
    [CmdletBinding()] param()
    Add-MockCall 'Get-VBREncryptedBackup'
    if ($global:MockVbr.EncryptedBackupsThrow) { throw 'Mock: encrypted backups could not be listed.' }
    Get-MockList 'EncryptedBackups'
}

# External repositories (Azure, AWS, Google). Never run in a lab: the object shape is synthetic.
function Get-VBRExternalRepository {
    [CmdletBinding()] param()
    Add-MockCall 'Get-VBRExternalRepository'
    if ($global:MockVbr.ExternalRepositoriesThrow) { throw 'Mock: external repositories could not be listed.' }
    Get-MockList 'ExternalRepositories'
}
#endregion

Export-ModuleMember -Function '*-VBR*'

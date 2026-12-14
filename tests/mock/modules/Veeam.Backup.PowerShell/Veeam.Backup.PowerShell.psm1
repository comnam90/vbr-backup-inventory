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
# real server), plus any ForeignPoints listed for it. A backup in RefusedBackups throws, like a plug-in backup does.
function Get-VBRRestorePoint {
    [CmdletBinding()] param($Backup, [string[]]$Name)
    Add-MockCall 'Get-VBRRestorePoint'
    $bid = [string]$Backup.Id
    if ($global:MockVbr.RefusedBackups.ContainsKey($bid)) { throw $global:MockVbr.RefusedBackups[$bid] }
    $owners = @($bid) + @($global:MockVbr.AllBackups | Where-Object { [string]$_.ParentBackupId -eq $bid } | ForEach-Object { [string]$_.Id })
    $global:MockVbr.Points | Where-Object { $owners -contains [string]$_.BackupId }
    # Other backups' points, as Get-VBRRestorePoint -Backup can return on a real server.
    if ($global:MockVbr.ForeignPoints.ContainsKey($bid)) { foreach ($p in $global:MockVbr.ForeignPoints[$bid]) { $p } }
}

function Get-VBRSOBRObjectStorageBackup {
    [CmdletBinding()] param()
    Add-MockCall 'Get-VBRSOBRObjectStorageBackup'
    Get-MockList 'ObjectStorageBackups'
}

function Get-VBRSOBRObjectStorageRestorePoint {
    [CmdletBinding()] param([switch]$CapacityTier, [switch]$ArchiveTier)
    Add-MockCall 'Get-VBRSOBRObjectStorageRestorePoint'
    Get-MockList 'ObjectStoragePoints' | Where-Object { (-not $CapacityTier -or $_.IsCapacity) -and (-not $ArchiveTier -or $_.IsArchive) }
}

function Get-VBRUnstructuredBackup {
    [CmdletBinding()] param()
    Add-MockCall 'Get-VBRUnstructuredBackup'
    Get-MockList 'UnstructuredBackups'
}

function Get-VBREncryptedBackup {
    [CmdletBinding()] param()
    Add-MockCall 'Get-VBREncryptedBackup'
    if ($global:MockVbr.EncryptedBackupsThrow) { throw 'Mock: encrypted backups could not be listed.' }
    Get-MockList 'EncryptedBackups'
}
#endregion

Export-ModuleMember -Function '*-VBR*'

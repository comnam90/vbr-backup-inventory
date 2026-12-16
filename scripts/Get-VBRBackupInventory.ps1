#Requires -Version 5.1
<#
.SYNOPSIS
    Exports every restore point on a VBR server, with tier placement, sizes and
    job/repository context, for SOBR-to-SOBR comparison and Vault migration sizing.

.DESCRIPTION
    Read-only. Runs in any PowerShell session that can reach the VBR server to inventory:
    the VBR server itself, or any Windows machine with the VBR console installed. For the
    Veeam Software Appliance it must run remotely, from a machine with the console.
    Easiest: open PowerShell from the VBR console (main menu > Console > PowerShell). That
    session is already connected and signed in, and the script reuses it. From a plain
    PowerShell window, pass -Server (and -Credential if needed). Writes:

      <OutputFolder>\RestorePoints_<server>_<timestamp>.csv   one row per restore point
      <OutputFolder>\Repositories_<server>_<timestamp>.csv    SOBRs/extents/repositories, SOBR tier policy, immutability, IsVault
      <OutputFolder>\Jobs_<server>_<timestamp>.csv            jobs: enabled state, retention,
                                                              settings that block a Move
                                                              (encryption, backup method,
                                                              synthetic/compact full), copy
                                                              settings (mode, source jobs and
                                                              repositories), target repository
                                                              and agent job mode
      <OutputFolder>\BackupServer_<server>_<timestamp>.csv    build and platform of the server
      <OutputFolder>\Backups_<server>_<timestamp>.csv         one row per backup object,
                                                              parents and children
      <OutputFolder>\StorageFiles_<server>_<timestamp>.csv    one row per storage file of
                                                              backups whose restore points
                                                              weren't read (plug-in backups)
      <OutputFolder>\NasStorage_<server>_<timestamp>.csv      one row per NAS share and
                                                              repository it uses, with its
                                                              bytes there (header only when
                                                              there are no NAS backups)
      <OutputFolder>\ObjectStorageRestorePoints_<server>_<timestamp>.csv
                                                              capacity/archive tier points
      <OutputFolder>\Probe_<server>_<timestamp>.txt           raw object dumps of a few
                                                              sample points and of candidate
                                                              retention, encryption, chain
                                                              format, tier, copy job and
                                                              plug-in properties (for review)
      <OutputFolder>\Log_<server>_<timestamp>.txt             warnings and progress

    Hypervisor plug-in backups (AHV, Proxmox, HPE Morpheus VME), which VBR refuses to list
    points for directly, are read through their per-VM child backups: BackupId names the
    parent, PointBackupId the child. Application plug-in backups (SQL, SAP HANA, Oracle RMAN)
    and plug-in backup copies have no readable points: they are logged, read PointsRead =
    RefusedPlugin in Backups, and their files are listed in StorageFiles. Imported encrypted
    backups still locked without their password (Get-VBREncryptedBackup) get a Backups row
    with PointsRead = Locked, their Id and name, and little else. NAS (file share and object
    storage) backups get a Backups row each and one per share or bucket, sized on the backup's
    repository, and a RestorePoints row per point, with no file or size of its own. NasStorage holds each share's bytes on
    every repository it uses: its target, the job's long-term repository, the metadata cache.

    Restore points are read with one Get-VBRRestorePoint call when VBR allows it, else backup
    by backup; each point is labelled from its own backup. Backups held on tape (including
    the '<job> on Tape' backups VBR doesn't flag as tape) are left out of every file.

    Tier columns are not exclusive: with capacity-tier copy mode a point is on both
    the performance and the capacity tier, so each tier has its own True/False column.

    Nothing is changed on the server. No credentials are written to any output.

.PARAMETER Server
    VBR server to connect to when the session is not already connected. Ignored when it
    is (for example a PowerShell session opened from the VBR console). Defaults to
    localhost, which only works on a Windows-based VBR server.

.PARAMETER Credential
    Optional credential for -Server. Without it, the current Windows account is used.

.PARAMETER OutputFolder
    Where to write the output files. Defaults to C:\temp\VbrBackupInventory.

.PARAMETER BackupName
    Optional: limit collection to backups whose name matches (wildcards allowed). The child
    backups of a matching backup are included too, whatever their own names, and so is every
    backup a collected restore point belongs to (Get-VBRRestorePoint can return other backups'
    points), so each RestorePoints row joins to a Backups row. A restore point is kept only
    when its own backup's or its top-level backup's name matches. Locked backups from
    Get-VBREncryptedBackup and NAS backups from Get-VBRUnstructuredBackup are filtered on their
    name like listed backups; a NAS backup's share rows and restore points follow it.

.EXAMPLE
    .\Get-VBRBackupInventory.ps1

.EXAMPLE
    .\Get-VBRBackupInventory.ps1 -BackupName "SQL*","File*" -OutputFolder D:\export

.EXAMPLE
    # From a plain PowerShell window on a machine with the VBR console, for example to
    # inventory a Veeam Software Appliance:
    .\Get-VBRBackupInventory.ps1 -Server vbr01.example.local -Credential (Get-Credential)
#>
[CmdletBinding()]
param(
    [string]$Server = 'localhost',
    [System.Management.Automation.PSCredential]$Credential,
    [string]$OutputFolder = 'C:\temp\VbrBackupInventory',
    [string[]]$BackupName
)

$ErrorActionPreference = 'Stop'
$stamp = Get-Date -Format 'yyyyMMdd_HHmmss'

if (-not (Test-Path $OutputFolder)) { New-Item -ItemType Directory -Path $OutputFolder -Force | Out-Null }

# Output files are named after the backup server, which is only known once connected
# (-Server defaults to localhost). Log lines written before that are held and flushed
# when the names are set. The paths live in one hashtable that the helpers change in
# place, so this works whether the file runs as a script or is pasted in as a function
# ($script: scope only exists in the first case).
$outFiles = @{ Log = $null; Pending = [System.Collections.Generic.List[string]]::new() }
function Set-OutputNames {
    param([string]$Name)
    $safe = ($Name -replace '[^A-Za-z0-9._-]', '_')
    $outFiles.Safe  = $safe
    $outFiles.Rp    = Join-Path $OutputFolder "RestorePoints_${safe}_$stamp.csv"
    $outFiles.Repo  = Join-Path $OutputFolder "Repositories_${safe}_$stamp.csv"
    $outFiles.Backups = Join-Path $OutputFolder "Backups_${safe}_$stamp.csv"
    $outFiles.StorageFiles = Join-Path $OutputFolder "StorageFiles_${safe}_$stamp.csv"
    $outFiles.NasStorage = Join-Path $OutputFolder "NasStorage_${safe}_$stamp.csv"
    $outFiles.BackupServer = Join-Path $OutputFolder "BackupServer_${safe}_$stamp.csv"
    $outFiles.Probe = Join-Path $OutputFolder "Probe_${safe}_$stamp.txt"
    $outFiles.Log   = Join-Path $OutputFolder "Log_${safe}_$stamp.txt"
    if ($outFiles.Pending.Count -gt 0) {
        try { Add-Content -Path $outFiles.Log -Value $outFiles.Pending.ToArray() } catch {}
        $outFiles.Pending.Clear()
    }
}

function Write-Log {
    param([string]$Message, [ValidateSet('INFO', 'WARNING', 'ERROR')][string]$Level = 'INFO')
    $line = '{0} [{1}] {2}' -f (Get-Date -Format 's'), $Level, $Message
    if ($outFiles.Log) { try { Add-Content -Path $outFiles.Log -Value $line } catch {} }
    else { $outFiles.Pending.Add($line) }
    switch ($Level) {
        'WARNING' { Write-Warning $Message }
        'ERROR'   { Write-Host $line -ForegroundColor Red }
        default   { Write-Host $line }
    }
}

# Converts a DateTime to UTC exactly once (Local is converted, Utc kept, Unspecified assumed local).
function ConvertTo-UtcString {
    param($When)
    if ($null -eq $When) { return $null }
    try {
        $dt = [datetime]$When
        if ($dt.Kind -ne [System.DateTimeKind]::Utc) { $dt = $dt.ToUniversalTime() }
        return $dt.ToString('yyyy-MM-ddTHH:mm:ssZ')
    } catch { return $null }
}

# A DateTime the SDK names as UTC (a ...Utc field) as a UTC DateTime: an Unspecified Kind is taken
# as UTC as it stands, never converted through the clock of the machine the collector runs on,
# which isn't the VBR server's when it is remote. $null when empty or unreadable.
function ConvertFrom-UtcField {
    param($When)
    if ($null -eq $When) { return $null }
    try {
        $dt = [datetime]$When
        if ($dt.Kind -eq [System.DateTimeKind]::Unspecified) { return [datetime]::SpecifyKind($dt, [System.DateTimeKind]::Utc) }
        return $dt.ToUniversalTime()
    } catch { return $null }
}

# Export-Csv writes no file at all for zero rows, so an empty result would look like a
# missing file. Write the header (or an empty file) instead.
function Export-InventoryCsv {
    param($Rows, [string]$Path, [string[]]$Header)
    $list = @($Rows | Where-Object { $null -ne $_ })
    if ($list.Count -gt 0) { $list | Export-Csv -Path $Path -NoTypeInformation -Encoding UTF8; return }
    $line = if ($Header) { ($Header | ForEach-Object { '"{0}"' -f $_ }) -join ',' } else { '' }
    Set-Content -Path $Path -Value $line -Encoding UTF8
}

# Reads a property/method result without letting one bad member abort the row.
function Get-Safe {
    param([scriptblock]$Script)
    try { & $Script } catch { $null }
}

# Lists every property of the piped objects for the probe file, minus properties that can
# hold credentials or key material (a CNasBackup's Salt, 13.2.0.193), hardware or network
# identifiers, or hypervisor detail (AuxData), so a probe file can be shared without them. Every probe dump goes through here; the rules check
# rejects Format-List anywhere else in the collector.
function Format-ProbeDump {
    param([Parameter(ValueFromPipeline = $true)]$InputObject)
    begin { $items = New-Object System.Collections.Generic.List[object] }
    process { if ($null -ne $InputObject) { $items.Add($InputObject) } }
    end {
        $exclude = @('AuxData*', 'BiosUuid', 'Users', '*Password*', '*Cred*', '*Secret*', '*PrivateKey*',
            '*Thumbprint*', '*Fingerprint*', '*Certificate*', '*SshKey*', '*MacAddress*', '*Sensitive*', '*Salt*')
        $items | Select-Object -Property * -ExcludeProperty $exclude -ErrorAction SilentlyContinue |
            Format-List | Out-String -Width 250
    }
}

# Runs one probe-dump section. A section that throws is noted in the probe file and the
# log, and the rest of the probe (and the CSVs, already written) are unaffected.
function Invoke-ProbeSection {
    param([string]$Name, [scriptblock]$Script)
    $started = Get-Date
    try { & $Script } catch {
        [void]$probe.AppendLine("==== Probe section '$Name' failed: $($_.Exception.Message)")
        Write-Log "Probe section '$Name' failed: $($_.Exception.Message)" 'WARNING'
    }
    # Each section's time goes to the log, so a slow one can be found from a run's zip.
    Write-Log ("Probe section '{0}' took {1:N1}s." -f $Name, ((Get-Date) - $started).TotalSeconds)
}

# A count with its noun, plural unless the count is 1: '1 hidden job', '2 hidden jobs'.
function Format-Count {
    param([int]$Count, [string]$Noun)
    if ($Count -eq 1) { "$Count $Noun" } else { "$Count ${Noun}s" }
}

# Reads one SDK value for the probe file and writes it under its own '-- <path>' heading: the
# value dumped, '<path>: none', or '<path> threw: <message>', so a read that fails or finds
# nothing is named rather than left out. -FirstOfList dumps the first item of a list read, under
# '<path>[0]  (of N)'. Returns the value dumped, for the dumps nested under it, or $null.
# The parameter and variable names are unusual so they don't hide the caller's variables from
# the script block.
function Write-ProbeRead {
    param([string]$ReadPath, [scriptblock]$ReadScript, [switch]$FirstOfList)
    $readValue = $null
    try { $readValue = & $ReadScript } catch {
        [void]$probe.AppendLine("-- $ReadPath threw: $($_.Exception.Message)")
        return
    }
    $readHeading = "-- $ReadPath"
    if ($FirstOfList) {
        $readItems = @($readValue | Where-Object { $null -ne $_ })
        $readValue = $null
        if ($readItems.Count -gt 0) { $readValue = $readItems[0] }
        $readHeading = "-- $ReadPath[0]  (of $($readItems.Count))"
    }
    if ($null -eq $readValue) { [void]$probe.AppendLine("-- ${ReadPath}: none"); return }
    [void]$probe.AppendLine($readHeading)
    [void]$probe.AppendLine((Get-Safe { $readValue | Format-ProbeDump }))
    return , $readValue
}

#region Connect
# The collector's fingerprint (#53): the first 12 hex digits of the SHA-256 of its own text, line
# endings as LF and outer whitespace trimmed, so tools/Read-ProbeRun.ps1 can tell which version
# wrote a run. Run as a file, the text is the file's; pasted in as a function, the function's
# body, which equals the file once trimmed.
$collectorCommand = $MyInvocation.MyCommand
$collectorText = Get-Safe { if ($collectorCommand.ScriptContents) { [string]$collectorCommand.ScriptContents } else { [string]$collectorCommand.Definition } }
$collectorHash = Get-Safe {
    $bytes = [System.Text.Encoding]::UTF8.GetBytes((($collectorText -replace "`r`n", "`n").Trim()))
    (Get-FileHash -InputStream (New-Object System.IO.MemoryStream (, $bytes)) -Algorithm SHA256).Hash.Substring(0, 12).ToLowerInvariant()
}
Write-Log "Starting backup inventory against '$Server'. Output: $OutputFolder"
Write-Log "Collector fingerprint: $(if ($collectorHash) { $collectorHash } else { 'unreadable' }) ($(if ($collectorCommand.ScriptContents) { 'script file' } else { 'pasted as a function' }))"
try {
    if (-not (Get-Module -Name Veeam.Backup.PowerShell)) {
        Import-Module Veeam.Backup.PowerShell -DisableNameChecking -WarningAction SilentlyContinue
    }
} catch {
    Write-Log "Could not load the Veeam.Backup.PowerShell module: $($_.Exception.Message)" 'ERROR'
    Set-OutputNames $Server
    throw
}

$session = Get-Safe { Get-VBRServerSession }
if (-not $session) {
    $connectArgs = @{ Server = $Server }
    if ($Credential) { $connectArgs.Credential = $Credential }
    try {
        Connect-VBRServer @connectArgs
        $session = Get-VBRServerSession
    } catch {
        Write-Log "Could not connect to '$Server': $($_.Exception.Message)" 'ERROR'
        Set-OutputNames $Server
        throw
    }
}
$serverInfo = Get-Safe { Get-VBRBackupServerInfo }
$vbrVersion = Get-Safe { $serverInfo.Build.ToString() }
# Backup server name as VBR reports it; falls back to the session, then to -Server.
$serverName = Get-Safe { [string]$serverInfo.Name }
if (-not $serverName) { $serverName = Get-Safe { [string]$session.Server } }
if (-not $serverName -or $serverName -eq 'localhost') { $serverName = $env:COMPUTERNAME }
if (-not $serverName) { $serverName = $Server }
Set-OutputNames $serverName
$safeServer = $outFiles.Safe
$rpCsv      = $outFiles.Rp
$repoCsv    = $outFiles.Repo
$probeTxt   = $outFiles.Probe
Write-Log "Connected to $($session.Server) (files named '$safeServer'). VBR build: $vbrVersion"
#endregion

#region Backup server
# BackupServer_*.csv: one row describing the VBR server itself (build and platform), read from
# the session, never from the machine the collector runs on. Verified on 13.2.0.193 (Windows
# and appliance, run on the box) and 12.3.2.3617 (#26, docs/vbr-sdk-notes.md "Backup Server").
#   VbrServer      the server name, as in the file names
#   Build          Get-VBRBackupServerInfo.Build
#   PatchLevel     Get-VBRBackupServerInfo.PatchLevel; empty when unpatched (13.2.0.193)
#   Platform       Windows / Appliance, from the host record's GetPhysicalHost(); empty when unknown
#   OsName         Windows: the OsType name (WinServer2025_24H2). Appliance: UnixBasedOsInfo.Type (Rocky)
#   OsVersion      Appliance: UnixBasedOsInfo.DistribVersion (9.6.0.0). Empty on Windows, where
#                  OsWindowsVersion has no readable properties
#   PlatformSource HostRecord (read from the host) / BuildFallback (build 12 or lower: the
#                  appliance exists only from v13) / empty when unknown. Diagnostic column.
# The host record: the fixed backup server host Id, then Get-VBRLocalhost, then a case-insensitive
# name match on Get-VBRBackupServerInfo.Name (skipped when that is 'localhost', as it is when
# the session connects to localhost on the box). Never by host Type: Local on 12.3, Windows or
# Linux on 13.2. The order is provisional until a remote-console run confirms it (#22).
$bsHostId  = '6745a759-2205-4cd2-b172-8ec8f7e60ef8'
$bsInfoName = Get-Safe { [string]$serverInfo.Name }
$bsHosts   = @(Get-Safe { Get-VBRServer -WarningAction SilentlyContinue } | Where-Object { $null -ne $_ })
# $bsHostSource is the SDK path the host record was read from, for the probe's backup server sample.
$bsHost    = @($bsHosts | Where-Object { (Get-Safe { [string]$_.Id }) -ieq $bsHostId }) | Select-Object -First 1
$bsHostSource = "Get-VBRServer[Id = $bsHostId]"
if ($null -eq $bsHost) {
    $bsHost = @(Get-Safe { Get-VBRLocalhost -WarningAction SilentlyContinue } | Where-Object { $null -ne $_ }) | Select-Object -First 1
    $bsHostSource = 'Get-VBRLocalhost'
}
if ($null -eq $bsHost -and $bsInfoName -and $bsInfoName -ine 'localhost') {
    $bsHost = @($bsHosts | Where-Object { (Get-Safe { [string]$_.Name }) -ieq $bsInfoName }) | Select-Object -First 1
    $bsHostSource = 'Get-VBRServer[Name = Get-VBRBackupServerInfo.Name]'
}
$bsPlatform = $null; $bsOsName = $null; $bsOsVersion = $null; $bsSource = $null
if ($null -ne $bsHost) {
    $bsPhys     = Get-Safe { @($bsHost.GetPhysicalHost())[0] }
    $bsOsType   = Get-Safe { [string]$bsPhys.OsType }
    $bsUnixType = Get-Safe { [string]$bsPhys.UnixBasedOsInfo.Type }
    if ($bsUnixType -eq 'Unknown') { $bsUnixType = $null }
    if ($bsOsType -eq 'Linux' -or $bsUnixType) {
        $bsPlatform  = 'Appliance'
        $bsOsName    = $bsUnixType
        $bsOsVersion = if ($bsUnixType) { Get-Safe { [string]$bsPhys.UnixBasedOsInfo.DistribVersion } } else { $null }
    } elseif ($bsOsType -like 'Win*') {
        $bsPlatform = 'Windows'
        $bsOsName   = $bsOsType
    }
    if ($bsPlatform) { $bsSource = 'HostRecord' }
}
if (-not $bsPlatform) {
    $bsMajor = Get-Safe { ([version][string]$serverInfo.Build).Major }
    if ($null -ne $bsMajor -and $bsMajor -le 12) { $bsPlatform = 'Windows'; $bsSource = 'BuildFallback' }
}
$bsRow = [pscustomobject][ordered]@{
    VbrServer      = $serverName
    Build          = $vbrVersion
    PatchLevel     = Get-Safe { [string]$serverInfo.PatchLevel }
    Platform       = $bsPlatform
    OsName         = $bsOsName
    OsVersion      = $bsOsVersion
    PlatformSource = $bsSource
}
Export-InventoryCsv @($bsRow) $outFiles.BackupServer @('VbrServer', 'Build', 'PatchLevel', 'Platform', 'OsName', 'OsVersion', 'PlatformSource')
Write-Log ("Backup server platform: {0} ({1})" -f $(if ($bsPlatform) { $bsPlatform } else { 'unknown' }), $(if ($bsSource) { $bsSource } else { 'no host record' }))
#endregion

#region Repository map
# RepositoryId -> repository details; SOBR extents point back at their SOBR.
$repoById = @{}
$repoRows = [System.Collections.Generic.List[object]]::new()
$capacityExtentsBySobr = @{}
$archiveExtentsBySobr  = @{}

# Every row carries every column, in this order: Export-Csv takes its columns from the first
# row, so a column missing there would be dropped from the whole file. Columns after Sobr:
# - The SOBR tier policy columns are filled on SOBR rows only (empty elsewhere). They read the
#   undocumented VBRScaleOutBackupRepository properties in docs/vbr-sdk-notes.md ("Scale-Out
#   Tiers", verified on 12.3.2.3617, 13.1.2.57, 13.2.0.193; #16, #22).
# - ImmutabilityEnabled/Days/Mode are on Repository and extent rows (see Get-ImmutabilityColumns).
# - ExtentStatus is on extent rows: the extent's Status as VBR reports it (Normal, Maintenance;
#   Sealed is provisional, #22). Seen on 12.3.2.3617 and 13.x probe dumps.
# - SizeLimitGB is on capacity extent rows: the object repository's SizeLimit when
#   SizeLimitEnabled is True, unconverted (GiB, #22); empty when there's no limit. SizeLimit and
#   SizeLimitEnabled sit on the capacity extent's Repository (12.3.2.3617, 13.1.2.57, 13.2.0.193).
# - IsVault is on every row: True when Type is VeeamVault (a Vault as a repository or
#   performance extent), DataCloudVault (the same Vault as a capacity extent),
#   VeeamVaultAzureArchive (a Vault Archive repository, 13.2.0.193), VeeamVaultAws (a Vault on
#   AWS, 13.1.2.57) or VeeamVaultAzureExternal (a Vault on Azure as an external repository, where
#   Azure IaaS backups live, 13.1.2.57). Same notes.
# - StandaloneEncryptionEnabled is on Repository and SOBR rows: "Encrypt standalone application
#   backups stored in this repository" from Get-VBREPPermission's IsEncryptionEnabled. On a SOBR
#   the cmdlet returns it without error (False, 13.1.2.57 and 13.2.0.193); a True value is not yet
#   seen in a lab (provisional, #22). Extent rows stay empty. Its users, permission type and key
#   are never collected.
# - CapacityBytes and FreeBytes are the repository's capacity and free space in bytes, from
#   GetContainer().CachedTotalSpace and CachedFreeSpace (the figures VBR last cached; vHC reads the
#   same). On Repository, ArchiveRepository and extent rows; empty on SOBR rows, when the container
#   can't be read, and on an object repository with SizeLimitEnabled False, where the console shows
#   N/A, or where VBR caches -1 (an unlimited Vault, Vault Archive or ABR, 13.1.2.57 and
#   13.2.0.193). Capacity minus free is the space used on disk, other data on a shared device
#   included. Sizes read InBytes (verified 13.1.2.57, 13.2.0.193).
# - UsedBytes is the console's Used Space in bytes: the size of the backups on the repository, from
#   the static CBackupRepository.GetRepositoryBackupsSize(<repository Id>). It matched the console for
#   a Data Domain and an HPE StoreOnce (13.2.0.193), where it is several times capacity minus free.
#   Read for the repository's own Id (an extent's repository), even with no size limit. Empty on SOBR
#   rows and when it can't be read.
$repoColumns = @('Kind', 'Name', 'Id', 'Type', 'Sobr',
    'CapacityTierEnabled', 'CapacityTierCopy', 'CapacityTierMove', 'OperationalRestoreDays',
    'CapacityOverrideEnabled', 'CapacityOverrideThresholdPct', 'ArchiveTierEnabled', 'ArchiveTierCopy',
    'ArchiveTierMove', 'ArchiveOlderThanDays', 'CostOptimizedArchive', 'ArchiveFullBackupMode',
    'CapacityTierEncryptionEnabled', 'ArchiveTierEncryptionEnabled',
    'ImmutabilityEnabled', 'ImmutabilityDays', 'ImmutabilityMode', 'ExtentStatus', 'SizeLimitGB',
    'IsVault', 'StandaloneEncryptionEnabled', 'CapacityBytes', 'FreeBytes', 'UsedBytes')

function New-RepoRow {
    param([hashtable]$Values)
    $row = [ordered]@{}
    foreach ($c in $repoColumns) { $row[$c] = $Values[$c] }
    # Empty when the type couldn't be read.
    $row.IsVault = if ([string]$row.Type) { @('VeeamVault', 'VeeamVaultAws', 'DataCloudVault', 'VeeamVaultAzureArchive', 'VeeamVaultAzureExternal', 'VeeamVaultAwsExternal') -contains [string]$row.Type } else { $null }
    [pscustomobject]$row
}

# Nullable casts: $null (unreadable) stays $null, never False or 0.
# A boolean: a string reads True only when it is 'True'; an empty string is $null.
function ConvertTo-NullableBool {
    param($Value)
    if ($null -eq $Value -or [string]$Value -eq '') { return $null }
    if ($Value -is [string]) { return $Value -eq 'True' }
    return [bool]$Value
}
function ConvertTo-NullableInt {
    param($Value)
    if ($null -eq $Value) { return $null }
    return [int]$Value
}
function ConvertTo-NullableInt64 {
    param($Value)
    if ($null -eq $Value) { return $null }
    return [int64]$Value
}

# A True/False property as a bool; empty when it can't be read.
function Get-SafeBool {
    param($Object, [string]$Name)
    Get-Safe { ConvertTo-NullableBool $Object.$Name }
}

# A tier's copy or move flag as it takes effect: False whenever the tier is off, because VBR
# leaves the flags True on a disabled tier. Empty when the property doesn't exist (archive
# copy/move on VBR 12) or either value can't be read.
function Get-EffectiveTierFlag {
    param($Object, $TierEnabled, [string]$Name)
    if (-not (Get-Safe { $Object.PSObject.Properties[$Name] })) { return $null }
    if ($TierEnabled -eq $false) { return $false }
    $flag = Get-SafeBool $Object $Name
    if ($null -eq $TierEnabled -or $null -eq $flag) { return $null }
    return $flag
}

# Immutability columns for a repository or an extent's repository (docs/vbr-sdk-notes.md
# "Scale-Out Tiers"; 12.3.2.3617, 13.1.2.57, 13.2.0.193). The source is picked by which
# properties the object has:
# - BackupImmutabilityEnabled (object repositories with a flag): that flag, even when a period
#   is set (AzureArchive reads False with a period). Days from ImmutabilityPeriod.
# - else ImmutabilityPeriod (a DataCloudVault capacity repository has no flag): enabled when the
#   period is above 0.
# - else GetImmutabilitySettings() (block repositories, performance extents): IsEnabled; days
#   from IntervalDays, which is set even when immutability is off.
# ImmutabilityDays is only filled when immutability is on. ImmutabilityMode is the SDK value as
# is (the block and object enums differ); VBR 12 has none, so it reads empty there.
function Get-ImmutabilityColumns {
    param($Repo)
    $out = @{ ImmutabilityEnabled = $null; ImmutabilityDays = $null; ImmutabilityMode = $null }
    if ($null -eq $Repo) { return $out }
    $hasFlag   = Get-Safe { [bool]$Repo.PSObject.Properties['BackupImmutabilityEnabled'] }
    $hasPeriod = Get-Safe { [bool]$Repo.PSObject.Properties['ImmutabilityPeriod'] }
    if ($hasFlag -or $hasPeriod) {
        $period = Get-Safe { $Repo.ImmutabilityPeriod }
        $out.ImmutabilityEnabled = if ($hasFlag) { Get-SafeBool $Repo 'BackupImmutabilityEnabled' }
                                   elseif ($null -ne $period) { [int]$period -gt 0 } else { $null }
        $out.ImmutabilityMode = Get-Safe { $m = $Repo.ImmutabilityMode; if ($null -ne $m) { [string]$m } else { $null } }
    } else {
        $settings = Get-Safe { $Repo.GetImmutabilitySettings() }
        if ($null -eq $settings) { return $out }
        $period = Get-Safe { $settings.IntervalDays }
        $out.ImmutabilityEnabled = Get-SafeBool $settings 'IsEnabled'
        $out.ImmutabilityMode = Get-Safe { $m = $settings.ImmutabilityMode; if ($null -ne $m) { [string]$m } else { $null } }
    }
    if ($out.ImmutabilityEnabled -eq $true) { $out.ImmutabilityDays = $period }
    $out
}

# A capacity extent's size limit in GiB; empty when no limit is set (see $repoColumns).
function Get-SizeLimitGB {
    param($Repo)
    if ((Get-SafeBool $Repo 'SizeLimitEnabled') -ne $true) { return $null }
    Get-Safe { $Repo.SizeLimit }
}

# CapacityBytes, FreeBytes and UsedBytes (see $repoColumns). A size reads InBytes, else InGigabytes x 1 GiB.
function Get-RepoSpaceColumns {
    param($Repo)
    $out = @{ CapacityBytes = $null; FreeBytes = $null; UsedBytes = $null }
    if ($null -eq $Repo) { return $out }
    $out.UsedBytes = Get-Safe {
        $used = [Veeam.Backup.Core.CBackupRepository]::GetRepositoryBackupsSize([guid][string]$Repo.Id)
        if ($null -ne $used -and [long]$used -ge 0) { [long]$used } else { $null }
    }
    if ((Get-SafeBool $Repo 'SizeLimitEnabled') -eq $false) { return $out }
    # Get-VBRCapacityExtent's Repository is a PowerShell info object with no GetContainer()
    # (13.1.2.57): read the core object CBackupRepository.Get returns for its Id instead.
    $source = $Repo
    if (-not (Get-Safe { [bool]$Repo.PSObject.Methods['GetContainer'] })) {
        $source = Get-Safe { [Veeam.Backup.Core.CBackupRepository]::Get([guid][string]$Repo.Id) }
    }
    $container = Get-Safe { $source.GetContainer() }
    if ($null -eq $container) { return $out }
    foreach ($pair in @(@('CapacityBytes', 'CachedTotalSpace'), @('FreeBytes', 'CachedFreeSpace'))) {
        $size = Get-Safe { $container.($pair[1]) }
        $out[$pair[0]] = Get-Safe {
            if ($null -eq $size) { $null }
            elseif ($size.PSObject.Properties['InBytes'] -and $null -ne $size.InBytes) { [long]$size.InBytes }
            elseif ($null -ne $size.InGigabytes) { [long]([double]$size.InGigabytes * 1GB) }
            else { $null }
        }
        # VBR caches -1 when there is no limit to measure against (13.1.2.57, 13.2.0.193).
        if ($null -ne $out[$pair[0]] -and $out[$pair[0]] -lt 0) { $out[$pair[0]] = $null }
    }
    $out
}

# SOBR tier policy columns (see $repoColumns).
function Get-SobrTierColumns {
    param($Sobr)
    $capOn  = Get-SafeBool $Sobr 'EnableCapacityTier'
    $archOn = Get-SafeBool $Sobr 'ArchiveTierEnabled'
    @{
        CapacityTierEnabled           = $capOn
        CapacityTierCopy              = Get-EffectiveTierFlag $Sobr $capOn 'CapacityTierCopyPolicyEnabled'
        CapacityTierMove              = Get-EffectiveTierFlag $Sobr $capOn 'CapacityTierMovePolicyEnabled'
        # Days restore points stay on the performance tier before they move (the move policy's window).
        OperationalRestoreDays        = Get-Safe { $Sobr.OperationalRestorePeriod }
        # Capacity tier override: move the oldest files once the performance tier is this % full.
        CapacityOverrideEnabled       = Get-SafeBool $Sobr 'OverridePolicyEnabled'
        CapacityOverrideThresholdPct  = Get-Safe { $Sobr.OverrideSpaceThreshold }
        ArchiveTierEnabled            = $archOn
        ArchiveTierCopy               = Get-EffectiveTierFlag $Sobr $archOn 'ArchiveTierCopyPolicyEnabled'
        ArchiveTierMove               = Get-EffectiveTierFlag $Sobr $archOn 'ArchiveTierMovePolicyEnabled'
        # "Archive GFS backups older than N days" (user-confirmed, #22). ArchivePeriod reads 90
        # even with the archive tier off, so it is left empty unless the tier is on.
        ArchiveOlderThanDays          = if ($archOn -eq $true) { Get-Safe { $Sobr.ArchivePeriod } } else { $null }
        CostOptimizedArchive          = Get-SafeBool $Sobr 'CostOptimizedArchiveEnabled'
        ArchiveFullBackupMode         = Get-SafeBool $Sobr 'ArchiveFullBackupModeEnabled'
        CapacityTierEncryptionEnabled = Get-SafeBool $Sobr 'EncryptionEnabled'
        ArchiveTierEncryptionEnabled  = Get-SafeBool $Sobr 'ArchiveTierEncryptionEnabled'
    }
}

# Row values for a repository or an extent: its immutability columns plus Kind, Name, Id, Type
# and Sobr. Name and Type are read from $Repo (an extent's Repository); Type from $TypeProperty
# (archive extents name it ArchiveType). Every read goes through Get-Safe.
function Get-RepoRowValues {
    param($Repo, [string]$Kind, $Id, [string]$Sobr, [string]$TypeProperty = 'Type')
    $values = Get-ImmutabilityColumns $Repo
    $values.Kind = $Kind
    $values.Name = Get-Safe { $Repo.Name }
    $values.Id   = $Id
    $values.Type = Get-Safe { [string]$Repo.$TypeProperty }
    $values.Sobr = $Sobr
    $space = Get-RepoSpaceColumns $Repo
    # GetRepositoryBackupsSize doesn't count data offloaded to a capacity or archive extent: it read 0 on extents
    # holding 95-156 GB (12.3.2.3617, 13.1.2.57). Empty says it couldn't be read; 0 would say the extent is empty.
    if ($Kind -eq 'CapacityExtent' -or $Kind -eq 'ArchiveExtent') { $space.UsedBytes = $null }
    # An external repository (Veeam Backup for Azure/AWS/Google storage) has no capacity: its
    # container echoes used space as capacity with 0 free (13.1.2.57), or 0 and 0 (12.3.2.3617).
    # Its lock is ObjectLockEnabled (True on a Vault container, 13.1.2.57), which the immutability
    # read above doesn't see.
    if ($Kind -eq 'ExternalRepository') {
        $space.CapacityBytes = $null; $space.FreeBytes = $null
        # The generic read gives False there whatever the lock: empty when the flag can't be read.
        $values.ImmutabilityEnabled = Get-SafeBool $Repo 'ObjectLockEnabled'
    }
    foreach ($k in $space.Keys) { $values[$k] = $space[$k] }
    $values
}

# One SOBR extent: adds its Repositories row to $repoRows, and $repoById entries under both the extent Id and its
# repository Id, pointing back at the SOBR, so a backup whose RepositoryId names an extent still
# resolves to its SOBR. $Extra adds the row values only that kind of extent has.
function New-ExtentRow {
    param($Extent, [string]$Kind, $Sobr, [string]$SobrId, [string]$TypeProperty = 'Type', [hashtable]$Extra)
    $repo = Get-Safe { $Extent.Repository }
    $sobrName = Get-Safe { $Sobr.Name }
    $extId = Get-Safe { $Extent.Id }
    $values = Get-RepoRowValues $repo $Kind $extId $sobrName $TypeProperty
    $values.ExtentStatus = Get-Safe { [string]$Extent.Status }
    if ($Extra) { foreach ($k in $Extra.Keys) { $values[$k] = $Extra[$k] } }
    $repoRows.Add((New-RepoRow $values))
    foreach ($k in @([string]$extId, [string](Get-Safe { $repo.Id }))) {
        if ($k -and $k -ne $SobrId) { $repoById[$k] = [pscustomobject]@{ Name = $values.Name; Kind = $Kind; Sobr = $sobrName; SobrId = $SobrId } }
    }
}

foreach ($r in @(Get-Safe { Get-VBRBackupRepository -WarningAction SilentlyContinue })) {
    if ($null -eq $r) { continue }
    $values = Get-RepoRowValues $r 'Repository' (Get-Safe { $r.Id }) $null
    $rId = [string]$values.Id
    if ($rId) { $repoById[$rId] = [pscustomobject]@{ Name = $values.Name; Kind = 'Repository'; Sobr = $null } }
    $values.StandaloneEncryptionEnabled = Get-Safe {
        $perm = Get-VBREPPermission -Repository $r -WarningAction SilentlyContinue
        if ($null -ne $perm) { Get-SafeBool @($perm)[0] 'IsEncryptionEnabled' } else { $null }
    }
    $repoRows.Add((New-RepoRow $values))
}

foreach ($sobr in @(Get-Safe { Get-VBRBackupRepository -ScaleOut -WarningAction SilentlyContinue })) {
    if ($null -eq $sobr) { continue }
    $sobrId = [string](Get-Safe { $sobr.Id })   # never $null: it keys the extent maps
    $sobrName = Get-Safe { $sobr.Name }
    # SOBR entries win over a same-Id plain repository entry.
    if ($sobrId) { $repoById[$sobrId] = [pscustomobject]@{ Name = $sobrName; Kind = 'SOBR'; Sobr = $sobrName; SobrId = $sobrId } }
    $sobrValues = Get-SobrTierColumns $sobr
    $sobrValues.Kind = 'SOBR'; $sobrValues.Name = $sobrName; $sobrValues.Id = Get-Safe { $sobr.Id }; $sobrValues.Type = 'ScaleOut'; $sobrValues.Sobr = $sobrName
    $sobrValues.StandaloneEncryptionEnabled = Get-Safe {
        $perm = Get-VBREPPermission -Repository $sobr -WarningAction SilentlyContinue
        if ($null -ne $perm) { Get-SafeBool @($perm)[0] 'IsEncryptionEnabled' } else { $null }
    }
    $repoRows.Add((New-RepoRow $sobrValues))

    foreach ($ext in @(Get-Safe { $sobr.Extent })) {
        if ($null -eq $ext) { continue }
        New-ExtentRow $ext 'PerformanceExtent' $sobr $sobrId
    }

    $cap = @(Get-Safe { Get-VBRCapacityExtent -Repository $sobr -WarningAction SilentlyContinue } | Where-Object { $_ })
    $capacityExtentsBySobr[$sobrId] = $cap
    foreach ($c in $cap) {
        New-ExtentRow $c 'CapacityExtent' $sobr $sobrId -Extra @{ SizeLimitGB = Get-SizeLimitGB (Get-Safe { $c.Repository }) }
    }

    $arch = @(Get-Safe { Get-VBRArchiveExtent -Repository $sobr -WarningAction SilentlyContinue } | Where-Object { $_ })
    $archiveExtentsBySobr[$sobrId] = $arch
    foreach ($a in $arch) {
        New-ExtentRow $a 'ArchiveExtent' $sobr $sobrId -TypeProperty 'ArchiveType'
    }
}
# External repositories (Azure, AWS, Google): where a public cloud backup's files live (an Azure
# IaaS backup's RepositoryId is in no other listing and CBackupRepository.Get doesn't find it,
# 13.1.2.57). Each gets a row of Kind ExternalRepository and a $repoById entry, so a backup on it
# resolves to it. Listed by the static CExternalRepository.GetAll(): on 13.1.2.57 it returned the
# Vault on Azure repositories (Type VeeamVaultAzureExternal, Group ExternalRepository) while
# Get-VBRExternalRepository threw ("The specified external repository type is invalid"). The
# cmdlet is a fallback when GetAll() fails or returns nothing. Name, Id and Type are read where
# they exist; capacity and free space stay empty (Get-RepoRowValues), used space is
# GetRepositoryBackupsSize, anything unreadable stays empty. Both failing adds no rows.
$extRepos = @(Get-Safe { [Veeam.Backup.ExternalRepository.CExternalRepository]::GetAll() } | Where-Object { $null -ne $_ })
$extReposSource = 'CExternalRepository.GetAll'   # which source listed them, for the probe
$extReposError = $null   # the cmdlet's error message, for the probe; $null when it ran or wasn't needed
if ($extRepos.Count -eq 0) {
    $extReposSource = 'Get-VBRExternalRepository'
    try { $extRepos = @(Get-VBRExternalRepository -WarningAction SilentlyContinue | Where-Object { $null -ne $_ }) }
    catch {
        $extReposError = $_.Exception.Message
        Write-Log "External repositories not listed (Get-VBRExternalRepository): $extReposError"
    }
}
foreach ($er in $extRepos) {
    $erId = Get-Safe { $v = [string]$er.Id; if ($v -and $v -ne [string][guid]::Empty) { $v } else { $null } }
    if ($erId -and $repoById.ContainsKey($erId)) { continue }
    $values = Get-RepoRowValues $er 'ExternalRepository' $erId $null
    $repoRows.Add((New-RepoRow $values))
    if ($erId) { $repoById[$erId] = [pscustomobject]@{ Name = $values.Name; Kind = 'ExternalRepository'; Sobr = $null } }
}
if ($extRepos.Count -gt 0) { Write-Log "Found $($extRepos.Count) external repositories ($extReposSource)." }

# A repository Id that no listing above holds: looked up with CBackupRepository.Get and added
# to Repositories. A Veeam Data Cloud Vault Archive repository a NAS job backs up to directly is
# such a repository: Get-VBRBackupRepository, Get-VBRObjectStorageRepository and
# Get-VBRArchiveObjectStorageRepository all leave it out, but Get(Id) returns it with Type
# VeeamVaultAzureArchive and Group ArchiveRepository (13.2.0.193). Its Kind is ArchiveRepository
# when Group says so, else Repository. An Id CBackupRepository.Get misses is tried with
# CExternalRepository.Get (an external repository GetAll didn't list, 13.1.2.57): Kind
# ExternalRepository. An Id neither finds is remembered and not asked again.
# Repositories_*.csv is written after the sections that call this (region Repositories CSV).
$repoLookupMisses = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
function Resolve-RepositoryById {
    param([string]$Id)
    if (-not $Id -or $Id -eq [string][guid]::Empty) { return $null }
    if ($repoById.ContainsKey($Id)) { return $repoById[$Id] }
    if ($repoLookupMisses.Contains($Id)) { return $null }
    $repo = Get-Safe { [Veeam.Backup.Core.CBackupRepository]::Get([guid]$Id) }
    $source = 'CBackupRepository.Get'
    if ($null -eq $repo) {
        $repo = Get-Safe { [Veeam.Backup.ExternalRepository.CExternalRepository]::Get([guid]$Id) }
        $source = 'CExternalRepository.Get'
    }
    if ($null -eq $repo) { [void]$repoLookupMisses.Add($Id); return $null }
    $kind = if ($source -eq 'CExternalRepository.Get') { 'ExternalRepository' }
            elseif ((Get-Safe { [string]$repo.Group }) -eq 'ArchiveRepository') { 'ArchiveRepository' }
            else { 'Repository' }
    $values = Get-RepoRowValues $repo $kind $Id $null
    $repoRows.Add((New-RepoRow $values))
    $repoById[$Id] = [pscustomobject]@{ Name = $values.Name; Kind = $kind; Sobr = $null }
    Write-Log "Repository '$($values.Name)' [$Id] ($($values.Type)) is listed by no cmdlet: added from $source."
    return $repoById[$Id]
}
#endregion

#region Jobs
# Every job the server knows about, so each backup can be checked for a live job link.
# A backup whose JobId is empty or names no existing job is what the console shows under
# Disk (Imported) or Orphaned: nothing applies retention to it any more.
$jobById     = @{}
# JobId -> { source name -> that source's raw job object }. $jobById keeps one row per job
# (first source wins), but the same job comes back as a different typed object from each
# cmdlet (NAS, copy, agent), and some settings live only on one of them. Every source's
# object is kept here for the settings columns.
$jobObjectsById = @{}
$jobSources  = [System.Collections.Generic.List[string]]::new()
$jobSamples  = [ordered]@{}   # first job from each source, dumped to the probe file

# Reads the first of several possible property names (job classes differ between cmdlets).
function Get-FirstProperty {
    param($Object, [string[]]$Names)
    foreach ($n in $Names) {
        $p = $Object.PSObject.Properties[$n]
        if ($p -and $null -ne $p.Value -and [string]$p.Value -ne '') { return $p.Value }
    }
    return $null
}

# Jobs_*.csv retention columns, in spec order (#27):
#   RetentionType                 Days or RestorePoints (VBR's Cycles).
#   RetentionValue                the number RetentionType names.
#   GfsWeekly/GfsMonthly/GfsYearly  how many to keep; 0 when off. On only when the GFS policy
#                                 switch and the period's switch are both on (they can disagree).
#   DeletedItemsRetentionEnabled  True/False; DeletedItemsRetentionDays: days.
#   LongTermRetentionType/Value   NAS only: VBR's long-term unit (e.g. Yearly) and count; 0 when off.
$jobRetentionColumns = @('RetentionType', 'RetentionValue', 'GfsWeekly', 'GfsMonthly', 'GfsYearly',
    'DeletedItemsRetentionEnabled', 'DeletedItemsRetentionDays', 'LongTermRetentionType', 'LongTermRetentionValue')

# The CBackupJob option tree of one job ($jobObjectsById entry): GetAll's object, else Get-VBRJob's.
function Get-JobOptionTree {
    param([System.Collections.IDictionary]$Objects)
    if ($Objects['CBackupJob.GetAll']) { return $Objects['CBackupJob.GetAll'] }
    return $Objects['Get-VBRJob']
}

# A job's BackupStorageOptions: under Options, else on the job itself (same values).
function Get-JobStorageOptions {
    param($Tree)
    $so = Get-Safe { $Tree.Options.BackupStorageOptions }
    if ($null -eq $so) { $so = Get-Safe { $Tree.BackupStorageOptions } }
    return $so
}

# A GFS period's count: 0 when the policy or the period is off, $null when either switch or
# the count can't be read (Get-Safe gives $null, which must not read as off).
function Get-GfsCount {
    param($PolicyOn, $PeriodOn, $Count)
    if ($null -eq $PolicyOn) { return $null }
    if (-not [bool]$PolicyOn) { return 0 }
    if ($null -eq $PeriodOn) { return $null }
    if (-not [bool]$PeriodOn) { return 0 }
    return ConvertTo-NullableInt $Count
}

# Retention of one job from its source objects ($jobObjectsById entry). Returns the columns
# it could read; the rest stay empty.
function Get-JobRetention {
    param([string]$JobType, [System.Collections.IDictionary]$Objects)
    $r = [ordered]@{}
    if ($null -eq $Objects) { return $r }
    $nas  = $Objects['Get-VBRUnstructuredBackupJob']
    $app  = $Objects['Get-VBRApplicationBackupJob']
    $tree = Get-JobOptionTree $Objects

    # Replicas: doesn't apply (#13). NAS backup copy: its option tree is unverified and the
    # NAS job's is known to be wrong, so it stays empty until a lab shows the right source.
    # Tape jobs: not collected (spec #27).
    if ($JobType -like '*Replica*' -or $JobType -eq 'NasBackupCopy' -or $Objects['Get-VBRTapeJob']) { return $r }

    # NAS: Get-VBRUnstructuredBackupJob, even when GetAll listed the job first; its option
    # tree holds a default (7 days against a real 28). No NAS object = unreadable.
    if ($nas -or $JobType -eq 'NasBackup') {
        if (-not $nas) { return $r }
        $stType = Get-Safe { [string]$nas.ShortTermRetentionType }
        if ($stType -eq 'Daily') {
            $r.RetentionType  = 'Days'
            $r.RetentionValue = Get-Safe { ConvertTo-NullableInt $nas.ShortTermRetentionPeriod }
        }
        # The long-term type and period are filled even when long-term is off (filler).
        $ltOn = Get-Safe { $nas.LongTermRetentionPeriodEnabled }
        $r.LongTermRetentionType  = Get-Safe { $v = [string]$nas.LongTermRetentionType; if ($v) { $v } else { $null } }
        $r.LongTermRetentionValue = if ($null -eq $ltOn) { $null } elseif (-not [bool]$ltOn) { 0 } else { Get-Safe { ConvertTo-NullableInt $nas.LongTermRetentionPeriod } }
        return $r
    }

    # Application policy (VBRApplicationBackupJob): RetentionPolicy is days; GFS from
    # GFSOptions. No policy-level GFS switch is known, so each period's own switch decides.
    if ($app) {
        $days = Get-Safe { ConvertTo-NullableInt $app.RetentionPolicy }
        if ($null -ne $days) { $r.RetentionType = 'Days'; $r.RetentionValue = $days }
        $g = Get-Safe { $app.GFSOptions }
        if ($null -ne $g) {
            $r.GfsWeekly  = Get-GfsCount $true (Get-Safe { $g.WeeklyGFSEnabled })  (Get-Safe { $g.WeeklyOptions.RetentionPeriod })
            $r.GfsMonthly = Get-GfsCount $true (Get-Safe { $g.MonthlyGFSEnabled }) (Get-Safe { $g.MonthlyOptions.RetentionPeriod })
            $r.GfsYearly  = Get-GfsCount $true (Get-Safe { $g.YearlyGFSEnabled })  (Get-Safe { $g.YearlyOptions.RetentionPeriod })
        }
        return $r
    }

    # Standalone and per-host plug-in jobs: retention is set on the plug-in side.
    if ($Objects['Get-VBRPluginJob']) { return $r }

    # VM, agent, backup copy, hypervisor plug-in: the CBackupJob option tree. The three
    # BackupStorageOptions paths hold identical values; GenerationPolicy is filler.
    if (-not $tree) { return $r }
    $so = Get-JobStorageOptions $tree
    if ($null -ne $so) {
        switch (Get-Safe { [string]$so.RetentionType }) {
            'Days'   { $r.RetentionType = 'Days';          $r.RetentionValue = Get-Safe { ConvertTo-NullableInt $so.RetainDaysToKeep } }
            'Cycles' { $r.RetentionType = 'RestorePoints'; $r.RetentionValue = Get-Safe { ConvertTo-NullableInt $so.RetainCycles } }
        }
        $r.DeletedItemsRetentionEnabled = Get-SafeBool $so 'EnableDeletedVmDataRetention'
        $r.DeletedItemsRetentionDays    = Get-Safe { ConvertTo-NullableInt $so.RetainDays }
    }
    $gfs = Get-Safe { $tree.Options.GfsPolicy }
    if ($null -ne $gfs) {
        $on = Get-Safe { $gfs.IsEnabled }
        $r.GfsWeekly  = Get-GfsCount $on (Get-Safe { $gfs.Weekly.IsEnabled })  (Get-Safe { $gfs.Weekly.KeepBackupsForNumberOfWeeks })
        $r.GfsMonthly = Get-GfsCount $on (Get-Safe { $gfs.Monthly.IsEnabled }) (Get-Safe { $gfs.Monthly.KeepBackupsForNumberOfMonths })
        $r.GfsYearly  = Get-GfsCount $on (Get-Safe { $gfs.Yearly.IsEnabled })  (Get-Safe { $gfs.Yearly.KeepBackupsForNumberOfYears })
    }
    return $r
}

# Jobs_*.csv settings that block a Move to object storage (#32), in spec order (#27):
#   EncryptionEnabled     True/False: the job's next points will be encrypted
#                         (BackupStorageOptions.StorageEncryptionEnabled; copy jobs without an
#                         option tree: VBRBackupCopyJob.StorageOptions.EncryptionEnabled).
#   BackupMethod          Incremental / ForeverIncremental / ReverseIncremental, from
#                         Options.BackupTargetOptions.Algorithm and TransformFullToSyntethic (sic).
#   SyntheticFullEnabled  True/False: TransformFullToSyntethic; agent jobs SyntheticFullOptions.Enabled.
#   CompactFullEnabled    True/False: Options.GenerationPolicy.EnableCompactFull; agent jobs
#                         CompactFullOptions.Enabled.
# Paths from docs/vbr-sdk-notes.md "Job Settings" (13.1.2.57, 13.2.0.193) and lab probe dumps
# (12.3.2.3617, 13.2.0.193): every job read Algorithm Increment.
$jobMoveColumns = @('EncryptionEnabled', 'BackupMethod', 'SyntheticFullEnabled', 'CompactFullEnabled')

# Move-blocking settings of one job from its source objects ($jobObjectsById entry).
# Returns the columns it could read; the rest stay empty.
function Get-JobMoveSettings {
    param([string]$JobType, [System.Collections.IDictionary]$Objects)
    $r = [ordered]@{}
    if ($null -eq $Objects) { return $r }
    $tree  = Get-JobOptionTree $Objects
    $agent = $Objects['Get-VBRComputerBackupJob']
    $copy  = $Objects['Get-VBRBackupCopyJob']

    # Don't apply or not known: replicas; NAS jobs and copies (their option tree holds defaults,
    # and no source names a NAS equivalent); application policies and plug-in jobs (no source
    # names their settings); tape jobs (not collected, spec #27).
    if ($JobType -like '*Replica*' -or $JobType -like 'Nas*' -or $Objects['Get-VBRUnstructuredBackupJob'] -or
        $Objects['Get-VBRNASBackupCopyJob'] -or $Objects['Get-VBRApplicationBackupJob'] -or $Objects['Get-VBRPluginJob'] -or
        $Objects['Get-VBRTapeJob']) { return $r }

    $isCopy  = $copy -or $Objects['Get-VBRComputerBackupCopyJob'] -or
        @('SimpleBackupCopyPolicy', 'SimpleBackupCopyParentWorker', 'SimpleBackupCopyWorker', 'BackupSync') -contains $JobType
    $isAgent = $agent -or @('EpAgentBackup', 'EpAgentPolicy', 'EndpointBackup') -contains $JobType

    $so = $null
    if ($tree) {
        $so = Get-JobStorageOptions $tree
        if ($null -ne $so) { $r.EncryptionEnabled = Get-Safe { ConvertTo-NullableBool $so.StorageEncryptionEnabled } }
    } elseif ($copy) {
        $r.EncryptionEnabled = Get-Safe { ConvertTo-NullableBool $copy.StorageOptions.EncryptionEnabled }
    }

    if ($isAgent) {
        # Agent jobs keep synthetic and compact full on their own (typed) options; no typed
        # object = unreadable. A blank CompactFullOptions (seen on an agent-managed job) stays empty.
        if ($agent) {
            $r.SyntheticFullEnabled = Get-Safe { ConvertTo-NullableBool $agent.SyntheticFullOptions.Enabled }
            $r.CompactFullEnabled   = Get-Safe { ConvertTo-NullableBool $agent.CompactFullOptions.Enabled }
        }
    } elseif ($tree) {
        $r.CompactFullEnabled = Get-Safe { ConvertTo-NullableBool $tree.Options.GenerationPolicy.EnableCompactFull }
        # Copy jobs have no backup method or synthetic full setting.
        if (-not $isCopy) {
            $r.SyntheticFullEnabled = Get-Safe { ConvertTo-NullableBool $tree.Options.BackupTargetOptions.TransformFullToSyntethic }
        }
    }

    # Backup method from the option tree (copy jobs: doesn't apply). Increment with synthetic
    # fulls = Incremental; with neither synthetic nor active full (EnableFullBackup) =
    # ForeverIncremental. Active full without synthetic, and any other Algorithm value (no lab
    # has shown a reverse incremental job's), stay empty rather than guessed.
    if ($tree -and -not $isCopy) {
        $bto = Get-Safe { $tree.Options.BackupTargetOptions }
        if ($null -ne $bto) {
            $alg    = Get-Safe { [string]$bto.Algorithm }
            $synth  = Get-Safe { ConvertTo-NullableBool $bto.TransformFullToSyntethic }
            $active = if ($null -ne $so) { Get-Safe { ConvertTo-NullableBool $so.EnableFullBackup } } else { $null }
            if ($alg -eq 'Increment' -and $synth -eq $true) { $r.BackupMethod = 'Incremental' }
            elseif ($alg -eq 'Increment' -and $synth -eq $false -and $active -eq $false) { $r.BackupMethod = 'ForeverIncremental' }
        }
    }
    return $r
}

# Jobs_*.csv copy, target and agent columns, in spec order (#27):
#   CopyMode                   copy jobs: Immediate / Periodic / LegacyPeriodic. VBRBackupCopyJob.Mode
#                              (Get-VBRBackupCopyJob), else ScheduleOptions.OptionsContinuous.Enabled
#                              (True = Immediate, False = Periodic); JobType BackupSync = LegacyPeriodic
#                              (provisional: from the docs, no lab has one). Not PeriodicModeScheduleEnabled,
#                              which reads True on Immediate jobs. Mode Immediate and the continuous flag
#                              True verified on 12.3.2.3617, 13.1.2.57, 13.2.0.193; no lab has a periodic job.
#   CopySourceJobNames/Ids     copy jobs: ';'-separated, same order. CBackupJob.LinkedJobIds (filled on
#                              disabled jobs too; joins to JobId, 12.3.2.3617 and 13.2.0.193); BackupSync
#                              jobs: Get-VBRLegacyBackupCopySourceJob. An Id with no job = (not found).
#   CopySourceRepositoryNames/Ids  same, from CBackupJob.LinkedRepositoryIds (joins to Repositories.Id,
#                              12.3.2.3617). An Id with no repository = (not found) (not in the spec; README).
#   TargetRepositoryName/Id    every job: NAS jobs Get-VBRUnstructuredBackupJob ShortTermBackupRepository.Id
#                              first (a NasBackup job's Info.TargetRepositoryId named no repository,
#                              13.2.0.193); else CBackupJob.Info.TargetRepositoryId, else VBRBackupCopyJob
#                              TargetRepository.Id (equal, 13.1.2.57 and 13.2.0.193); the SOBR's Id for a
#                              SOBR target, so it joins to Repositories.Id. Name from the repository map;
#                              empty when the Id isn't there. An empty Guid = empty.
#   AgentJobMode               agent jobs: ManagedByBackupServer / ManagedByAgent, Mode on
#                              Get-VBRComputerBackupJob (13.1.2.57, 13.2.0.193; 12.3.2.3617).
$jobCopyColumns   = @('CopyMode', 'CopySourceJobNames', 'CopySourceJobIds', 'CopySourceRepositoryNames', 'CopySourceRepositoryIds')
$jobTargetColumns = @('TargetRepositoryName', 'TargetRepositoryId')
$jobAgentColumns  = @('AgentJobMode')
$jobCopyTypes     = @('SimpleBackupCopyPolicy', 'SimpleBackupCopyParentWorker', 'SimpleBackupCopyWorker', 'BackupSync')

# Names for a list of Ids, from a map of Id -> object with a name property; '(not found)'
# for an Id that isn't in the map.
function Get-NameList {
    param([string[]]$Ids, [hashtable]$Map, [string]$NameProperty)
    @($Ids | ForEach-Object { if ($Map.ContainsKey($_) -and $Map[$_].$NameProperty) { [string]$Map[$_].$NameProperty } else { '(not found)' } }) -join ';'
}

# A list of Guids as lowercase strings; $null when unreadable. Empty Guids are dropped.
function ConvertTo-IdList {
    param($Values)
    if ($null -eq $Values) { return $null }
    @(@($Values) | ForEach-Object { [string]$_ } | Where-Object { $_ -and $_ -ne [string][guid]::Empty } | ForEach-Object { $_.ToLowerInvariant() })
}

# Copy settings of one job (#33) from its source objects ($jobObjectsById entry). Needs the
# full $jobById and $repoById for the names, so it runs in the second pass.
function Get-JobCopySettings {
    param([string]$JobType, [System.Collections.IDictionary]$Objects)
    $r = [ordered]@{}
    if ($null -eq $Objects) { return $r }
    $tree    = Get-JobOptionTree $Objects
    $copy    = $Objects['Get-VBRBackupCopyJob']
    $nasCopy = $Objects['Get-VBRNASBackupCopyJob']
    $isCopy  = $copy -or $nasCopy -or $Objects['Get-VBRComputerBackupCopyJob'] -or $JobType -eq 'NasBackupCopy' -or $jobCopyTypes -contains $JobType
    if (-not $isCopy -or $Objects['Get-VBRTapeJob']) { return $r }

    # Mode. NAS backup copy jobs: no source names their mode, so only a typed Mode that reads.
    if ($JobType -eq 'BackupSync') { $r.CopyMode = 'LegacyPeriodic' }
    else {
        foreach ($t in @($copy, $Objects['Get-VBRComputerBackupCopyJob'], $nasCopy)) {
            if ($null -eq $t) { continue }
            $m = Get-Safe { [string]$t.Mode }
            if (@('Immediate', 'Periodic') -contains $m) { $r.CopyMode = $m; break }
        }
        if (-not $r.Contains('CopyMode') -and $tree -and -not ($nasCopy -or $JobType -eq 'NasBackupCopy')) {
            $cont = Get-Safe { ConvertTo-NullableBool $tree.ScheduleOptions.OptionsContinuous.Enabled }
            if ($null -ne $cont) { $r.CopyMode = if ($cont) { 'Immediate' } else { 'Periodic' } }
        }
    }

    # Source jobs: legacy jobs from their cmdlet, the rest from LinkedJobIds.
    $jobIds = $null
    if ($JobType -eq 'BackupSync') {
        if ($tree) {
            $src = Get-Safe { @(Get-VBRLegacyBackupCopySourceJob -Job $tree -WarningAction SilentlyContinue | Where-Object { $null -ne $_ }) }
            if ($null -ne $src) { $jobIds = ConvertTo-IdList @($src | ForEach-Object { Get-Safe { $_.Id } }) }
        }
    } elseif ($tree) {
        $jobIds = ConvertTo-IdList (Get-Safe { $tree.LinkedJobIds })
    }
    if ($null -ne $jobIds -and $jobIds.Count -gt 0) {
        $r.CopySourceJobNames = Get-NameList $jobIds $jobById 'JobName'
        $r.CopySourceJobIds   = $jobIds -join ';'
    }
    $repoIds = if ($tree) { ConvertTo-IdList (Get-Safe { $tree.LinkedRepositoryIds }) } else { $null }
    if ($null -ne $repoIds -and $repoIds.Count -gt 0) {
        $r.CopySourceRepositoryNames = Get-NameList $repoIds $repoById 'Name'
        $r.CopySourceRepositoryIds   = $repoIds -join ';'
    }
    return $r
}

# Target repository of one job (#32): every job type the Id can be read for.
function Get-JobTargetRepository {
    param([System.Collections.IDictionary]$Objects)
    $r = [ordered]@{}
    if ($null -eq $Objects) { return $r }
    $tree = Get-JobOptionTree $Objects
    $id = $null
    # NAS jobs: Get-VBRUnstructuredBackupJob's ShortTermBackupRepository (a CBackupRepository)
    # first. A NasBackup job's Info.TargetRepositoryId named no repository (13.2.0.193 lab).
    $nas = $Objects['Get-VBRUnstructuredBackupJob']
    if ($nas) { $id = Get-Safe { $st = $nas.ShortTermBackupRepository; if ($null -ne $st) { [string]$st.Id } else { $null } } }
    if ((-not $id -or $id -eq [string][guid]::Empty) -and $tree) { $id = Get-Safe { [string]$tree.Info.TargetRepositoryId } }
    if (-not $id -and $Objects['Get-VBRBackupCopyJob']) { $id = Get-Safe { [string]$Objects['Get-VBRBackupCopyJob'].TargetRepository.Id } }
    if (-not $id -or $id -eq [string][guid]::Empty) { return $r }
    $id = $id.ToLowerInvariant()
    $r.TargetRepositoryId = $id
    $info = Resolve-RepositoryById $id
    if ($info) { $r.TargetRepositoryName = [string]$info.Name }
    return $r
}

# Agent job mode (#33): only the two named values; anything else stays empty.
function Get-JobAgentMode {
    param([System.Collections.IDictionary]$Objects)
    $r = [ordered]@{}
    if ($null -eq $Objects -or -not $Objects['Get-VBRComputerBackupJob']) { return $r }
    $m = Get-Safe { [string]$Objects['Get-VBRComputerBackupJob'].Mode }
    if (@('ManagedByBackupServer', 'ManagedByAgent') -contains $m) { $r.AgentJobMode = $m }
    return $r
}

$jobQueries = [ordered]@{
    'CBackupJob.GetAll'             = { [Veeam.Backup.Core.CBackupJob]::GetAll() }
    'Get-VBRJob'                    = { Get-VBRJob -WarningAction SilentlyContinue }
    'Get-VBRBackupCopyJob'          = { Get-VBRBackupCopyJob -WarningAction SilentlyContinue }
    'Get-VBRComputerBackupJob'      = { Get-VBRComputerBackupJob -WarningAction SilentlyContinue }
    'Get-VBRComputerBackupCopyJob'  = { Get-VBRComputerBackupCopyJob -WarningAction SilentlyContinue }
    'Get-VBRUnstructuredBackupJob'  = { Get-VBRUnstructuredBackupJob -WarningAction SilentlyContinue }
    'Get-VBRNASBackupCopyJob'       = { Get-VBRNASBackupCopyJob -WarningAction SilentlyContinue }
    'Get-VBRPluginJob'              = { Get-VBRPluginJob -WarningAction SilentlyContinue }
    # VBR-managed application policies (SQL, SAP HANA, Oracle RMAN, MongoDB) come back only here.
    'Get-VBRApplicationBackupJob'   = { Get-VBRApplicationBackupJob -WarningAction SilentlyContinue }
    # Backup-to-tape jobs: CBackupJob.GetAll() doesn't return them (docs/vbr-sdk-notes.md,
    # Listing jobs). Listed only; their retention, move and copy cells stay empty.
    'Get-VBRTapeJob'                = { Get-VBRTapeJob -WarningAction SilentlyContinue }
}
foreach ($src in $jobQueries.Keys) {
    $found = $null
    try { $found = @(& $jobQueries[$src] | Where-Object { $null -ne $_ }) } catch { continue }
    $jobSources.Add("$src=$($found.Count)")
    if ($found.Count -gt 0) { $jobSamples[$src] = $found[0] }
    foreach ($j in $found) {
        $jid = Get-Safe { [string]$j.Id }
        if (-not $jid -or $jid -eq [string][guid]::Empty) { continue }
        if (-not $jobObjectsById.ContainsKey($jid)) { $jobObjectsById[$jid] = [ordered]@{} }
        if (-not $jobObjectsById[$jid].Contains($src)) { $jobObjectsById[$jid][$src] = $j }
        if ($jobById.ContainsKey($jid)) { continue }
        $row = [pscustomobject][ordered]@{
            JobId      = $jid
            JobName    = Get-Safe { [string]$j.Name }
            JobType    = Get-Safe { [string](Get-FirstProperty $j @('JobType', 'Type', 'TypeToString', 'ApplicationType')) }
            # Schedule switched off = the job is disabled in the console.
            Enabled    = Get-Safe { ConvertTo-NullableBool (Get-FirstProperty $j @('IsScheduleEnabled', 'JobEnabled', 'IsEnabled', 'Enabled', 'ScheduleEnabled')) }
            Source     = $src
        }
        # Settings columns, filled after every source has been read (see below).
        foreach ($c in ($jobRetentionColumns + $jobMoveColumns + $jobCopyColumns + $jobTargetColumns + $jobAgentColumns)) { $row | Add-Member -NotePropertyName $c -NotePropertyValue $null }
        # Spec #27: the console's job type label (TypeToString of the object that listed the job
        # first); empty when that object has no TypeToString. CBackupJob.TypeToString is read
        # elsewhere already; which typed cmdlet objects carry it is mock-tested only.
        $row | Add-Member -NotePropertyName 'JobTypeName' -NotePropertyValue (Get-Safe { $t = $j.TypeToString; if ($null -ne $t) { [string]$t } else { $null } })
        $jobById[$jid] = $row
    }
}

# Retention (#31). Off is 0/False; an empty cell means the column doesn't apply to the job
# (replica, plug-in-side retention, NAS-only columns) or couldn't be read. Sources are in
# docs/vbr-sdk-notes.md "Job Settings" (13.1.2.57, 13.2.0.193); NAS names from lab probes
# (12.3.2.3617, 13.1.2.57, 13.2.0.193).
foreach ($jid in @($jobById.Keys)) {
    $row  = $jobById[$jid]
    $objs = $jobObjectsById[$jid]
    $ret  = Get-JobRetention $row.JobType $objs
    foreach ($c in $jobRetentionColumns) { if ($ret.Contains($c)) { $row.$c = $ret[$c] } }
    # Move-blocking settings (#32). Off is False; empty = doesn't apply or couldn't be read.
    $mv = Get-JobMoveSettings $row.JobType $objs
    foreach ($c in $jobMoveColumns) { if ($mv.Contains($c)) { $row.$c = $mv[$c] } }
    # Copy (#33), target (#32) and agent (#33) settings. Empty on rows they don't apply to;
    # on their own rows, empty = couldn't be read.
    $set = Get-JobCopySettings $row.JobType $objs
    $tg = Get-JobTargetRepository $objs
    $ag = Get-JobAgentMode $objs
    foreach ($c in $jobCopyColumns)   { if ($set.Contains($c)) { $row.$c = $set[$c] } }
    foreach ($c in $jobTargetColumns) { if ($tg.Contains($c))  { $row.$c = $tg[$c] } }
    foreach ($c in $jobAgentColumns)  { if ($ag.Contains($c))  { $row.$c = $ag[$c] } }
}

$jobListLoaded = $jobById.Count -gt 0
# BackupPolicyTag -> the set of listed job Ids whose own raw object (any source) carries it. The
# Azure IaaS job (JobType VmbApiPolicyTempJob) carries its backups' BackupPolicyTag, which is no
# job's Id (13.1.2.57): see LinkedByPolicyTag in Resolve-BackupContext. Empty and all-zero tags
# are skipped. A set, so a job listed by two sources counts once.
$jobIdsByPolicyTag = @{}
foreach ($jid in @($jobObjectsById.Keys)) {
    foreach ($src in @($jobObjectsById[$jid].Keys)) {
        $jtag = Get-Safe { $v = $jobObjectsById[$jid][$src].BackupPolicyTag; if ($null -ne $v) { [string]$v } else { $null } }
        if (-not $jtag -or $jtag -eq [string][guid]::Empty) { continue }
        if (-not $jobIdsByPolicyTag.ContainsKey($jtag)) { $jobIdsByPolicyTag[$jtag] = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase) }
        [void]$jobIdsByPolicyTag[$jtag].Add($jid)
    }
}
$jobCsv = Join-Path $OutputFolder "Jobs_${safeServer}_$stamp.csv"
Export-InventoryCsv @($jobById.Values) $jobCsv (@('JobId', 'JobName', 'JobType', 'Enabled', 'Source') + $jobRetentionColumns + $jobMoveColumns + $jobCopyColumns + $jobTargetColumns + $jobAgentColumns + @('JobTypeName'))
Write-Log ("Found {0} jobs ({1})." -f $jobById.Count, ($jobSources -join ', '))
if (-not $jobListLoaded) { Write-Log 'No jobs could be listed; JobLinkState will be Unknown.' 'WARNING' }
#endregion

#region Backups
$allBackups = @(Get-VBRBackup -WarningAction SilentlyContinue | Where-Object { $null -ne $_ })
$backups = $allBackups
if ($BackupName) {
    $backups = @($allBackups | Where-Object { $n = $_.Name; @($BackupName | Where-Object { $n -like $_ }).Count -gt 0 })
}
Write-Log "Found $($backups.Count) backups to process."
#endregion

#region Restore points
$seen = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
$rows = [System.Collections.Generic.List[object]]::new()
$probeSamples = @{}   # one sample per tier combination, dumped to the probe file
$i = 0

# CBackup.BackupPlatform.IsVmbAPIPlatform as a bool; $null when it can't be read. True on
# Proxmox, AHV and Morpheus backups and their children, False on Azure IaaS (13.1.2.57, 13.2.0.193).
function Get-VmbApiPlatformFlag {
    param($Backup)
    Get-Safe { ConvertTo-NullableBool $Backup.BackupPlatform.IsVmbAPIPlatform }
}

# Link states of a backup matched to a listed job it carries no Id of (Resolve-BackupContext):
# their job applies retention, and LinkedJobId names it.
$jobMatchedLinkStates = @('LinkedByPolicyTag', 'LinkedByName')

# Job and repository context for one backup. The parent carries the job identity for
# per-machine chains; the repository is taken from the backup itself first, then its
# parent, and an extent resolves up to its SOBR.
function Resolve-BackupContext {
    param($Backup)
    $parent = Get-Safe { $Backup.GetParentOrThis() }
    if ($null -eq $parent) { $parent = $Backup }
    $jobName = Get-Safe { [string]$parent.JobName }
    if (-not $jobName) { $jobName = Get-Safe { [string]$parent.Name } }

    $repoInfo = $null
    $repoId   = $null
    foreach ($candidate in @((Get-Safe { [string]$Backup.RepositoryId }), (Get-Safe { [string]$parent.RepositoryId }))) {
        if ($candidate -and (Resolve-RepositoryById $candidate)) { $repoId = $candidate; $repoInfo = $repoById[$candidate]; break }
    }
    if ($repoInfo -and $repoInfo.Kind -ne 'SOBR' -and $repoInfo.SobrId) {
        $repoId   = $repoInfo.SobrId
        $repoInfo = $repoById[$repoId]
    }
    $isSobr = [bool]($repoInfo -and $repoInfo.Kind -eq 'SOBR')

    # Job link: NoJob = no JobId (imported, or detached from its job); JobNotFound = the
    # JobId names a job that no longer exists (deleted job, or a standalone agent's own job);
    # LinkedByPolicyTag and LinkedByName below.
    $jobId   = Get-Safe { [string]$parent.JobId }
    $hasJob  = $jobId -and $jobId -ne [string][guid]::Empty
    $job     = if ($hasJob -and $jobById.ContainsKey($jobId)) { $jobById[$jobId] } else { $null }
    $linkState = if (-not $hasJob) { 'NoJob' }
                 elseif ($job) { 'Linked' }
                 elseif (-not $jobListLoaded) { 'Unknown' }
                 else { 'JobNotFound' }
    $jobType = Get-Safe { [string]$parent.JobType }
    # CBackup.IsImported (undocumented, lab-verified on VBR 13.1: True on an imported backup
    # with an all-zero JobId, False on a live per-machine child). Checked on the parent and
    # on the backup itself; blank only if neither exposes the property.
    $isImported = Get-Safe {
        $vals = @(foreach ($b in @($parent, $Backup)) { ConvertTo-NullableBool (Get-FirstProperty $b @('IsImported')) })
        if ($vals.Count -gt 0) { $vals -contains $true } else { $null }
    }
    $policyTag = Get-Safe { [string]$parent.BackupPolicyTag }
    if (-not $policyTag -or $policyTag -eq [string][guid]::Empty) { $policyTag = Get-Safe { [string]$Backup.BackupPolicyTag } }
    if ($policyTag -eq [string][guid]::Empty) { $policyTag = $null }
    # A public cloud backup (Azure IaaS) carries no job Id: JobId all zeros, IsImported True, a
    # BackupPolicyTag that is no job's Id, and BackupPlatform.IsVmbAPIPlatform False, while its job
    # is listed with JobType VmbApiPolicyTempJob (13.1.2.57). JobId stays as VBR reports it.
    #   LinkedByPolicyTag: exactly one listed job carries the same BackupPolicyTag on its own
    #     object and has the same JobType (the Azure IaaS job does, 13.1.2.57). Tried first.
    #   LinkedByName: else, when no job carries the tag, exactly one listed job has both the name
    #     and the JobType. The name is the only link left (as vHC links such backups).
    $matchedJobId = $null
    $tagMatches = 0
    if ($linkState -eq 'NoJob' -and $jobListLoaded -and $isImported -eq $true -and $jobType -eq 'VmbApiPolicyTempJob' -and
        (Get-VmbApiPlatformFlag $parent) -ne $true) {
        if ($policyTag -and $jobIdsByPolicyTag.ContainsKey($policyTag)) {
            $byTag = @($jobIdsByPolicyTag[$policyTag] | Where-Object { $jobById.ContainsKey($_) -and $jobById[$_].JobType -ceq $jobType })
            $tagMatches = $byTag.Count
            if ($byTag.Count -eq 1) {
                $job = $jobById[$byTag[0]]
                $matchedJobId = $job.JobId
                $linkState = 'LinkedByPolicyTag'
            }
        }
        # Two or more jobs carrying the tag is conflicting evidence: no link, the name isn't tried.
        if ($linkState -eq 'NoJob' -and $tagMatches -eq 0 -and $jobName) {
            $byName = @($jobById.Values | Where-Object { $_.JobName -ceq $jobName -and $_.JobType -ceq $jobType })
            if ($byName.Count -eq 1) {
                $job = $byName[0]
                $matchedJobId = $job.JobId
                $linkState = 'LinkedByName'
            }
        }
    }
    # The console's job type label: CBackup.TypeToString of the top-level backup ('VMware
    # Backup', 'Nutanix AHV Backup', 'Backup Copy', 'Microsoft SQL Server Backup'), else the
    # job's TypeToString (Jobs_*.csv JobTypeName).
    $jobTypeName = Get-Safe { $t = $parent.TypeToString; if ($null -ne $t) { [string]$t } else { $null } }
    if (-not $jobTypeName -and $job) { $jobTypeName = $job.JobTypeName }
    # The job the policy tag names: the job whose Id it is, else the one listed job that carries
    # the same BackupPolicyTag on its own object (an Azure IaaS job, 13.1.2.57).
    $policyTagJobName = $null
    if ($policyTag) {
        if ($jobById.ContainsKey($policyTag)) { $policyTagJobName = $jobById[$policyTag].JobName }
        elseif ($jobIdsByPolicyTag.ContainsKey($policyTag) -and $jobIdsByPolicyTag[$policyTag].Count -eq 1) {
            $tagJobId = @($jobIdsByPolicyTag[$policyTag])[0]
            if ($jobById.ContainsKey($tagJobId)) { $policyTagJobName = $jobById[$tagJobId].JobName }
        }
    }

    # One raw property dump per job type and link state, so the probe shows whether this
    # VBR build exposes an explicit "imported" flag on the backup object.
    $sampleKey = '{0}|{1}' -f $jobType, $linkState
    if (-not $backupSamples.ContainsKey($sampleKey) -and $backupSamples.Count -lt 12) {
        $backupSamples[$sampleKey] = $parent
    }

    return [pscustomobject]@{
        BackupName  = Get-Safe { [string]$parent.Name }
        BackupId    = Get-Safe { [string]$parent.Id }
        JobName     = $jobName
        JobType     = $jobType
        JobTypeName = $jobTypeName
        JobId       = $jobId
        # The job a LinkedByPolicyTag or LinkedByName backup was matched to (internal: not a column).
        MatchedJobId = $matchedJobId
        JobLinkState = $linkState
        JobExists   = if ($linkState -eq 'Unknown') { $null } else { [bool]$job }
        JobEnabled  = if ($job) { $job.Enabled } else { $null }
        # Job Id the backup was created under. Kept on an imported backup whose JobId is all
        # zeros (lab-verified for an agent policy), so it links imported sets to their origin job.
        BackupPolicyTag = $policyTag
        PolicyTagJobName = $policyTagJobName
        BackupIsImported = $isImported
        Resolved    = [bool]$repoInfo
        RepoName    = if ($repoInfo) { $repoInfo.Name } else { 'Unknown (orphaned/imported?)' }
        IsSobr      = $isSobr
        CapExtents  = if ($isSobr) { @($capacityExtentsBySobr[$repoId]) } else { @() }
        ArchExtents = if ($isSobr) { @($archiveExtentsBySobr[$repoId]) } else { @() }
    }
}
# The child backups of one backup, from both SDK calls (GetAllChildBackupsIncludingThis() and
# FindChildBackups(), docs/vbr-sdk-notes.md "Backup Nesting"), minus the backup itself,
# de-duplicated by Id. An ordered map of child Id -> child. IsChildBackup can
# read False on a real child, so it isn't used as a filter. Used for restore points and for
# Backups_*.csv rows alike.
# The SDK path of what Get-ChildBackupMap returns, for probe dump headings.
$childBackupsPath = 'CBackup.{GetAllChildBackupsIncludingThis(), FindChildBackups()}'
function Get-ChildBackupMap {
    param($Backup)
    $selfId = Get-Safe { [string]$Backup.Id }
    $map = [ordered]@{}
    foreach ($c in @(@(Get-Safe { $Backup.GetAllChildBackupsIncludingThis() }) + @(Get-Safe { $Backup.FindChildBackups() }))) {
        if ($null -eq $c) { continue }
        $cid = Get-Safe { [string]$c.Id }
        if ($cid -and $cid -ne $selfId -and -not $map.Contains($cid)) { $map[$cid] = $c }
    }
    return $map
}

# Tier placement and sizes of one storage file, read the same way for RestorePoints and
# StorageFiles: IsContentInternal = performance tier, IsContentFrozen = archive tier; capacity
# tier when a shadow copy is on one of $CapExtents (copy mode, FindShadowStorageByOriginalStorageId)
# or the content is held externally (even when the SOBR or its capacity extent couldn't be
# resolved). Stats.BackupSize is the size of the file, Stats.DataSize the data read before
# compression and dedupe. A flag or size that can't be read is $null, never False or 0.
# Shadow is the last shadow storage tried (for the encryption probe); CapacityExtent the name
# of the capacity extent holding the shadow copy.
function Get-StorageFileFacts {
    param($Storage, $CapExtents)
    $f = @{
        OnPerformanceTier = Get-SafeBool $Storage 'IsContentInternal'
        OnCapacityTier    = $false
        OnArchiveTier     = Get-SafeBool $Storage 'IsContentFrozen'
        CapacityExtent    = $null
        Shadow            = $null
        BackupSizeBytes   = Get-Safe { ConvertTo-NullableInt64 $Storage.Stats.BackupSize }
        DataSizeBytes     = Get-Safe { ConvertTo-NullableInt64 $Storage.Stats.DataSize }
    }
    if ($null -ne $Storage) {
        foreach ($ct in @($CapExtents)) {
            if ($null -eq $ct) { continue }
            $f.Shadow = Get-Safe { [Veeam.Backup.Core.CStorage]::FindShadowStorageByOriginalStorageId($Storage.Id, $ct.Id) }
            if ($f.Shadow -and (Get-Safe { $f.Shadow.IsContentExternal })) {
                $f.OnCapacityTier = $true
                $f.CapacityExtent = Get-Safe { $ct.Repository.Name }
                break
            }
        }
    }
    if (-not $f.OnCapacityTier -and (Get-SafeBool $Storage 'IsContentExternal') -and -not $f.OnArchiveTier) { $f.OnCapacityTier = $true }
    $f
}

# ---- Tape exclusion. Tape-held backups (a job's points copied to tape) read IsTapeBackup False,
# carry the source job's JobType and no repository, aren't listed by Get-VBRBackup, and their
# JobId is the tape job's Id (13.1.2.57); Get-VBRTapeBackup lists the tape-held parents. They are
# left out of every file: a backup is tape-held when it or its GetParentOrThis() reads
# IsTapeBackup True, has a Get-VBRTapeBackup Id, or has a JobId Get-VBRTapeJob lists. The
# tape job JobId match is lab-verified (13.1.2.57); the Get-VBRTapeBackup Id match is
# mock-tested only (no lab run yet). The tape-held parent of a matching child is recorded too.
$tapeJobIds = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
foreach ($jid in @($jobObjectsById.Keys)) { if ($jobObjectsById[$jid].Contains('Get-VBRTapeJob')) { [void]$tapeJobIds.Add($jid) } }
$tapeBackupIds = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
# Obsolete on 13.1 ("no longer supported"), so it may go: $null (unreadable) never stops the run.
$tapeBackupList = Get-Safe { , @(Get-VBRTapeBackup -WarningAction SilentlyContinue | Where-Object { $null -ne $_ }) }
foreach ($tb in @($tapeBackupList)) {
    $tbId = Get-Safe { [string]$tb.Id }
    if ($tbId -and $tbId -ne [string][guid]::Empty) { [void]$tapeBackupIds.Add($tbId) }
}
$tapeVerdict = @{}   # backup Id -> tape-held or not
$tapeSkippedIds = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
function Test-TapeBackup {
    param($Backup)
    if ($null -eq $Backup) { return $false }
    $id = Get-Safe { [string]$Backup.Id }
    if ($id -and $tapeVerdict.ContainsKey($id)) { return $tapeVerdict[$id] }
    $isTape = $false
    foreach ($b in @($Backup, (Get-Safe { $Backup.GetParentOrThis() }))) {
        if ($null -eq $b) { continue }
        $bid = Get-Safe { [string]$b.Id }
        $jid = Get-Safe { [string]$b.JobId }
        if ((Get-Safe { [bool]$b.IsTapeBackup }) -or ($bid -and $tapeBackupIds.Contains($bid)) -or ($jid -and $tapeJobIds.Contains($jid))) {
            $isTape = $true
            # The matching backup is tape-held too (the parent, when the match came from it).
            if ($bid) { $tapeVerdict[$bid] = $true; [void]$tapeSkippedIds.Add($bid) }
            break
        }
    }
    if ($id) {
        $tapeVerdict[$id] = $isTape
        if ($isTape) { [void]$tapeSkippedIds.Add($id) }
    }
    return $isTape
}

# A restore point's own backup: rp.BackupId in the Get-VBRBackup index, else rp.GetBackup(),
# cached by Id ($null cached too, so a missing backup is looked up once). Mock-tested only
# (no lab run yet); rp.GetBackup() itself is lab-verified (docs/vbr-sdk-notes.md).
$backupObjById = @{}
foreach ($b in $allBackups) { $bid = Get-Safe { [string]$b.Id }; if ($bid -and -not $backupObjById.ContainsKey($bid)) { $backupObjById[$bid] = $b } }
function Get-PointBackup {
    param($Rp, [string]$Id)
    if ($Id -and $backupObjById.ContainsKey($Id)) { return $backupObjById[$Id] }
    $b = Get-Safe { $Rp.GetBackup() }
    if ($Id) { $backupObjById[$Id] = $b }
    return $b
}

# -BackupName on a point: its own backup's name or its top-level parent's name matches a
# pattern. Mock-tested only (no lab run yet).
function Test-BackupNameMatch {
    param($Backup)
    if ($null -eq $Backup) { return $false }
    foreach ($b in @($Backup, (Get-Safe { $Backup.GetParentOrThis() }))) {
        $n = Get-Safe { [string]$b.Name }
        if ($n -and @($BackupName | Where-Object { $n -like $_ }).Count -gt 0) { return $true }
    }
    return $false
}

$contextByBackupId = @{}
# Backup objects reached only through their restore points: a point's own backup (rp.GetBackup())
# and its GetParentOrThis(), when the point came back while enumerating another backup. Get-VBRBackup
# may not list them and no child call may return them (lab, 12.3.2.3617 and 13.1.2.57: an orphaned
# backup, a replica, and a linked backup copy's workers), yet RestorePoints names them, so
# Backups_*.csv gives them rows too (the join contract). Id -> backup object, in discovery order.
$pointBackupsById = [ordered]@{}
# Backup Id -> PointsRead for each backup enumerated below, for Backups_*.csv: Yes (read, possibly
# zero points), RefusedPlugin (refused as an application plug-in backup or plug-in backup copy)
# or Error (the read threw for another reason); hypervisor plug-in children read one by one get
# their own value, and their parent reads Yes when at least one child was read, else Error.
$pointsReadById = @{}
$backupSamples = @{}   # JobType|JobLinkState -> backup object, dumped to the probe file
# Collection-gap probes (wayfinder map, issue #3). Probe file only, no CSV columns yet.
$pluginBackups = [System.Collections.Generic.List[object]]::new()   # backups whose points the cmdlet refuses (#10)
$encSamples = @{}   # BackupId -> oldest/newest point and storage, for the encryption probe (#6)

# Restore points of tape-held backups and the tape exclusion count (logged below).
$tapePointsSkipped = 0
# (rp, enumerated backup) pairs, de-duplicated on the point Id; rows are built from them below.
$pointPairs = [System.Collections.Generic.List[object]]::new()
# The row context of a point whose own backup can't be found: never the enumerated backup's.
$unknownCtx = [pscustomobject]@{
    BackupName = $null; BackupId = $null; JobName = $null; JobType = $null; JobTypeName = $null; JobId = $null
    JobLinkState = $null; JobExists = $null; JobEnabled = $null; BackupPolicyTag = $null; PolicyTagJobName = $null
    BackupIsImported = $null; Resolved = $false; RepoName = 'Unknown (orphaned/imported?)'; IsSobr = $false
    CapExtents = @(); ArchExtents = @()
}

# One backup's restore points through Get-VBRRestorePoint -Backup, for the per-backup fallback
# and for a backup the sweep left out. Sets its PointsRead (Yes, RefusedPlugin or Error; a
# hypervisor plug-in parent's children get their own) and adds its points, de-duplicated on the
# point Id, to $pointPairs with the backup as the enumerated one.
function Read-BackupPoints {
    param($backup)
    $backupId = Get-Safe { [string]$backup.Id }

    $points = $null
    $refusedMessage = $null
    try {
        $points = @(Get-VBRRestorePoint -Backup $backup -WarningAction SilentlyContinue)
    } catch {
        $refusedMessage = [string]$_.Exception.Message
    }
    if ($null -ne $refusedMessage) {
        if ($refusedMessage -match 'enterprise application plug-in') { $pluginBackups.Add($backup) }

        # Hypervisor plug-in backups (AHV, Proxmox, HPE Morpheus VME; JobType VmbApiPolicyTempJob)
        # are refused like application plug-ins, with the same message, but each per-VM child
        # reads normally and returns ordinary points with BackupId = the child. Decided on the
        # parent's JobType, not the message: application plug-ins have no readable children.
        # Verified: Proxmox 13.1.2.57, Morpheus 13.2.0.193 (child BackupSize sum matches the
        # points' sum de-duplicated on StorageId); AHV with data TBC. IsPluginBackup is False on
        # these, so it isn't used.
        if ((Get-Safe { [string]$backup.JobType }) -ne 'VmbApiPolicyTempJob') {
            Write-Log "Backup '$($backup.Name)' [$($backup.Id)] skipped, restore points could not be read: $refusedMessage" 'WARNING'
            # RefusedPlugin: application plug-in backups (SQL Server, SAP HANA, Oracle RMAN) and
            # plug-in backup copies, whose points VBR won't list; their files go to StorageFiles.
            # Decided on the refusal message (13.2.0.193 lab: every refused backup of these types).
            if ($backupId) { $pointsReadById[$backupId] = if ($refusedMessage -match 'enterprise application plug-in') { 'RefusedPlugin' } else { 'Error' } }
            return
        }
        $childMap = Get-ChildBackupMap $backup
        if ($childMap.Count -eq 0) {
            Write-Log "Backup '$($backup.Name)' [$($backup.Id)] skipped, restore points could not be read and it has no child backups: $refusedMessage" 'WARNING'
            if ($backupId) { $pointsReadById[$backupId] = 'Error' }
            return
        }
        Write-Log "Backup '$($backup.Name)' [$($backup.Id)] is a hypervisor plug-in backup: reading its restore points through $($childMap.Count) child backups."
        $childPoints = [System.Collections.Generic.List[object]]::new()
        $anyChildRead = $false
        foreach ($childId in @($childMap.Keys)) {
            $child = $childMap[$childId]
            # Each child in its own try: one unreadable child never stops the run or its siblings.
            try {
                foreach ($cp in @(Get-VBRRestorePoint -Backup $child -WarningAction SilentlyContinue)) { if ($null -ne $cp) { $childPoints.Add($cp) } }
                $pointsReadById[$childId] = 'Yes'   # Backups_*.csv PointsRead
                $anyChildRead = $true
            } catch {
                $pointsReadById[$childId] = 'Error'
                Write-Log "Child backup '$(Get-Safe { [string]$child.Name })' [$(Get-Safe { [string]$child.Id })] of '$($backup.Name)' skipped, restore points could not be read: $($_.Exception.Message)" 'WARNING'
            }
        }
        # The points' BackupId is the child, so the loop below labels them from the child's
        # context, whose GetParentOrThis() gives BackupId = parent and the parent's job.
        $points = @($childPoints)
        # The parent reads Yes when at least one child was read (the children carry their own
        # values), Error when none could be.
        if (-not $anyChildRead) {
            if ($backupId) { $pointsReadById[$backupId] = 'Error' }
            return
        }
    }
    if ($backupId) { $pointsReadById[$backupId] = 'Yes' }

    # Rows are built below, once every backup has been read.
    foreach ($rp in $points) {
        if ($null -eq $rp) { continue }
        $rpId = Get-Safe { [string]$rp.Id }
        if ($rpId -and -not $seen.Add($rpId)) { continue }   # parent backups can list children's points too
        $pointPairs.Add(@{ Rp = $rp; Enum = $backup })
    }
}

# All points first, as vHC does: one unscoped Get-VBRRestorePoint call. vHC saw it fail as a
# whole when a backup can't be read; then every backup is read on its own below. On 13.2.0.193
# it succeeded with application plug-in backups present and left their points out, so the sweep
# path reads those backups on their own too. It ran on 12.3.2.3617, 13.1.2.57 and 13.2.0.193.
# The path taken goes to the log and the probe file.
$rpPath = $null
$sweepError = $null
$sweepPoints = $null
try { $sweepPoints = @(Get-VBRRestorePoint -WarningAction SilentlyContinue) } catch { $sweepError = [string]$_.Exception.Message }
if ($null -eq $sweepError) {
    $rpPath = 'sweep'
    foreach ($rp in $sweepPoints) {
        if ($null -eq $rp) { continue }
        $rpId = Get-Safe { [string]$rp.Id }
        if ($rpId -and -not $seen.Add($rpId)) { continue }
        $pointPairs.Add(@{ Rp = $rp; Enum = $null })
    }
    # The sweep leaves out the points of backups VBR won't list them for, without failing: on
    # 13.2.0.193 it returned no point of the application plug-in backups (SQL Server, Oracle RMAN,
    # SAP HANA) that Get-VBRRestorePoint -Backup refuses. So a listed backup is covered only when
    # a point names it or one of its children. One the sweep didn't cover is read on its own
    # when it or a child backup holds files, or they can't be listed (refused: RefusedPlugin, its files go to
    # StorageFiles); with no files it has no points and reads Yes. Not read on its own otherwise: -Backup on an empty backup
    # returns every point on the server (13.1.2.57).
    $sweepCount = $pointPairs.Count
    $coveredIds = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($pair in @($pointPairs)) {
        $pbid = Get-Safe { [string]$pair.Rp.BackupId }
        if (-not $pbid -or $coveredIds.Contains($pbid)) { continue }
        [void]$coveredIds.Add($pbid)
        $pb = Get-PointBackup $pair.Rp $pbid
        $parentId = Get-Safe { [string]$pb.GetParentOrThis().Id }
        if ($parentId) { [void]$coveredIds.Add($parentId) }
    }
    $sweepRead = 0
    foreach ($backup in $backups) {
        if (Test-TapeBackup $backup) { continue }
        $backupId = Get-Safe { [string]$backup.Id }
        if (-not $backupId) { continue }
        if ($coveredIds.Contains($backupId)) { $pointsReadById[$backupId] = 'Yes'; continue }
        # Its own files and its child backups' files: a plug-in backup copy's parent holds none
        # of its own, its unlisted child does (13.2.0.193). Files that can't be listed count as
        # some, so an unreadable backup isn't taken for empty.
        $fileCount = Get-Safe { @($backup.GetAllStorages() | Where-Object { $null -ne $_ }).Count }
        if ($fileCount -eq 0) {
            $childMap = Get-ChildBackupMap $backup
            foreach ($cid in @($childMap.Keys)) {
                $c = $childMap[$cid]
                $fileCount = Get-Safe { @($c.GetAllStorages() | Where-Object { $null -ne $_ }).Count }
                if ($null -eq $fileCount -or $fileCount -gt 0) { break }
            }
        }
        if ($null -eq $fileCount -or $fileCount -gt 0) { Read-BackupPoints $backup; $sweepRead++ } else { $pointsReadById[$backupId] = 'Yes' }
    }
    Write-Log "Restore points: read every point in one call (sweep): $sweepCount points; $sweepRead backups with files but no points read on their own, $($pointPairs.Count - $sweepCount) points more."
} else {
    $rpPath = 'fallback'
    Write-Log "Restore points: the one-call read failed, reading backup by backup instead: $sweepError"
    foreach ($backup in $backups) {
        $i++
        Write-Progress -Activity 'Collecting restore points' -Status $backup.Name -PercentComplete (($i / [math]::Max($backups.Count, 1)) * 100)

        # Tape-held backups are left out of every file (Test-TapeBackup).
        if (Test-TapeBackup $backup) { continue }
        Read-BackupPoints $backup
    }
    Write-Log "Restore points: read backup by backup (per-backup fallback): $($pointPairs.Count) points."
}

# The RestorePoints columns in file order: the order of the row built below. A NAS point's row
# (Backups CSV region) is built from this list, so the header is right when a NAS row comes first,
# and an export with no rows still gets it. A new column goes at the end of both.
$rpHeader = @('VbrServer', 'JobName', 'JobType', 'JobId', 'JobLinkState', 'JobExists', 'JobEnabled', 'BackupIsImported',
    'BackupPolicyTag', 'PolicyTagJobName', 'BackupName', 'BackupId', 'PointBackupId', 'EnumeratedBackup',
    'RepositoryName', 'RepositoryIsSobr', 'WorkloadName', 'ObjectId', 'RestorePointId', 'OriginalOibId',
    'CreationTimeUtc', 'CreationTimeLocal', 'StorageCreationUtc', 'PointType', 'GfsPeriod', 'GfsDates',
    'IsShadowArchive', 'IsImmutable', 'ImmutableTillUtc', 'OnPerformanceTier', 'OnCapacityTier', 'CapacityExtent',
    'OnArchiveTier', 'ArchiveExtent', 'IsAvailable', 'IsCorrupted', 'IsConsistent', 'HealthStatus', 'StorageId',
    'BackupSizeBytes', 'DataSizeBytes', 'DedupRatio', 'CompressRatio', 'SourceSizeBytes', 'StorageFile',
    'IsEncrypted', 'JobTypeName')

foreach ($pair in $pointPairs) {
    $rp = $pair.Rp
    $enumBackup = $pair.Enum   # the backup being read when the point came back; $null on the sweep path
    $rpId = Get-Safe { [string]$rp.Id }

    # Label the point from the backup it belongs to, never from the backup being enumerated:
    # Get-VBRRestorePoint -Backup can return other backups' points (seen on VBR 13.1.2, where
    # one orphaned parent returned thousands of points from many jobs, and an empty backup
    # returns every point on the server, 13.1.2.57). Its own backup: rp.BackupId in the backup
    # index, else rp.GetBackup() (cached). A point whose own backup can't be found at all gets
    # an empty context (repository Unknown), not the enumerated backup's.
    $pointBackupId = Get-Safe { [string]$rp.BackupId }
    $own = Get-PointBackup $rp $pointBackupId
    if ($null -ne $own -and (Test-TapeBackup $own)) { $tapePointsSkipped++; continue }
    # -BackupName: keep a point only when its own backup's or its top-level parent's name
    # matches, so an empty matching backup can't let other backups' points in.
    if ($BackupName -and -not (Test-BackupNameMatch $own)) { continue }
    $ctx = $unknownCtx
    if ($null -ne $own) {
        $ownId = Get-Safe { [string]$own.Id }
        if ($ownId) {
            if (-not $contextByBackupId.ContainsKey($ownId) -or $null -eq $contextByBackupId[$ownId]) { $contextByBackupId[$ownId] = Resolve-BackupContext $own }
            $ctx = $contextByBackupId[$ownId]
        } else {
            $ctx = Resolve-BackupContext $own
        }
        foreach ($kb in @($own, (Get-Safe { $own.GetParentOrThis() }))) {
            $kbId = Get-Safe { [string]$kb.Id }
            if ($kbId -and -not $pointBackupsById.Contains($kbId)) { $pointBackupsById[$kbId] = $kb }
            # Its chain's points were read (through this backup or the sweep): Yes, unless it
            # has a value of its own. Covers the parent too, which may never be enumerated.
            if ($kbId -and -not $pointsReadById.ContainsKey($kbId)) { $pointsReadById[$kbId] = 'Yes' }
        }
    }
    $capExtents  = $ctx.CapExtents
    $archExtents = $ctx.ArchExtents

    $storage = $null
    try { $storage = $rp.GetStorage() } catch {
        Write-Log "Restore point '$($rp.Name)' ($rpId) in backup '$(Get-Safe { [string]$own.Name })': storage could not be read: $($_.Exception.Message)" 'WARNING'
    }

    # Tier flags and sizes as StorageFiles reads them. These columns predate #27: where the
    # shared read gives $null, the old cast is kept (False / 0 for a $null value, empty when
    # the read throws), so their values don't change.
    $facts      = Get-StorageFileFacts $storage $capExtents
    $onPerf     = if ($null -ne $facts.OnPerformanceTier) { $facts.OnPerformanceTier } else { Get-Safe { [bool]$storage.IsContentInternal } }
    $onArchive  = if ($null -ne $facts.OnArchiveTier) { $facts.OnArchiveTier } else { Get-Safe { [bool]$storage.IsContentFrozen } }
    $onCapacity = $facts.OnCapacityTier
    $capName    = $facts.CapacityExtent
    $shadow     = $facts.Shadow   # fresh per point, so the encryption probe never sees a stale shadow
    $sizeBytes  = if ($null -ne $facts.BackupSizeBytes) { $facts.BackupSizeBytes } else { Get-Safe { [int64]$storage.Stats.BackupSize } }
    $dataBytes  = if ($null -ne $facts.DataSizeBytes) { $facts.DataSizeBytes } else { Get-Safe { [int64]$storage.Stats.DataSize } }

    $archName = $null
    if ($onArchive -and $archExtents.Count -gt 0) { $archName = ($archExtents | ForEach-Object { Get-Safe { $_.Repository.Name } }) -join '; ' }

    $row = [pscustomobject][ordered]@{
        VbrServer          = $serverName
        JobName            = $ctx.JobName
        JobType            = $ctx.JobType
        JobId              = $ctx.JobId
        # Linked | LinkedByPolicyTag / LinkedByName (public cloud backup matched to its job by the
        # job's BackupPolicyTag or by name, see Resolve-BackupContext) | NoJob (imported or detached) | JobNotFound (job deleted) | Unknown
        JobLinkState       = $ctx.JobLinkState
        JobExists          = $ctx.JobExists
        JobEnabled         = $ctx.JobEnabled
        BackupIsImported   = $ctx.BackupIsImported
        BackupPolicyTag    = $ctx.BackupPolicyTag
        # Name of the job the policy tag points to, if that job still exists.
        PolicyTagJobName   = $ctx.PolicyTagJobName
        BackupName         = $ctx.BackupName
        BackupId           = $ctx.BackupId
        # The backup this point itself belongs to (a per-VM child for per-machine chains).
        PointBackupId      = $pointBackupId
        # Per-backup fallback only: the backup being read when the point came back; differs
        # from BackupId when Get-VBRRestorePoint -Backup returned another backup's point.
        # Empty on the sweep path (one call for every point).
        EnumeratedBackup   = if ($null -ne $enumBackup) { Get-Safe { [string]$enumBackup.Name } } else { $null }
        RepositoryName     = $ctx.RepoName
        RepositoryIsSobr   = [bool]$ctx.IsSobr
        WorkloadName       = Get-Safe { [string]$rp.Name }
        ObjectId           = Get-Safe { [string]$rp.ObjectId }
        RestorePointId     = $rpId
        # On a backup-copy point this is the source restore point's Id (lab-verified, VBR 13.1).
        # On a point moved to the capacity tier it can point elsewhere, so treat it as a hint.
        OriginalOibId      = Get-Safe { [string]$rp.OriginalOibId }
        # Point-in-time of the data. A backup-copy point keeps its source point's value
        # (lab-verified), so ObjectId + CreationTimeUtc matches copies across repositories.
        CreationTimeUtc    = ConvertTo-UtcString (Get-Safe { $rp.CreationTimeUtc })
        # VBR server local time. GFS weeks/months/years follow the server clock, so period
        # matching uses this, not UTC.
        CreationTimeLocal  = Get-Safe { ([datetime]$rp.CreationTime).ToString('yyyy-MM-ddTHH:mm:ss') }
        # When this file was written (a copy's value is the copy time, not the source time).
        StorageCreationUtc = ConvertTo-UtcString (Get-Safe { $storage.CreationTime })
        PointType          = Get-Safe { [string]$rp.Type }
        GfsPeriod          = Get-Safe { [string]$storage.GfsPeriod }
        GfsDates           = Get-Safe { (@($storage.GfsDates) | Where-Object { $_ } | ForEach-Object { [string]$_ }) -join '; ' }
        IsShadowArchive    = Get-Safe { [bool]$rp.IsShadowArchiveTier }
        # storage.IsImmutable read False even with a future lock date on a Vault copy (VBR 13.1),
        # so immutability is derived from the restore point's lock date instead.
        IsImmutable        = Get-Safe { $t = $rp.ImmutableTillUtc; ($null -ne $t) -and ([datetime]$t).ToUniversalTime() -gt [datetime]::UtcNow }
        ImmutableTillUtc   = ConvertTo-UtcString (Get-Safe { $rp.ImmutableTillUtc })
        OnPerformanceTier  = $onPerf
        OnCapacityTier     = $onCapacity
        CapacityExtent     = $capName
        OnArchiveTier      = $onArchive
        ArchiveExtent      = $archName
        # False = the console shows the point greyed out (backup file missing or unreachable).
        IsAvailable        = Get-Safe { [bool]$storage.IsAvailable }
        # Point health, kept separate from availability: a file can be present but corrupt.
        IsCorrupted        = Get-Safe { [bool]$rp.IsCorrupted }
        IsConsistent       = Get-Safe { [bool]$rp.IsConsistent }
        HealthStatus       = Get-Safe { [string]$rp.HealthStatus }
        # Size of the backup FILE. Several points share one file in jobs that don't write
        # per-machine files, so totals must be de-duplicated on StorageId.
        StorageId          = Get-Safe { [string]$storage.Id }
        BackupSizeBytes    = $sizeBytes
        # Data read before compression/dedupe; DataSize / BackupSize = overall reduction.
        DataSizeBytes      = $dataBytes
        # Stored as percentages (lab-verified, VBR 13.1): ratio = 100 / value, so 33 = 3.0x
        # dedupe and 64 = 1.56x compression, matching DataSize / BackupSize.
        DedupRatio         = Get-Safe { [int]$storage.Stats.DedupRatio }
        CompressRatio      = Get-Safe { [int]$storage.Stats.CompressRatio }
        SourceSizeBytes    = Get-Safe { [int64]$rp.ApproxSize }
        StorageFile        = Get-Safe { [string]$storage.FilePath }
        # #38: True when the job encrypted this point's own file (CStorage.IsEncrypted; COib has
        # no encryption flag). Lab-verified 13.1.2.57 and 13.2.0.193. A capacity-tier copy follows
        # the job too, not the tier's encryption, so read it with the SOBR's
        # CapacityTierEncryptionEnabled. Empty when the storage or its flag couldn't be read.
        IsEncrypted        = Get-SafeBool $storage 'IsEncrypted'
        # Spec #27: the console's job type label, CBackup.TypeToString of the top-level backup
        # (e.g. 'VMware Backup', 'Backup Copy'; lab-verified 13.1.2.57), else its job's
        # TypeToString (mock-tested only).
        JobTypeName        = $ctx.JobTypeName
    }
    $rows.Add($row)

    # Keep one sample per tier combination for the probe dump.
    $probeKey = '{0}|{1}|{2}|{3}|{4}' -f $onPerf, $onCapacity, $onArchive, $ctx.JobType, $ctx.Resolved
    if (-not $probeSamples.ContainsKey($probeKey) -and $probeSamples.Count -lt 16) {
        $probeSamples[$probeKey] = @{ Rp = $rp; Storage = $storage; Backup = $ctx.BackupName }
    }

    # Encryption probe (#6): oldest and newest point of up to 60 backups, with the
    # capacity-tier shadow storage if found, so a backup encrypted partway shows both states.
    # Guarded: probe capture must never stop the restore-point collection.
    try {
        # Keyed on the point's own backup: Get-VBRRestorePoint -Backup can return other
        # backups' points, which made one backup look partly encrypted in a lab run.
        $encKey = if ($pointBackupId) { $pointBackupId } else { $ctx.BackupId }
        $encWhen = Get-Safe { $rp.CreationTimeUtc }
        $encShadow = if ($onCapacity) { $shadow } else { $null }
        $encItem = @{ Rp = $rp; Storage = $storage; Shadow = $encShadow; When = $encWhen }
        if (-not $encKey -or $null -eq $own) {
            # No own backup to sample.
        } elseif (-not $encSamples.ContainsKey($encKey)) {
            if ($encSamples.Count -lt 60) {
                $encSamples[$encKey] = @{ Backup = $own; Oldest = $encItem; Newest = $encItem }
            }
        } else {
            $e = $encSamples[$encKey]
            if ($encWhen -and $e.Oldest.When -and $encWhen -lt $e.Oldest.When) { $e.Oldest = $encItem }
            if ($encWhen -and $e.Newest.When -and $encWhen -gt $e.Newest.When) { $e.Newest = $encItem }
        }
    } catch {}
}

Write-Progress -Activity 'Collecting restore points' -Completed
# RestorePoints_*.csv is written after the NAS backups (Backups CSV region), whose points are added
# to $rows there.
Write-Log "Tape: skipped $tapePointsSkipped restore points and $($tapeSkippedIds.Count) backups held on tape."
#endregion

#region Backups CSV
# One row per backup object, parents and children (spec #27). The same backups as the restore
# point loop (the -BackupName filter applies to listed backups only, tape backups are skipped),
# plus every backup a restore point named ($pointBackupsById: the point's own backup and its
# GetParentOrThis(), so every RestorePoints.BackupId and PointBackupId joins here), plus every
# child Get-ChildBackupMap finds (the same children the restore point loop reads),
# de-duplicated by Id. Get-VBRBackup can list a child
# whose IsChildBackup reads False (13.2.0.193), so levels come from ParentBackupId alone.
# Facts flow two ways: job and retention facts come down from the parent (Resolve-BackupContext
# reads GetParentOrThis()), file facts roll up (a parent's files include its children's).
$bkById = [ordered]@{}   # backup Id -> backup object, in discovery order
$bkQueue = [System.Collections.Generic.Queue[object]]::new()
foreach ($bk in @($backups) + @($pointBackupsById.Values)) { if ($null -ne $bk -and -not (Test-TapeBackup $bk)) { $bkQueue.Enqueue($bk) } }
while ($bkQueue.Count -gt 0) {
    $bk = $bkQueue.Dequeue()
    $bkId = Get-Safe { [string]$bk.Id }
    if (-not $bkId -or $bkById.Contains($bkId)) { continue }
    $bkById[$bkId] = $bk
    $kids = Get-ChildBackupMap $bk
    foreach ($kid in @($kids.Values)) { if (-not (Test-TapeBackup $kid)) { $bkQueue.Enqueue($kid) } }
}

# ParentBackupId, or $null for a top-level backup (empty or all-zero GUID).
function Get-BackupParentId {
    param($Backup)
    $p = Get-Safe { [string]$Backup.ParentBackupId }
    if (-not $p -or $p -eq [string][guid]::Empty) { return $null }
    return $p
}
$bkChildIds = @{}   # parent Id -> Ids of its children among the rows
foreach ($bkId in @($bkById.Keys)) {
    $pid0 = Get-BackupParentId $bkById[$bkId]
    if ($pid0) {
        if (-not $bkChildIds.ContainsKey($pid0)) { $bkChildIds[$pid0] = [System.Collections.Generic.List[string]]::new() }
        $bkChildIds[$pid0].Add($bkId)
    }
}

# Each backup's own storage files, or $null when GetAllStorages() threw ("couldn't be read",
# not "no files"). On a real per-machine parent it may already include the children's files;
# the roll-up below counts each file once on its storage Id either way.
$bkOwnFiles = @{}
foreach ($bkId in @($bkById.Keys)) {
    $bk = $bkById[$bkId]
    try { $bkOwnFiles[$bkId] = @($bk.GetAllStorages() | Where-Object { $null -ne $_ }) }
    catch {
        $bkOwnFiles[$bkId] = $null
        Write-Log "Backup '$(Get-Safe { $bk.Name })' [$bkId]: storage files could not be read: $($_.Exception.Message)" 'WARNING'
    }
}

# The files under one backup: its own plus all its descendants', keyed on storage Id so each
# file is counted once. $null when any of them couldn't be read, so a partial total never
# passes for a whole one.
function Get-BackupFileSet {
    param([string]$Id)
    $set = [ordered]@{}
    $todo = [System.Collections.Generic.Stack[string]]::new()
    $visited = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    $todo.Push($Id)
    while ($todo.Count -gt 0) {
        $cur = $todo.Pop()
        if (-not $visited.Add($cur)) { continue }
        $own = $bkOwnFiles[$cur]
        if ($null -eq $own) { return $null }
        foreach ($st in $own) {
            $sid = Get-Safe { [string]$st.Id }
            if (-not $sid) { $sid = [guid]::NewGuid().ToString() }   # no Id: count it, can't de-duplicate
            if (-not $set.Contains($sid)) { $set[$sid] = $st }
        }
        if ($bkChildIds.ContainsKey($cur)) { foreach ($c in $bkChildIds[$cur]) { $todo.Push($c) } }
    }
    # Leading comma: keep an empty or one-file set an array (0 files is not unreadable).
    return , @($set.Values)
}

# PointsRead of a backup: its own result if it was enumerated, else the nearest ancestor's (a
# per-machine child's points are read through its parent). Empty if none was enumerated.
function Get-BackupPointsRead {
    param([string]$Id)
    $cur = $Id
    for ($n = 0; $cur -and $n -lt 10; $n++) {
        if ($pointsReadById.ContainsKey($cur)) { return $pointsReadById[$cur] }
        $next = if ($bkById.Contains($cur)) { Get-BackupParentId $bkById[$cur] } else { $null }
        $cur = $next
    }
    return $null
}

# Retention of one backup (#37, #42): the Jobs retention columns, RetentionSource, PolicyName and
# PolicyId, from the backup's context, which describes its top-level backup (GetParentOrThis()),
# so a child takes its parent's retention and source. The values are the ones the Jobs retention
# pass already worked out ($jobById), not read again. Precedence, first match wins:
#   None       imported (BackupIsImported True): background retention never removes it, even
#              when its policy tag still names a live job. Retention empty.
#   PluginSide / PolicyByName / Unknown / (empty)
#              linked to a Get-VBRPluginJob job (#42): see Get-PluginJobRetention.
#   Job        linked: its job's values (hypervisor plug-in jobs included; empty cells follow Jobs).
#   (empty)    the job list or the imported flag couldn't be read: imported, detached and
#              orphaned can't be told apart.
#   FormerJob  detached (no job, or a JobId whose job is gone) and the job its BackupPolicyTag
#              names still exists: that job's current values. Found in the job list, else
#              through CBackupJob::Get(tag), which returns null once the job is deleted
#              (docs/vbr-sdk-notes.md "Job Settings"; 13.1.2.57, 13.2.0.193).
#   Unknown    orphaned (the tag's job is gone); no job and no tag; a hypervisor plug-in backup
#              (VmbApiPolicyTempJob) with no JobId (seen on AHV); a plug-in backup copy
#              (PluginBackupCopyPolicy) whose job isn't found. The last two never take a former
#              job, even when their tag names a live one. Retention empty.
# Mock-tested only (no lab run yet).
$backupRetentionCache = @{}

# Application policies by exact (case-sensitive) name, for the per-host plug-in job match (#42).
# A name held by more than one policy maps to $null: ambiguous, never guessed. $null as a whole
# when Get-VBRApplicationBackupJob couldn't be read (a failed match then proves nothing).
$policyLookup = @{ Built = $false; ByName = $null }
function Get-PolicyByNameLookup {
    if ($policyLookup.Built) { return $policyLookup.ByName }
    $policyLookup.Built = $true
    if (-not ($jobSources | Where-Object { $_ -like 'Get-VBRApplicationBackupJob=*' })) { return $null }
    $byName = New-Object 'System.Collections.Generic.Dictionary[string,object]' ([System.StringComparer]::Ordinal)
    foreach ($jid in @($jobObjectsById.Keys)) {
        $app = $jobObjectsById[$jid]['Get-VBRApplicationBackupJob']
        if ($null -eq $app) { continue }
        $n = Get-Safe { [string]$app.Name }
        if (-not $n) { continue }
        if ($byName.ContainsKey($n)) { $byName[$n] = $null } else { $byName[$n] = $jid }
    }
    $policyLookup.ByName = $byName
    return $byName
}

# Retention of a backup linked to a Get-VBRPluginJob job (#42; spec #27, #18 resolution). Fills $R
# (Get-BackupRetention's empty result) and returns it:
#   PluginSide    standalone plug-in job (IsStandalone True), or a per-host job whose name has no
#                 policy prefix: retention is set on the plug-in side (ask the DBA).
#   PolicyByName  per-host job (IsStandalone False) named '<policy name>\<host> <workload> backup
#                 (<repository>)': the text before the first '\' equals one application policy's
#                 name exactly (case-sensitive). That policy's Jobs values (RetentionPolicy as Days,
#                 GFSOptions), PolicyName and PolicyId (= its Jobs.JobId). No Id links the per-host
#                 job to its policy (docs/vbr-sdk-notes.md, 13.2.0.193), so this is a name match.
#   Unknown       the prefix matches no policy, or more than one: a failed match never guesses.
#   (empty)       IsStandalone or the job name couldn't be read, or the policy list couldn't be read.
# Mock-tested only (no lab run yet).
function Get-PluginJobRetention {
    param($PluginJob, $R)
    $standalone = Get-SafeBool $PluginJob 'IsStandalone'
    if ($null -eq $standalone) { return $R }
    if ($standalone) { $R.RetentionSource = 'PluginSide'; return $R }
    $name = Get-Safe { [string]$PluginJob.Name }
    if (-not $name) { return $R }
    $cut = $name.IndexOf('\')
    if ($cut -lt 0) { $R.RetentionSource = 'PluginSide'; return $R }
    $byName = Get-PolicyByNameLookup
    if ($null -eq $byName) { return $R }
    $prefix = $name.Substring(0, $cut)
    $policyId = $null
    if (-not $byName.TryGetValue($prefix, [ref]$policyId) -or -not $policyId) { $R.RetentionSource = 'Unknown'; return $R }
    $policy = $jobById[$policyId]
    foreach ($c in $jobRetentionColumns) { $R[$c] = $policy.$c }
    $R.RetentionSource = 'PolicyByName'
    $R.PolicyName = $policy.JobName
    $R.PolicyId = $policyId
    return $R
}
function Get-BackupRetention {
    param($Context)
    $r = [ordered]@{}
    foreach ($c in $jobRetentionColumns) { $r[$c] = $null }
    $r.RetentionSource = $null
    $r.PolicyName = $null
    $r.PolicyId = $null
    if ($null -eq $Context) { return $r }
    # LinkedByPolicyTag and LinkedByName backups read IsImported True, yet their job still applies
    # retention: the job's, like Linked, before the imported shortcut.
    $linkedId = if ($Context.JobLinkState -in $jobMatchedLinkStates) { $Context.MatchedJobId } else { $null }
    if (-not $linkedId) {
        if ($Context.BackupIsImported -eq $true) { $r.RetentionSource = 'None'; return $r }
        if ($Context.JobLinkState -eq 'Linked') { $linkedId = $Context.JobId }
    }
    if ($linkedId) {
        $objs = $jobObjectsById[$linkedId]
        if ($objs -and $objs.Contains('Get-VBRPluginJob')) { return (Get-PluginJobRetention $objs['Get-VBRPluginJob'] $r) }
        $job = $jobById[$linkedId]
        foreach ($c in $jobRetentionColumns) { $r[$c] = $job.$c }
        $r.RetentionSource = 'Job'
        return $r
    }
    if ($Context.JobLinkState -eq 'Unknown' -or $null -eq $Context.BackupIsImported) { return $r }
    # Spec #27: a hypervisor plug-in backup with no job Id (seen on AHV) and a plug-in backup
    # copy whose job isn't found are Unknown, whatever job their policy tag names.
    if (($Context.JobType -eq 'VmbApiPolicyTempJob' -and $Context.JobLinkState -eq 'NoJob') -or
        $Context.JobType -eq 'PluginBackupCopyPolicy') { $r.RetentionSource = 'Unknown'; return $r }
    $tag = $Context.BackupPolicyTag
    if (-not $tag) { $r.RetentionSource = 'Unknown'; return $r }
    if ($backupRetentionCache.ContainsKey($tag)) { $former = $backupRetentionCache[$tag] }
    else {
        $former = $null
        if ($jobById.ContainsKey($tag)) {
            $former = [ordered]@{}
            foreach ($c in $jobRetentionColumns) { $former[$c] = $jobById[$tag].$c }
        } else {
            $fj = Get-Safe { [Veeam.Backup.Core.CBackupJob]::Get([guid]$tag) }
            if ($null -ne $fj) {
                $fjType = Get-Safe { [string](Get-FirstProperty $fj @('JobType', 'TypeToString')) }
                $former = Get-JobRetention $fjType ([ordered]@{ 'CBackupJob.GetAll' = $fj })
            }
        }
        $backupRetentionCache[$tag] = $former
    }
    if ($null -eq $former) { $r.RetentionSource = 'Unknown'; return $r }
    foreach ($c in $jobRetentionColumns) { if ($former.Contains($c)) { $r[$c] = $former[$c] } }
    $r.RetentionSource = 'FormerJob'
    return $r
}

# Retention of a backup row: its top-level ancestor's, found by walking ParentBackupId through
# the rows ($bkById), copied unconditionally. A child's own context can read otherwise: its
# GetParentOrThis() can return the child itself, or the child can read IsImported True (lab,
# 13.2.0.193: a VmbApiPolicyTempJob child read None under an Unknown parent, an
# EpAgentManagement child FormerJob under a Job parent). Spec #27: child backups take their
# parent's retention and retention source. A backup whose parent has no row keeps its own.
$topRetentionById = @{}
function Get-TopBackupRetention {
    param([string]$Id)
    $top = $Id
    $guard = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    while ($guard.Add($top)) {
        $up = Get-BackupParentId $bkById[$top]
        if (-not $up -or -not $bkById.Contains($up)) { break }
        $top = $up
    }
    if (-not $topRetentionById.ContainsKey($top)) {
        if (-not $contextByBackupId.ContainsKey($top) -or $null -eq $contextByBackupId[$top]) { $contextByBackupId[$top] = Resolve-BackupContext $bkById[$top] }
        $topRetentionById[$top] = Get-BackupRetention $contextByBackupId[$top]
    }
    return $topRetentionById[$top]
}

# Chain format of a top-level backup (#39): ChainFormat and PerVmStateRaw, read once per parent
# and copied to its children. From GetPerVmState() for VM backup and backup copy jobs (every copy
# JobType in $jobCopyTypes): elsewhere it reads Legacy without meaning a legacy format
# (docs/vbr-sdk-notes.md, Chain Format). Hypervisor plug-in backups (Proxmox, AHV, Morpheus) are
# PerMachine by structure instead, a parent with one child backup per VM: a VmbApiPolicyTempJob
# backup whose BackupPlatform.IsVmbAPIPlatform reads True, and a backup copy whose children all
# read True (its own parent reads False, and its GetPerVmState() reads Legacy / SingleStorage like
# an agent backup's). 13.1.2.57 and 13.2.0.193. VmbApiPolicyTempJob also covers public cloud
# (Azure IaaS), which reads False: it stays empty, as does a platform that can't be read.
$chainFormatJobTypes = @('PerVmParentBackup', 'Backup') + $jobCopyTypes
$chainFormatByParentId = @{}
function Get-BackupChainFormat {
    param($Parent, [string]$JobType)
    $none = [pscustomobject]@{ ChainFormat = $null; PerVmStateRaw = $null }
    if ($null -eq $Parent) { return $none }
    $isVmbApi = $JobType -eq 'VmbApiPolicyTempJob'
    if (-not $isVmbApi -and $chainFormatJobTypes -notcontains $JobType) { return $none }
    $key = Get-Safe { [string]$Parent.Id }
    if ($key -and $chainFormatByParentId.ContainsKey($key)) { return $chainFormatByParentId[$key] }

    $pluginChain = $false
    if ($isVmbApi) { $pluginChain = (Get-VmbApiPlatformFlag $Parent) -eq $true }
    elseif ($jobCopyTypes -contains $JobType) {
        # Children from both child calls, plus every collected backup whose parent is this one:
        # a linked SimpleBackupCopyPolicy's workers were reached by neither call (13.1.2.57).
        $kidMap = Get-ChildBackupMap $Parent
        if ($key -and $bkChildIds.ContainsKey($key)) {
            foreach ($bid in $bkChildIds[$key]) {
                if (-not $kidMap.Contains($bid) -and $bid -ne $key) { $kidMap[$bid] = $bkById[$bid] }
            }
        }
        $kids = @($kidMap.Values)
        $pluginChain = $kids.Count -gt 0 -and @($kids | Where-Object { (Get-VmbApiPlatformFlag $_) -ne $true }).Count -eq 0
    }
    if ($isVmbApi -and -not $pluginChain) {
        if ($key) { $chainFormatByParentId[$key] = $none }
        return $none
    }

    # GetPerVmState(): PerVmState reads e.g. 'TruePerVm (JobLvl backup and all child is TruePerVm)'
    # or 'Legacy (JobLvl backup is not TruePerVm container)'; a Legacy state also has SplitState,
    # e.g. 'SingleStorage (SplitState by actual backup)' (12.3.2.3617, 13.2.0.193).
    $pvs = Get-Safe { $Parent.GetPerVmState() }
    $perVm = if ($null -ne $pvs) { Get-Safe { [string]$pvs.PerVmState } } else { $null }
    $split = if ($null -ne $pvs) { Get-Safe { [string]$pvs.SplitState } } else { $null }
    $stateRead = [bool]$perVm
    $raw = (@($perVm, $split) | Where-Object { $_ }) -join '; '
    if (-not $raw) { $raw = $null }
    $perVmToken = if ($perVm -match '^\s*(\w+)') { $Matches[1] } else { $null }
    $splitToken = if ($split -match '^\s*(\w+)') { $Matches[1] } else { $null }
    # Mixed is checked first: every state seen reads TruePerVm or Legacy, so it would never be
    # reached after them. An unreadable check counts as not mixed. (Mixed not yet seen in a lab.)
    $mixed = Get-Safe { [bool]$Parent.IsMixedSplitVmSingleStorageBackup() }

    $format = $null
    if ($pluginChain) { $format = 'PerMachine' }
    elseif ($mixed -eq $true) { $format = 'Mixed' }
    elseif ($stateRead) {
        if ($perVmToken -eq 'TruePerVm') { $format = 'PerMachine' }
        elseif ($perVmToken -eq 'Legacy' -and $splitToken -eq 'SingleStorage') { $format = 'SingleFile' }
        # Provisional until a format 2 chain is seen in a lab (#22). Legacy with no SplitState
        # stays empty, and so does SplitState Undefined: VBR reads it on an empty, jobless copy
        # backup with no files to judge by (13.2.0.193), so the format can't be told.
        elseif ($perVmToken -eq 'Legacy' -and $splitToken -and $splitToken -ne 'Undefined') { $format = 'PerMachineSingleMetadata' }
    }
    # State unreadable: IsTruePerVmContainer is True only on the parent of a per-machine chain
    # (13.1.2.57, 13.2.0.193).
    elseif ((Get-Safe { $Parent.IsTruePerVmContainer }) -eq $true) { $format = 'PerMachine' }

    $result = [pscustomobject]@{ ChainFormat = $format; PerVmStateRaw = $raw }
    if ($key) { $chainFormatByParentId[$key] = $result }
    return $result
}

$backupRows = [System.Collections.Generic.List[object]]::new()
# Header for a header-only file, in the same order as the blocks in the row below.
$backupHeader = @(
    # #36 identity and parent link
    'VbrServer', 'JobName', 'JobType', 'JobTypeName', 'JobId', 'JobLinkState', 'JobExists', 'JobEnabled', 'BackupIsImported',
    'BackupPolicyTag', 'PolicyTagJobName', 'BackupName', 'BackupId', 'RepositoryName', 'RepositoryIsSobr',
    'ParentBackupId', 'ParentJobName', 'ParentJobId', 'PointsRead') +
    # #37 retention: $jobRetentionColumns, then RetentionSource
    $jobRetentionColumns + @('RetentionSource',
    # #42 application policy matched by name
    'PolicyName', 'PolicyId',
    # #36 storage summary
    'StorageFileCount', 'BackupSizeBytes', 'FullFileCount', 'OldestFileTime', 'NewestFileTime',
    # #38 encryption rollup
    'EncryptionRollup', 'EncryptedFileCount',
    # #39 chain format
    'ChainFormat', 'PerVmStateRaw',
    # #41 workload count
    'WorkloadCount',
    # The row's own backup's job (last block): JobId describes the top-level backup's job
    'OwnJobId',
    # The parent job of a hidden worker job (OwnJobId not in Jobs_*.csv)
    'OwnParentJobId',
    # The job a public cloud backup was matched to (JobLinkState LinkedByPolicyTag or LinkedByName)
    'LinkedJobId'
)
# OwnJobId -> its job's ParentJobId ($null when unreadable), read once per Id (OwnParentJobId).
$ownParentJobIdCache = @{}
# OwnJobId -> the hidden job CBackupJob.Get returned for it ($null when it returned nothing or
# threw), from the same read, so the probe's hidden jobs section doesn't read each one again.
$hiddenJobById = @{}
foreach ($bkId in @($bkById.Keys)) {
    $bk = $bkById[$bkId]
    if (-not $contextByBackupId.ContainsKey($bkId) -or $null -eq $contextByBackupId[$bkId]) { $contextByBackupId[$bkId] = Resolve-BackupContext $bk }
    $bkCtx = $contextByBackupId[$bkId]
    $bkParentId = Get-BackupParentId $bk
    $bkParentCtx = $null
    if ($bkParentId) {
        $bkParent = if ($bkById.Contains($bkParentId)) { $bkById[$bkParentId] } else { Get-Safe { $bk.GetParentOrThis() } }
        if ($bkParent -and (Get-Safe { [string]$bkParent.Id }) -eq $bkParentId) { $bkParentCtx = Resolve-BackupContext $bkParent }
    }

    $bkRow = [ordered]@{}

    # ---- #36 identity and parent link. Same names and meaning as in RestorePoints: the job
    # columns describe the top-level backup's job (GetParentOrThis()), so a child reads its
    # parent's job. BackupName and BackupId are the row's own backup, so RestorePoints.PointBackupId
    # joins here (RestorePoints.BackupId is the parent).
    $bkRow.VbrServer        = $serverName
    $bkRow.JobName          = $bkCtx.JobName
    $bkRow.JobType          = $bkCtx.JobType
    # Spec #27: the console's job type label of the top-level backup, as in RestorePoints.
    $bkRow.JobTypeName      = $bkCtx.JobTypeName
    $bkRow.JobId            = $bkCtx.JobId
    $bkRow.JobLinkState     = $bkCtx.JobLinkState
    $bkRow.JobExists        = $bkCtx.JobExists
    $bkRow.JobEnabled       = $bkCtx.JobEnabled
    $bkRow.BackupIsImported = $bkCtx.BackupIsImported
    $bkRow.BackupPolicyTag  = $bkCtx.BackupPolicyTag
    $bkRow.PolicyTagJobName = $bkCtx.PolicyTagJobName
    $bkRow.BackupName       = Get-Safe { [string]$bk.Name }
    $bkRow.BackupId         = $bkId
    $bkRow.RepositoryName   = $bkCtx.RepoName
    $bkRow.RepositoryIsSobr = [bool]$bkCtx.IsSobr
    # The parent backup's Id (CBackup.ParentBackupId; equals the parent's Id, 13.1.2.57 and
    # 13.2.0.193). Empty on a top-level backup: filter to empty to total without double counting.
    $bkRow.ParentBackupId   = $bkParentId
    # The parent backup's job, resolved like JobName/JobId. Empty on a top-level backup.
    $bkRow.ParentJobName    = if ($bkParentCtx) { $bkParentCtx.JobName } else { $null }
    $bkRow.ParentJobId      = if ($bkParentCtx) { $bkParentCtx.JobId } else { $null }
    # Yes = restore points read (possibly none), Error = Get-VBRRestorePoint threw. A backup whose
    # points came back while another backup was read reads Yes, and so does its GetParentOrThis();
    # a child not enumerated itself takes its parent's value. Mock-tested only (no lab run yet).
    $bkRow.PointsRead       = Get-BackupPointsRead $bkId

    # ---- #37 retention: the Jobs retention columns (same names and meaning) and RetentionSource
    # (Job, FormerJob, PolicyByName, PluginSide, None, Unknown; see Get-BackupRetention), then
    # #42 PolicyName and PolicyId (filled only on PolicyByName). Flows down: a child reads its
    # top-level ancestor's values (Get-TopBackupRetention).
    $bkRet = Get-TopBackupRetention $bkId
    foreach ($c in $bkRet.Keys) { $bkRow[$c] = $bkRet[$c] }

    # ---- #36 storage summary: files under this backup (its own and its children's), each once
    # on storage Id. Empty when any of the files couldn't be listed, and a size or flag is empty
    # when it couldn't be read on every file. Mock-tested only (no lab run yet).
    $bkFiles = Get-BackupFileSet $bkId
    $bkCount = $null; $bkSize = $null; $bkFull = $null; $bkOldest = $null; $bkNewest = $null
    if ($null -ne $bkFiles) {
        $bkCount = $bkFiles.Count
        $bkSize = [int64]0; $bkFull = 0
        foreach ($st in $bkFiles) {
            # Stats.BackupSize is the size of the file (docs/vbr-sdk-notes.md, Sizes).
            # A getter that fails can read $null rather than throw: cast only a value, so an
            # unreadable size empties the total instead of adding 0.
            $sz = Get-Safe { ConvertTo-NullableInt64 $st.Stats.BackupSize }
            if ($null -eq $sz -or $null -eq $bkSize) { $bkSize = $null } else { $bkSize += $sz }
            # CStorage.IsFull: True on .vbk, False on .vib (13.1.2.57) and on plug-in .vab files
            # (13.2.0.193), so plug-in backups can read 0 here.
            $fl = Get-Safe { $st.IsFull }
            if ($null -eq $fl -or $null -eq $bkFull) { $bkFull = $null } elseif ([bool]$fl) { $bkFull++ }
            # Same derivation as RestorePoints.StorageCreationUtc; this format sorts as text.
            $t = ConvertTo-UtcString (Get-Safe { $st.CreationTime })
            if ($t) {
                if (-not $bkOldest -or [string]::CompareOrdinal($t, $bkOldest) -lt 0) { $bkOldest = $t }
                if (-not $bkNewest -or [string]::CompareOrdinal($t, $bkNewest) -gt 0) { $bkNewest = $t }
            }
        }
    }
    $bkRow.StorageFileCount = $bkCount
    $bkRow.BackupSizeBytes  = $bkSize
    $bkRow.FullFileCount    = $bkFull
    $bkRow.OldestFileTime   = $bkOldest
    $bkRow.NewestFileTime   = $bkNewest

    # ---- #38 encryption rollup: the same files, each once, from each file's own
    # CStorage.IsEncrypted. Not CBackup.EncryptionState, which reads Decrypted for a partly and a
    # fully encrypted backup alike (12.3.2.3617), nor IsExistsNonEncryptedObject(). The per-file
    # flag is lab-verified on 13.1.2.57 and 13.2.0.193; the rollup itself is mock-tested only.
    # EncryptionRollup: None, Partial (Partial under an encrypted job = encryption switched on
    # partway) or All. Both cells empty when the files or any file's flag couldn't be read;
    # EncryptedFileCount 0 and EncryptionRollup empty when there are no files.
    $bkEncCount = $null; $bkEncRollup = $null
    if ($null -ne $bkFiles) {
        $bkEncCount = 0
        foreach ($st in $bkFiles) {
            $enc = Get-SafeBool $st 'IsEncrypted'
            if ($null -eq $enc) { $bkEncCount = $null; break }
            if ($enc) { $bkEncCount++ }
        }
        if ($null -ne $bkEncCount -and $bkFiles.Count -gt 0) {
            $bkEncRollup = if ($bkEncCount -eq 0) { 'None' } elseif ($bkEncCount -eq $bkFiles.Count) { 'All' } else { 'Partial' }
        }
    }
    $bkRow.EncryptionRollup   = $bkEncRollup
    $bkRow.EncryptedFileCount = $bkEncCount

    # ---- #39 chain format, read on the top-level backup (the one JobType names) and copied to
    # its children. PerMachine / PerMachineSingleMetadata (provisional) / SingleFile / Mixed;
    # empty when it doesn't apply or can't be mapped. PerVmStateRaw is the SDK's text
    # ('<PerVmState>; <SplitState>'), for diagnosis. Mock-tested only (no lab run yet).
    $bkTop = if ($bkParentId) { $bkParent } else { $bk }
    if ($null -ne $bkTop -and (Get-Safe { [string]$bkTop.Id }) -ne $bkCtx.BackupId) { $bkTop = $null }
    $bkChain = Get-BackupChainFormat $bkTop $bkCtx.JobType
    $bkRow.ChainFormat      = $bkChain.ChainFormat
    $bkRow.PerVmStateRaw    = $bkChain.PerVmStateRaw

    # ---- #41 workload count: how many workloads the backup holds. Always empty for now: no
    # source is confirmed yet (CBackup.VmCount, or distinct ObjectIds of its points; #22). The
    # column stays because columns are a contract.
    $bkRow.WorkloadCount    = $null
    # This backup's own JobId, where JobId is the top-level backup's job: a per-VM child backup and a
    # copy worker carry their own job's Id (13.1.2.57), so every Jobs_*.csv row joins to its backups.
    # Empty for all zeros.
    $ownJob = Get-Safe { [string]$bk.JobId }
    $bkRow.OwnJobId         = if ($ownJob -and $ownJob -ne [string][guid]::Empty) { $ownJob } else { $null }
    # A backup copy's per-VM child carries the Id of a hidden per-VM worker job (JobType
    # SimpleBackupCopyWorker, IsChildWorkerJob True) that CBackupJob.GetAll leaves out of Jobs_*.csv;
    # a per-machine agent child's hidden job (IsChildWorkerJob False) has the listed agent policy job
    # as ParentJobId the same way (13.1.2.57);
    # CBackupJob.Get(Id) returns it, and its ParentJobId is the listed SimpleBackupCopyParentWorker
    # job (13.1.2.57). OwnParentJobId is that ParentJobId, so the ParentWorker job joins to its
    # backups. Empty when OwnJobId is empty or already a listed job, when Get or ParentJobId
    # can't be read, and when ParentJobId names no listed job (all zeros included).
    $bkRow.OwnParentJobId   = $null
    if ($bkRow.OwnJobId -and -not $jobById.ContainsKey($bkRow.OwnJobId)) {
        if (-not $ownParentJobIdCache.ContainsKey($bkRow.OwnJobId)) {
            $ownWorker = Get-Safe { [Veeam.Backup.Core.CBackupJob]::Get([guid]$bkRow.OwnJobId) }
            $hiddenJobById[$bkRow.OwnJobId] = $ownWorker
            $ownParent = if ($null -ne $ownWorker) { Get-Safe { $v = $ownWorker.ParentJobId; if ($null -ne $v) { [string]$v } else { $null } } } else { $null }
            # Only a listed job: a ParentJobId that names no Jobs_*.csv row joins nothing.
            $ownParentJobIdCache[$bkRow.OwnJobId] = if ($ownParent -and $jobById.ContainsKey($ownParent)) { $ownParent } else { $null }
        }
        $bkRow.OwnParentJobId = $ownParentJobIdCache[$bkRow.OwnJobId]
    }
    # A public cloud backup carries no job Id (JobId all zeros); LinkedJobId is the listed job it
    # was matched to by policy tag or name, so that job joins to its backups. Empty otherwise.
    $bkRow.LinkedJobId = if ($bkCtx -and $bkCtx.JobLinkState -in $jobMatchedLinkStates) { $bkCtx.MatchedJobId } else { $null }

    $backupRows.Add([pscustomobject]$bkRow)
}

# ---- #53 NAS backups (spec #51): file share and object storage backups. Get-VBRBackup lists none
# of them and the restore point sweep returns none of their points; Get-VBRUnstructuredBackup lists
# them and Get-VBRUnstructuredBackupRestorePoint with no parameter returns every point (13.1.2.57,
# 13.2.0.193; docs/vbr-sdk-notes.md "NAS Backups"). One parent row per backup and one child row
# per share or bucket, which means one per CNasBackup. Both are read once here.
$nasBackupList = @()
try { $nasBackupList = @(Get-VBRUnstructuredBackup -WarningAction SilentlyContinue | Where-Object { $null -ne $_ }) }
catch { Write-Log "NAS backups could not be listed (Get-VBRUnstructuredBackup): $($_.Exception.Message)" 'WARNING' }
# Points by lowercase backup Id, then by lowercase share Id (ServerId), in the order listed. A copy
# protects the same share as its source, so shares are grouped inside one backup only.
$nasPointsByBackup = @{}
$nasPointsRead = $true
if ($nasBackupList.Count -gt 0) {
    $nasAllPoints = @()
    try { $nasAllPoints = @(Get-VBRUnstructuredBackupRestorePoint -WarningAction SilentlyContinue | Where-Object { $null -ne $_ }) }
    catch {
        $nasPointsRead = $false
        Write-Log "NAS restore points could not be listed (Get-VBRUnstructuredBackupRestorePoint): $($_.Exception.Message)" 'WARNING'
    }
    $nasPointsSkipped = 0
    foreach ($np in $nasAllPoints) {
        $npBackup = Get-Safe { ([string]$np.BackupId).ToLowerInvariant() }
        $npShare  = Get-Safe { ([string]$np.ServerId).ToLowerInvariant() }
        # A point must name its backup and share to be placed; every point seen did (13.1.2.57,
        # 13.2.0.193), so this guard is (inferred).
        if (-not $npBackup -or -not $npShare) { $nasPointsSkipped++; continue }
        if (-not $nasPointsByBackup.ContainsKey($npBackup)) { $nasPointsByBackup[$npBackup] = [ordered]@{} }
        if (-not $nasPointsByBackup[$npBackup].Contains($npShare)) { $nasPointsByBackup[$npBackup][$npShare] = [System.Collections.Generic.List[object]]::new() }
        $nasPointsByBackup[$npBackup][$npShare].Add($np)
    }
    if ($nasPointsSkipped -gt 0) { Write-Log "$nasPointsSkipped NAS restore points name no backup or share Id and were left out." 'WARNING' }
}

# The repository a NAS job writes to, as an Id that names a repository, else $null. A NAS copy job
# (NasBackupCopy): CBackupJob.TargetRepositoryId (13.2.0.193) first; no mock job is a linked NAS
# copy, so that path is lab-verified only. Then the Jobs row's TargetRepositoryId: a NasBackup
# job's Get-VBRUnstructuredBackupJob ShortTermBackupRepository, else its Info.TargetRepositoryId.
function Get-NasJobRepositoryId {
    param([string]$JobId)
    if (-not $JobId -or -not $jobById.ContainsKey($JobId)) { return $null }
    $candidates = @($jobById[$JobId].TargetRepositoryId)
    if ($jobById[$JobId].JobType -eq 'NasBackupCopy') {
        $tree = Get-JobOptionTree $jobObjectsById[$JobId]
        $copyId = Get-Safe { $v = $tree.TargetRepositoryId; if ($null -ne $v) { ([string]$v).ToLowerInvariant() } else { $null } }
        $candidates = @($copyId) + $candidates
    }
    foreach ($id in $candidates) { if ($id -and (Resolve-RepositoryById $id)) { return $id } }
    return $null
}

# The repository that holds a share's data: of the repositories its short-term part's term extents
# name (ExtentId), the first where GetSizeByRepository reads above 0. It found an orphaned copy's
# repository and matched the console's Backup Size there (13.2.0.193); as a rule it is (inferred).
# Not the extent's DataSize: read on the extent it came back empty, and on its Info a copy's read a
# few KB against over a GB stored (13.2.0.193).
# A metadata cache extent holds nothing of the share's data and reads 0.
function Get-NasExtentRepositoryId {
    param($NasBackup)
    $st = Get-Safe { $NasBackup.GetNasBackupShortTerm() }
    if ($null -eq $st) { return $null }
    foreach ($ext in @(Get-Safe { $st.GetNasBackupTermExtentInfo() })) {
        if ($null -eq $ext) { continue }
        $id = Get-Safe { ([string]$ext.ExtentId).ToLowerInvariant() }
        if (-not $id -or $id -eq [string][guid]::Empty -or -not (Resolve-RepositoryById $id)) { continue }
        $bytes = Get-Safe { ConvertTo-NullableInt64 $NasBackup.GetSizeByRepository([guid]$id) }
        if ($bytes -gt 0) { return $id }
    }
    return $null
}

# NasStorage_*.csv (#54, spec #51): one row per share and repository, with every role the
# repository has for that share, in this order and joined with ';':
#   Target    the repository the backup's row names (job target, else the extent holding data).
#             A job target on a scale-out repository is the SOBR's Id while its extents name the
#             extents' Ids, so that share would get a SOBR row and an extent row (inferred: no lab
#             has had a NAS backup on a SOBR; GetSizeByRepository on a SOBR Id is unknown).
#   LongTerm  Get-VBRUnstructuredBackupJob .LongTermBackupRepository.Id of a linked NAS job: it
#             held as much as the short-term repository while the backup had no long-term part
#             (13.2.0.193)
#   Cache     CNasBackup.FindCacheRepositoryId(): metadata, e.g. of a backup straight to Vault
#             Archive (13.2.0.193)
#   Extent    named by a short-term term extent (CNasBackupTermExtentInfo.ExtentId)
# One row per repository, not per role: the cache repository was the target for most backups on
# 13.2.0.193, so a row per role would list the same bytes twice.
#   VbrServer, BackupId, ShareBackupId, ShareName  as the parent and child Backups rows.
#   RepositoryName, RepositoryId  the Id the role names and that repository's own name (an extent's,
#                        not its SOBR's); the Id joins to Repositories_*.csv Id.
#   Bytes                CNasBackup.GetSizeByRepository(RepositoryId): the console's Backup Size on
#                        the backup's repository (13.2.0.193); empty when it throws.
#   ExtentDataSizeBytes  CNasBackupTermExtentInfo.Info.DataSize of the extent naming the
#                        repository (on the extent itself it read empty, 13.2.0.193); empty when
#                        no extent names it.
# Target and LongTerm always get a row, even at 0 bytes, so a configured but empty long-term
# repository shows; Cache and Extent only when Bytes is above 0. GetSizeByRepository read 0 on a
# repository that holds nothing of the share, and a cache extent with no data read DataSize 0 and
# ContainsData False (13.2.0.193). An unreadable size is logged, and a Cache or Extent repository whose size can't be
# read gets no row, as spec #51 says ("holds data (Bytes above 0)"). A share whose CNasBackup
# lookup threw gets no rows.
$nasStorageHeader = @('VbrServer', 'BackupId', 'ShareBackupId', 'ShareName', 'RepositoryName', 'RepositoryId', 'Role', 'Bytes', 'ExtentDataSizeBytes')
$nasStorageRows = [System.Collections.Generic.List[object]]::new()
$nasRoleOrder = @('Target', 'LongTerm', 'Cache', 'Extent')
function Add-NasStorageRows {
    param($Share, [string]$BackupId, [string]$BackupLabel, [string]$TargetId, [string]$LongTermId)
    $cb = $Share.NasBackup
    # Lowercase repository Id -> { Roles; ExtentDataSize }, in the order first named.
    $repos = [ordered]@{}
    $addRole = {
        param([string]$Id, [string]$Role)
        if (-not $Id -or $Id -eq [string][guid]::Empty) { return }
        $k = $Id.ToLowerInvariant()
        if (-not $repos.Contains($k)) { $repos[$k] = @{ Roles = [System.Collections.Generic.List[string]]::new(); ExtentDataSize = $null } }
        if (-not $repos[$k].Roles.Contains($Role)) { $repos[$k].Roles.Add($Role) }
    }
    & $addRole $TargetId 'Target'
    & $addRole $LongTermId 'LongTerm'
    & $addRole (Get-Safe { $v = $cb.FindCacheRepositoryId(); if ($null -ne $v) { [string]$v } else { $null } }) 'Cache'
    $st = Get-Safe { $cb.GetNasBackupShortTerm() }
    if ($null -ne $st) {
        foreach ($ext in @(Get-Safe { $st.GetNasBackupTermExtentInfo() })) {
            if ($null -eq $ext) { continue }
            $eid = Get-Safe { $v = $ext.ExtentId; if ($null -ne $v) { ([string]$v).ToLowerInvariant() } else { $null } }
            if (-not $eid -or $eid -eq [string][guid]::Empty) { continue }
            & $addRole $eid 'Extent'
            $eds = Get-Safe { ConvertTo-NullableInt64 $ext.Info.DataSize }
            if ($null -ne $eds) { $repos[$eid].ExtentDataSize = $(if ($null -eq $repos[$eid].ExtentDataSize) { $eds } else { $repos[$eid].ExtentDataSize + $eds }) }
        }
    }
    foreach ($rid in @($repos.Keys)) {
        $roles = $repos[$rid].Roles
        $bytes = $null
        try { $bytes = ConvertTo-NullableInt64 $cb.GetSizeByRepository([guid]$rid) }
        catch { Write-Log "NAS backup $BackupLabel`: share '$($Share.ShareName)' [$($Share.ShareId)]: size on repository [$rid] could not be read: $($_.Exception.Message)" 'WARNING' }
        $fromJob = $roles.Contains('Target') -or $roles.Contains('LongTerm')
        if (-not $fromJob -and -not ($bytes -gt 0)) { continue }
        # Adds a Repositories row for a repository no cmdlet lists, so RepositoryId joins.
        $info = Resolve-RepositoryById $rid
        $nasStorageRows.Add([pscustomobject][ordered]@{
            VbrServer           = $serverName
            BackupId            = $BackupId
            ShareBackupId       = $Share.ShareBackupId
            ShareName           = $Share.ShareName
            RepositoryName      = $(if ($info) { $info.Name } else { $null })
            RepositoryId        = $rid
            Role                = (@($nasRoleOrder | Where-Object { $roles.Contains($_) }) -join ';')
            Bytes               = $bytes
            ExtentDataSizeBytes = $repos[$rid].ExtentDataSize
        })
    }
}

# RestorePoints_*.csv rows for a share's points (#55, spec #51), added to $rows:
#   BackupId, BackupName, job, repository and JobTypeName columns  the parent NAS backup's row.
#   PointBackupId           the share's child row BackupId (its share Id when its lookup threw).
#   RestorePointId, WorkloadName, ObjectId, PointType  the cmdlet point's Id, ServerName, ServerId, Type.
#   CreationTimeLocal       the cmdlet point's CreationTime (VBR server local).
#   CreationTimeUtc, GfsPeriod, ImmutableTillUtc, IsImmutable, IsConsistent, SourceSizeBytes
#                           CNasBackupPoint.Info (CreationTimeUtc, ..., ProtectedSize). The cmdlet
#                           point has no UTC time, and converting its local time on the collector
#                           machine would use the wrong clock when that machine is remote.
#   IsEncrypted             the NAS backup's IsEncrypted.
# The CNasBackupPoint objects come from one CNasBackup.GetNasPoints() call per share, joined to the
# cmdlet's points on Id; never one call per point, since chains run to thousands. On 13.2.0.193
# GetNasPoints() returned every point and each joined on Id, and Info.CreationTimeUtc read Kind Utc;
# its cost on a chain of thousands is TBC. A point the bulk read misses, or a share whose
# lookup threw, keeps those columns empty. A NAS point has no file and no size of its own, so the
# storage, size, ratio and tier columns stay empty.
# -Sample: the probe file's NAS sample on this share, which keeps its point's CNasBackupPoint.
function Add-NasPointRows {
    param($Share, [System.Collections.IDictionary]$ParentRow, $IsEncrypted, [string]$BackupLabel, [hashtable]$Sample)
    $infoById = @{}
    if ($null -ne $Share.NasBackup) {
        try {
            foreach ($cp in @($Share.NasBackup.GetNasPoints())) {
                $cpId = Get-Safe { ([string]$cp.Id).ToLowerInvariant() }
                if ($cpId) { $infoById[$cpId] = Get-Safe { $cp.Info } }
                if ($null -ne $Sample -and $cpId -and $cpId -eq $Sample.PointId) { $Sample.CPoint = $cp }
            }
        } catch { Write-Log "NAS backup $BackupLabel`: share '$($Share.ShareName)' [$($Share.ShareId)]: its points' details could not be read (GetNasPoints): $($_.Exception.Message)" 'WARNING' }
    }
    foreach ($np in $Share.Points) {
        $npId = Get-Safe { ([string]$np.Id).ToLowerInvariant() }
        $info = if ($npId -and $infoById.ContainsKey($npId)) { $infoById[$npId] } else { $null }
        $r = [ordered]@{}
        foreach ($c in $rpHeader) { $r[$c] = $null }
        foreach ($c in @('VbrServer', 'JobName', 'JobType', 'JobId', 'JobLinkState', 'JobExists', 'JobEnabled', 'BackupIsImported',
                'BackupPolicyTag', 'PolicyTagJobName', 'BackupName', 'BackupId', 'RepositoryName', 'RepositoryIsSobr', 'JobTypeName')) {
            $r[$c] = $ParentRow[$c]
        }
        $r.PointBackupId     = $Share.ShareBackupId
        $r.WorkloadName      = $Share.ShareName
        $r.ObjectId          = $Share.ShareId
        $r.RestorePointId    = $npId
        $r.CreationTimeLocal = Get-Safe { ([datetime]$np.CreationTime).ToString('yyyy-MM-ddTHH:mm:ss') }
        $r.PointType         = Get-Safe { $v = $np.Type; if ($null -ne $v) { [string]$v } else { $null } }
        $r.IsEncrypted       = $IsEncrypted
        if ($null -ne $info) {
            $r.CreationTimeUtc  = ConvertTo-UtcString (ConvertFrom-UtcField (Get-Safe { $info.CreationTimeUtc }))
            $r.GfsPeriod        = Get-Safe { $v = $info.GfsPeriod; if ($null -ne $v) { [string]$v } else { $null } }
            $immutableTill      = ConvertFrom-UtcField (Get-Safe { $info.ImmutableTillUtc })
            $r.ImmutableTillUtc = ConvertTo-UtcString $immutableTill
            $r.IsImmutable      = ($null -ne $immutableTill) -and $immutableTill -gt [datetime]::UtcNow
            $r.IsConsistent     = Get-Safe { ConvertTo-NullableBool $info.IsConsistent }
            $r.SourceSizeBytes  = Get-Safe { ConvertTo-NullableInt64 $info.ProtectedSize }
        }
        $rows.Add([pscustomobject]$r)
    }
}

$nasShareCount = 0
$rpRowsBeforeNas = $rows.Count
$nasSamples = [ordered]@{}   # JobType|JobLinkState -> a NAS backup and one share, dumped to the probe file
foreach ($nb in $nasBackupList) {
    $nbId = Get-Safe { ([string]$nb.Id).ToLowerInvariant() }
    $nbName = Get-Safe { $n = $nb.Name; if ($n) { [string]$n } else { $null } }
    if (-not $nbId) { Write-Log "A NAS backup without an Id was skipped ('$nbName')." 'WARNING'; continue }
    # -BackupName applies to the NAS backup's name; its share rows follow it.
    if ($BackupName -and @($BackupName | Where-Object { $nbName -like $_ }).Count -eq 0) { continue }
    # Get-VBRBackup lists no NAS backup (13.1.2.57, 13.2.0.193); should one ever be listed, it keeps
    # that row (inferred: a guard against a duplicate row, no lab has shown the case).
    if ($bkById.Contains($nbId)) { continue }

    # Job columns, looked up as Resolve-BackupContext does: NoJob for an all-zero JobId (an orphaned
    # NAS copy, 13.2.0.193), JobNotFound when no job has the Id, Unknown when the job list didn't load.
    $nbJobId = Get-Safe { [string]$nb.JobId }
    $nbHasJob = $nbJobId -and $nbJobId -ne [string][guid]::Empty
    $nbJob = if ($nbHasJob -and $jobById.ContainsKey($nbJobId)) { $jobById[$nbJobId] } else { $null }
    $nbLink = if (-not $nbHasJob) { 'NoJob' } elseif ($nbJob) { 'Linked' } elseif (-not $jobListLoaded) { 'Unknown' } else { 'JobNotFound' }

    # Repository: the job's target, else the extent holding data (inferred), else empty along with
    # every size. An extent of a scale-out repository reads as its SOBR (inferred: no lab has had a
    # NAS backup on a SOBR); sizes are still asked of the repository Id found.
    $nbShares = if ($nasPointsByBackup.ContainsKey($nbId)) { $nasPointsByBackup[$nbId] } else { [ordered]@{} }
    $shareList = [System.Collections.Generic.List[object]]::new()
    foreach ($shareId in @($nbShares.Keys)) {
        $pts = $nbShares[$shareId]
        $shareName = Get-Safe { $v = $pts[0].ServerName; if ($v) { [string]$v } else { $null } }
        # One GetByNasPointId call per share, with any of its point Ids.
        $cb = $null; $cbError = $null
        try { $cb = [Veeam.Backup.Core.CNasBackup]::GetByNasPointId([guid][string]$pts[0].Id) } catch { $cbError = $_.Exception.Message }
        $cbId = if ($null -ne $cb) { Get-Safe { ([string]$cb.Id).ToLowerInvariant() } } else { $null }
        if (-not $cbId) {
            if (-not $cbError) { $cbError = 'GetByNasPointId returned nothing' }
            Write-Log "NAS backup '$nbName' [$nbId]: share '$shareName' [$shareId] could not be read; its row is keyed on the share Id and has no size: $cbError" 'WARNING'
            $cb = $null
        }
        $shareList.Add([pscustomobject]@{ ShareId = $shareId; ShareName = $shareName; ShareBackupId = $(if ($cbId) { $cbId } else { $shareId }); NasBackup = $cb; Points = $pts; SizeBytes = $null })
    }
    $nbRepoId = Get-NasJobRepositoryId $nbJobId
    if (-not $nbRepoId) {
        foreach ($sh in $shareList) {
            if ($null -eq $sh.NasBackup) { continue }
            $nbRepoId = Get-NasExtentRepositoryId $sh.NasBackup
            if ($nbRepoId) { break }
        }
    }
    $nbRepoInfo = if ($nbRepoId) { $repoById[$nbRepoId] } else { $null }
    if ($nbRepoInfo -and $nbRepoInfo.Kind -ne 'SOBR' -and $nbRepoInfo.SobrId -and $repoById.ContainsKey($nbRepoInfo.SobrId)) { $nbRepoInfo = $repoById[$nbRepoInfo.SobrId] }

    # BackupSizeBytes: each share's CNasBackup.GetSizeByRepository on that repository, the console's
    # Backup Size (verified for a backup straight to Vault Archive, 13.2.0.193). The parent's is the
    # sum, empty when any share's is unknown, as StorageFileCount is, and when the points (so the
    # shares) couldn't be read: 0 would pass for an empty backup.
    $nbSize = if ($nbRepoId -and $nasPointsRead) { [int64]0 } else { $null }
    foreach ($sh in $shareList) {
        if ($nbRepoId -and $null -ne $sh.NasBackup) {
            try { $sh.SizeBytes = ConvertTo-NullableInt64 $sh.NasBackup.GetSizeByRepository([guid]$nbRepoId) }
            catch { Write-Log "NAS backup '$nbName' [$nbId]: share '$($sh.ShareName)' [$($sh.ShareId)]: size on repository [$nbRepoId] could not be read: $($_.Exception.Message)" 'WARNING' }
        }
        if ($null -eq $sh.SizeBytes -or $null -eq $nbSize) { $nbSize = $null } else { $nbSize += $sh.SizeBytes }
    }

    $nbRow = [ordered]@{}
    foreach ($c in $backupHeader) { $nbRow[$c] = $null }
    $nbRow.VbrServer        = $serverName
    $nbRow.JobName          = if ($nbJob) { $nbJob.JobName } else { $null }
    $nbRow.JobType          = if ($nbJob) { $nbJob.JobType } else { $null }
    $nbRow.JobTypeName      = if ($nbJob) { $nbJob.JobTypeName } else { $null }
    $nbRow.JobId            = $nbJobId
    $nbRow.JobLinkState     = $nbLink
    $nbRow.JobExists        = if ($nbLink -eq 'Unknown') { $null } else { [bool]$nbJob }
    $nbRow.JobEnabled       = if ($nbJob) { $nbJob.Enabled } else { $null }
    $nbRow.BackupName       = $nbName
    $nbRow.BackupId         = $nbId
    $nbRow.RepositoryName   = if ($nbRepoInfo) { $nbRepoInfo.Name } else { $null }
    $nbRow.RepositoryIsSobr = [bool]($nbRepoInfo -and $nbRepoInfo.Kind -eq 'SOBR')
    # Yes: the points were read (one unscoped call); Error when that call threw.
    $nbRow.PointsRead       = if ($nasPointsRead) { 'Yes' } else { 'Error' }
    # Retention as Get-BackupRetention reads it for other backups: the job's when linked (the NAS
    # job's Get-VBRUnstructuredBackupJob retention, as in Jobs_*.csv); Unknown with no job, since
    # NAS backups carry no policy tag to find a former job by; empty when the job list didn't load.
    if ($nbLink -eq 'Linked') {
        foreach ($c in $jobRetentionColumns) { $nbRow[$c] = $nbJob.$c }
        $nbRow.RetentionSource = 'Job'
    } elseif ($nbLink -ne 'Unknown') { $nbRow.RetentionSource = 'Unknown' }
    $nbRow.BackupSizeBytes  = $nbSize
    $nbRow.OwnJobId         = if ($nbHasJob) { $nbJobId } else { $null }
    # Storage-file, encryption, chain format and workload columns stay empty: NAS backups have no
    # storage files.
    $backupRows.Add([pscustomobject]$nbRow)

    # A child row per share: its CNasBackup Id (or its share Id when the lookup failed), the share
    # name, the parent as ParentBackupId; job, repository and retention repeat the parent's.
    foreach ($sh in $shareList) {
        $shRow = [ordered]@{}
        foreach ($c in $backupHeader) { $shRow[$c] = $nbRow[$c] }
        $shRow.BackupName      = $sh.ShareName
        $shRow.BackupId        = $sh.ShareBackupId
        $shRow.ParentBackupId  = $nbId
        $shRow.ParentJobName   = $nbRow.JobName
        $shRow.ParentJobId     = $nbRow.JobId
        $shRow.BackupSizeBytes = $sh.SizeBytes
        $backupRows.Add([pscustomobject]$shRow)
        $nasShareCount++
    }

    # The probe file's NAS sample of this kind: the first backup with a share whose CNasBackup was
    # found, on that share and its newest point.
    $nbSample = $null
    $nbSampleKey = '{0}|{1}' -f $nbRow.JobType, $nbLink
    $nbSampleShare = @($shareList | Where-Object { $null -ne $_.NasBackup }) | Select-Object -First 1
    if ($nbSampleShare -and -not $nasSamples.Contains($nbSampleKey) -and $nasSamples.Count -lt 8) {
        $nbNewest = @($nbSampleShare.Points | Sort-Object -Property CreationTime -Descending) | Select-Object -First 1
        $nbSample = @{ Backup = $nb; BackupName = $nbName; Share = $nbSampleShare; Point = $nbNewest
            PointId = Get-Safe { ([string]$nbNewest.Id).ToLowerInvariant() }; CPoint = $null }
        $nasSamples[$nbSampleKey] = $nbSample
    }

    # NasStorage rows for each share whose CNasBackup was found. The long-term repository is the
    # linked NAS job's; an orphaned or unlinked backup has none to name.
    $nbLongTermId = $null
    if ($nbLink -eq 'Linked') {
        $nbLongTermId = Get-Safe { $v = $jobObjectsById[$nbJobId]['Get-VBRUnstructuredBackupJob'].LongTermBackupRepository.Id; if ($null -ne $v) { [string]$v } else { $null } }
    }
    foreach ($sh in $shareList) {
        if ($null -eq $sh.NasBackup) { continue }
        Add-NasStorageRows -Share $sh -BackupId $nbId -BackupLabel "'$nbName' [$nbId]" -TargetId $nbRepoId -LongTermId $nbLongTermId
    }

    # RestorePoints rows (#55): one per point, so -BackupName applies through the point's backup.
    $nbEncrypted = Get-Safe { ConvertTo-NullableBool $nb.IsEncrypted }
    foreach ($sh in $shareList) {
        $shSample = if ($null -ne $nbSample -and $nbSample.Share -eq $sh) { $nbSample } else { $null }
        Add-NasPointRows -Share $sh -ParentRow $nbRow -IsEncrypted $nbEncrypted -BackupLabel "'$nbName' [$nbId]" -Sample $shSample
    }
}
if ($nasBackupList.Count -gt 0) { Write-Log "Found $($nasBackupList.Count) NAS backups; $nasShareCount shares have rows; $($nasStorageRows.Count) NasStorage rows." }
# Written with its header even with no NAS backups, so every run has the file.
Export-InventoryCsv $nasStorageRows $outFiles.NasStorage $nasStorageHeader
Export-InventoryCsv $rows $rpCsv $rpHeader
Write-Log "Exported $($rows.Count) restore points to $rpCsv ($($rows.Count - $rpRowsBeforeNas) NAS points)"

# ---- #43 locked imported backups: imported encrypted backups still locked without their
# password. Get-VBREncryptedBackup returns only these, and Get-VBRBackup never does (13.1.2.57,
# 13.2.0.193). One row each, PointsRead Locked. It returns VBRImportedEncryptedBackup objects
# with Id, Name, Path, IsMetaV2 and SupportMasterKey (13.1.2.57, 13.2.0.193): BackupId and
# BackupName come from Id and Name (their Ids appear in no other Backups or RestorePoints row);
# Path isn't mapped. Known cells besides: BackupIsImported True (the cmdlet returns imported
# backups only) and RetentionSource None (imported, as Get-BackupRetention). Every other cell
# is empty (unknown). The -BackupName filter applies to their Name. No StorageFiles rows: there
# is no known way to list their files. The cmdlet missing or throwing adds no rows.
foreach ($lk in @(Get-Safe { Get-VBREncryptedBackup -WarningAction SilentlyContinue })) {
    if ($null -eq $lk) { continue }
    $lkName = Get-Safe { $n = $lk.Name; if ($n) { [string]$n } else { $null } }
    # -BackupName applies as to listed backups: a name that matches no pattern (or can't be read) is left out.
    if ($BackupName -and @($BackupName | Where-Object { $lkName -like $_ }).Count -eq 0) { continue }
    $lkRow = [ordered]@{}
    foreach ($c in $backupHeader) { $lkRow[$c] = $null }
    $lkRow.VbrServer        = $serverName
    $lkRow.BackupIsImported = $true
    $lkRow.BackupName       = $lkName
    $lkRow.BackupId         = Get-Safe { $v = [string]$lk.Id; if ($v -and $v -ne [string][guid]::Empty) { $v.ToLowerInvariant() } else { $null } }
    $lkRow.PointsRead       = 'Locked'
    $lkRow.RetentionSource  = 'None'
    $backupRows.Add([pscustomobject]$lkRow)
}
Export-InventoryCsv $backupRows $outFiles.Backups $backupHeader
Write-Log "Exported $($backupRows.Count) backups to $($outFiles.Backups)"
#endregion

#region StorageFiles CSV
# One row per storage file of each backup whose PointsRead isn't Yes (spec #27, ticket #41): the
# restore point level for backups whose points VBR won't list (application plug-in backups and
# plug-in backup copies), or couldn't be read. Keyed on BackupId + StorageId. Each file appears
# once, under the backup that holds it (CStorage.BackupId), even when its parent's
# GetAllStorages() lists it too. Columns reuse the RestorePoints names and derivations.
# Tape-held backups have no rows: they never enter $bkById (Test-TapeBackup).
# Mock-tested only (no lab run yet).
$sfHeader = @('VbrServer', 'BackupId', 'StorageId', 'StorageCreationUtc', 'IsFull', 'GfsPeriod',
    'OnPerformanceTier', 'OnCapacityTier', 'OnArchiveTier', 'IsEncrypted', 'IsImmutable', 'ImmutableTillUtc',
    'BackupSizeBytes', 'DataSizeBytes', 'ObjectId')
$sfPointsRead = @{}
foreach ($r in $backupRows) { $sfPointsRead[[string]$r.BackupId] = $r.PointsRead }
$sfRows = [System.Collections.Generic.List[object]]::new()
$sfSeen = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
foreach ($bkId in @($bkById.Keys)) {
    if ($sfPointsRead[$bkId] -eq 'Yes') { continue }
    $own = $bkOwnFiles[$bkId]
    if ($null -eq $own) { continue }   # files couldn't be listed (logged above)
    foreach ($st in $own) {
        $sid = Get-Safe { [string]$st.Id }
        if ($sid -and -not $sfSeen.Add($sid)) { continue }
        # The backup holding the file: its own BackupId when that is one of the backups, else
        # the backup that listed it. A file held by a backup whose points were read is skipped.
        $owner = Get-Safe { [string]$st.BackupId }
        if (-not $owner -or -not $bkById.Contains($owner)) { $owner = $bkId }
        if ($sfPointsRead[$owner] -eq 'Yes') { continue }
        $ownerCtx = $contextByBackupId[$owner]
        $capExtents = @(if ($ownerCtx) { $ownerCtx.CapExtents })

        # Tier placement and sizes as in RestorePoints (Get-StorageFileFacts).
        $facts = Get-StorageFileFacts $st $capExtents

        # The file's own lock date, CStorage.ImmutableTillUtc. Set on a locked plug-in file
        # (13.2.0.193) but empty on files whose restore points had a future lock date (13.1.2.57
        # and 13.2.0.193, VM, agent and Vault files), so no date doesn't mean no lock.
        # IsImmutable: True for a future date, False for a passed one, empty with no date (can't
        # tell). Never from CStorage.IsImmutable, which is unreliable.
        $lockTill = Get-Safe { $st.ImmutableTillUtc }
        $isImmutable = if ($null -ne $lockTill) { Get-Safe { ([datetime]$lockTill).ToUniversalTime() -gt [datetime]::UtcNow } } else { $null }

        # CStorage.ObjectId often reads all zeros (application plug-in, agent, MongoDB and backup
        # copy files, 13.2.0.193), which names no workload: empty then.
        $objectId = Get-Safe { [string]$st.ObjectId }
        if ($objectId -eq [string][guid]::Empty) { $objectId = $null }

        $sfRows.Add([pscustomobject][ordered]@{
            VbrServer          = $serverName
            BackupId           = $owner
            StorageId          = $sid
            # When this file was written (as RestorePoints.StorageCreationUtc).
            StorageCreationUtc = ConvertTo-UtcString (Get-Safe { $st.CreationTime })
            # CStorage.IsFull: plug-in .vab files read False (13.2.0.193).
            IsFull             = Get-SafeBool $st 'IsFull'
            GfsPeriod          = Get-Safe { [string]$st.GfsPeriod }
            OnPerformanceTier  = $facts.OnPerformanceTier
            OnCapacityTier     = $facts.OnCapacityTier
            OnArchiveTier      = $facts.OnArchiveTier
            # CStorage.IsEncrypted: the per-file flag (docs/vbr-sdk-notes.md, Encryption).
            IsEncrypted        = Get-SafeBool $st 'IsEncrypted'
            IsImmutable        = $isImmutable
            ImmutableTillUtc   = ConvertTo-UtcString $lockTill
            # Stats.BackupSize is the size of the file; empty, not 0, when it can't be read.
            BackupSizeBytes    = $facts.BackupSizeBytes
            DataSizeBytes      = $facts.DataSizeBytes
            ObjectId           = $objectId
        })
    }
}
Export-InventoryCsv $sfRows $outFiles.StorageFiles $sfHeader
Write-Log "Exported $($sfRows.Count) storage files to $($outFiles.StorageFiles)"
#endregion

#region Capacity/archive tier points (documented cmdlet, independent of the storage flags above)
# Get-VBRSOBRObjectStorageRestorePoint returns the copies held on capacity and archive
# extents as their own objects (own Id and BackupId). Match them to the rows above on
# ObjectId + CreationTime. This is the cross-check for archive tier placement.
$osCsv = Join-Path $OutputFolder "ObjectStorageRestorePoints_${safeServer}_$stamp.csv"
$jobNameById = @{}
foreach ($r in $rows) { if ($r.JobId -and -not $jobNameById.ContainsKey($r.JobId)) { $jobNameById[$r.JobId] = $r.JobName } }

$osBackupById = @{}
foreach ($b in @(Get-Safe { Get-VBRSOBRObjectStorageBackup -WarningAction SilentlyContinue })) {
    $bid = Get-Safe { [string]$b.Id }
    if ($bid) { $osBackupById[$bid] = $b }
}

# ObjectId|CreationTimeUtc -> main-CSV rows, used when the backup lookup above misses
# (on VBR 13.1 the point's BackupId did not resolve via Get-VBRSOBRObjectStorageBackup).
$rowsByPointKey = @{}
foreach ($r in $rows) {
    $k = '{0}|{1}' -f $r.ObjectId, $r.CreationTimeUtc
    if (-not $rowsByPointKey.ContainsKey($k)) { $rowsByPointKey[$k] = [System.Collections.Generic.List[object]]::new() }
    $rowsByPointKey[$k].Add($r)
}

$osRows = [System.Collections.Generic.List[object]]::new()
# Per tier, the point count and the first two raw points, for the probe dump: it used to read
# every point again with -CapacityTier and -ArchiveTier, which gave the same counts (13.1.2.57, 13.2.0.193).
$osPointSamples = [ordered]@{}
$osPointsError = $null
try {
    foreach ($p in @(Get-VBRSOBRObjectStorageRestorePoint -WarningAction SilentlyContinue)) {
        if ($null -eq $p) { continue }
        $tier  = if (Get-Safe { $p.IsArchive }) { 'Archive' } elseif (Get-Safe { $p.IsCapacity }) { 'Capacity' } else { 'Unknown' }
        if (-not $osPointSamples.Contains($tier)) { $osPointSamples[$tier] = @{ N = 0; Points = [System.Collections.Generic.List[object]]::new() } }
        $osPointSamples[$tier].N++
        if ($osPointSamples[$tier].Points.Count -lt 2) { $osPointSamples[$tier].Points.Add($p) }
        $bid   = Get-Safe { [string]$p.BackupId }
        $osb   = if ($bid -and $osBackupById.ContainsKey($bid)) { $osBackupById[$bid] } else { $null }
        # VBR 13.1 returns JobId = all zeros on these backups; treat that as missing.
        $jid   = Get-Safe { [string]$osb.JobId }
        if ($jid -eq [string][guid]::Empty) { $jid = $null }
        $rid   = Get-Safe { [string]$osb.RepositoryId }
        if ($rid -eq [string][guid]::Empty) { $rid = $null }
        $rinfo = if ($rid -and $repoById.ContainsKey($rid)) { $repoById[$rid] } else { $null }
        $jname = if ($jid -and $jobNameById.ContainsKey($jid)) { $jobNameById[$jid] } else { $null }
        $sobrN = if ($rinfo) { $rinfo.Sobr } else { $null }

        # Fall back to the main-CSV row for the same point on a SOBR. ObjectId + time can also
        # hit a backup copy of the point elsewhere, so prefer the SOBR row whose tier flag agrees.
        $ctUtc   = ConvertTo-UtcString (Get-Safe { $p.CreationTime })
        $matched = $null
        $pk      = '{0}|{1}' -f (Get-Safe { [string]$p.ObjectId }), $ctUtc
        if ($rowsByPointKey.ContainsKey($pk)) {
            $cands = @($rowsByPointKey[$pk] | Where-Object { $_.RepositoryIsSobr })
            if ($sobrN) { $cands = @($cands | Where-Object { $_.RepositoryName -eq $sobrN }) }
            $flag  = if ($tier -eq 'Archive') { 'OnArchiveTier' } else { 'OnCapacityTier' }
            $best  = @($cands | Where-Object { $_.$flag })
            if ($best.Count -eq 0) { $best = $cands }
            if ($best.Count -eq 1) { $matched = $best[0] }
        }
        if ($matched) {
            if (-not $jname) { $jname = $matched.JobName }
            if (-not $jid)   { $jid   = $matched.JobId }
            if (-not $sobrN) { $sobrN = $matched.RepositoryName }
        }

        $osRows.Add([pscustomobject][ordered]@{
            VbrServer       = $serverName
            Tier            = $tier
            JobName         = $jname
            JobId           = $jid
            RepositoryName  = if ($rinfo) { $rinfo.Name } else { $null }
            SobrName        = $sobrN
            MatchedRestorePointId = if ($matched) { $matched.RestorePointId } else { $null }
            RepositoryId    = $rid
            BackupId        = $bid
            WorkloadName    = Get-Safe { [string]$p.Name }
            ObjectId        = Get-Safe { [string]$p.ObjectId }
            Id              = Get-Safe { [string]$p.Id }
            CreationTimeUtc = $ctUtc
            PointType       = Get-Safe { [string]$p.Type }
            IsCorrupted     = Get-Safe { [bool]$p.IsCorrupted }
        })
    }
} catch {
    $osPointsError = $_.Exception.Message
    Write-Log "Get-VBRSOBRObjectStorageRestorePoint failed (not available in this VBR version?): $($_.Exception.Message)" 'WARNING'
}
Export-InventoryCsv $osRows $osCsv @('VbrServer', 'Tier', 'JobName', 'JobId', 'RepositoryName', 'SobrName', 'MatchedRestorePointId', 'RepositoryId', 'BackupId', 'WorkloadName', 'ObjectId', 'Id', 'CreationTimeUtc', 'PointType', 'IsCorrupted')
Write-Log ("Exported {0} capacity/archive tier points ({1} archive) to {2}" -f $osRows.Count, @($osRows | Where-Object { $_.Tier -eq 'Archive' }).Count, $osCsv)
#endregion

#region Repositories CSV
# Written last of the main files: Resolve-RepositoryById adds the repositories that only a job's
# or backup's Id reaches.
Export-InventoryCsv $repoRows $repoCsv $repoColumns
Write-Log "Mapped $($repoRows.Count) repositories/extents."
#endregion

#region Probe dump
# Raw property dumps of a few sample points, so the tier flags and timestamps can be
# checked by hand against this environment. Also lists what Veeam reports as stored
# on capacity/archive extents via the documented cmdlet, for cross-checking counts.
Write-Log 'Writing the probe dump.'
$probeStarted = Get-Date
$probe = [System.Text.StringBuilder]::new()
[void]$probe.AppendLine("VBR build: $vbrVersion")
# Spec #27: which restore point path ran, and what the tape exclusion read.
if ($rpPath -eq 'sweep') { [void]$probe.AppendLine("==== Restore point path: sweep ($($pointPairs.Count) points)") }
else { [void]$probe.AppendLine("==== Restore point path: per-backup fallback (sweep failed: $sweepError)") }
$tapeBackupText = if ($null -eq $tapeBackupList) { 'unreadable' } else { "$(@($tapeBackupList).Count) tape backups" }
[void]$probe.AppendLine("==== Tape exclusion: Get-VBRTapeBackup=$tapeBackupText, Get-VBRTapeJob=$($tapeJobIds.Count) tape jobs")
foreach ($key in $probeSamples.Keys) {
    $s = $probeSamples[$key]
    [void]$probe.AppendLine("==== Sample [Perf|Cap|Arch|JobType] = $key  (backup '$($s.Backup)')")
    [void]$probe.AppendLine('-- Restore point')
    [void]$probe.AppendLine((Get-Safe { $s.Rp | Format-ProbeDump }))
    [void]$probe.AppendLine('-- Storage')
    [void]$probe.AppendLine(($s.Storage | Format-ProbeDump))
}
# Taken from the capacity/archive read above rather than read again: its cost grows with the
# points held in object storage.
if ($osPointsError) { [void]$probe.AppendLine("==== Get-VBRSOBRObjectStorageRestorePoint failed: $osPointsError") }
foreach ($tier in @('Capacity', 'Archive') + @($osPointSamples.Keys | Where-Object { $_ -notin 'Capacity', 'Archive' })) {
    $tierSample = $osPointSamples[$tier]
    $tierCount = if ($tierSample) { $tierSample.N } else { 0 }
    [void]$probe.AppendLine("==== Get-VBRSOBRObjectStorageRestorePoint, Tier $tier : $tierCount points")
    if ($tierCount -gt 0) {
        [void]$probe.AppendLine('-- Get-VBRSOBRObjectStorageRestorePoint')
        [void]$probe.AppendLine(($tierSample.Points | Format-ProbeDump))
    }
}
# Raw backup objects, one per job type and link state: shows whether an explicit
# imported/orphaned flag exists on this build.
foreach ($key in $backupSamples.Keys) {
    [void]$probe.AppendLine("==== Backup sample [JobType|JobLinkState] = $key")
    [void]$probe.AppendLine(($backupSamples[$key] | Format-ProbeDump))
}
# One job per source, to confirm which property holds the enabled state.
foreach ($src in $jobSamples.Keys) {
    [void]$probe.AppendLine("==== Job sample from $src")
    [void]$probe.AppendLine(($jobSamples[$src] | Format-ProbeDump))
    # GFS settings on the typed objects (agent, copy and application policy jobs): the dump above
    # prints GFSOptions and its period options as type names only.
    $gfsOpts = Get-Safe { $jobSamples[$src].GFSOptions }
    if ($null -ne $gfsOpts) {
        [void]$probe.AppendLine("-- $src.GFSOptions")
        [void]$probe.AppendLine(($gfsOpts | Format-ProbeDump))
        # Each period's nested options, whatever the class names them (WeeklyOptions on an
        # application policy); its switches (WeeklyGFSEnabled) are already in the dump above.
        foreach ($gfsPart in @(Get-Safe { $gfsOpts.PSObject.Properties } | Where-Object { $_.Name -match 'Weekly|Monthly|Quarterly|Yearly' })) {
            $gfsPartValue = Get-Safe { $gfsPart.Value }
            if ($null -eq $gfsPartValue -or $gfsPartValue -is [string] -or $gfsPartValue -is [System.ValueType]) { continue }
            [void]$probe.AppendLine("-- $src.GFSOptions.$($gfsPart.Name)")
            [void]$probe.AppendLine(($gfsPartValue | Format-ProbeDump))
        }
    }
}
# Job samples (S1, #78): one raw CBackupJob per JobType (cap 25), so a Jobs row's retention, GFS,
# backup method or copy mode can be checked against what VBR returned. The dump prints nested
# objects as type names, so the option tree the columns read follows under its own headings: one
# BackupStorageOptions path (the other two hold identical values, docs/vbr-sdk-notes.md), the GFS
# policy and its periods, BackupTargetOptions raw (an Algorithm no lab has shown), Info, and on
# copy jobs ScheduleOptions.OptionsContinuous. GetOptions().GenerationPolicy is default filler.
Invoke-ProbeSection 'Job samples' {
    # Read without Get-Safe, so a GetAll() that throws fails this section rather than reading as
    # no jobs.
    $sjAll = @([Veeam.Backup.Core.CBackupJob]::GetAll() | Where-Object { $null -ne $_ })
    $sjByType = [ordered]@{}
    foreach ($sj in $sjAll) {
        $sjType = [string](Get-Safe { $sj.JobType })
        if ($sjByType.Contains($sjType) -or $sjByType.Count -ge 25) { continue }
        $sjByType[$sjType] = $sj
    }
    [void]$probe.AppendLine("==== Job samples: $($sjByType.Count) JobTypes of $($sjAll.Count) CBackupJob.GetAll() jobs (cap 25)")
    foreach ($sjType in $sjByType.Keys) {
        $sj = $sjByType[$sjType]
        [void]$probe.AppendLine("==== Job sample [JobType] = $sjType  (job '$(Get-Safe { [string]$sj.Name })', Id $(Get-Safe { [string]$sj.Id }))")
        [void]$probe.AppendLine('-- CBackupJob')
        [void]$probe.AppendLine(($sj | Format-ProbeDump))
        $sjParts = [ordered]@{
            'CBackupJob.Options.BackupStorageOptions' = { $sj.Options.BackupStorageOptions }
            'CBackupJob.Options.GfsPolicy'            = { $sj.Options.GfsPolicy }
            'CBackupJob.Options.GfsPolicy.Weekly'     = { $sj.Options.GfsPolicy.Weekly }
            'CBackupJob.Options.GfsPolicy.Monthly'    = { $sj.Options.GfsPolicy.Monthly }
            'CBackupJob.Options.GfsPolicy.Yearly'     = { $sj.Options.GfsPolicy.Yearly }
            'CBackupJob.Options.BackupTargetOptions'  = { $sj.Options.BackupTargetOptions }
            'CBackupJob.Info'                         = { $sj.Info }
        }
        if ($jobCopyTypes -contains $sjType) {
            $sjParts['CBackupJob.ScheduleOptions.OptionsContinuous'] = { $sj.ScheduleOptions.OptionsContinuous }
        }
        foreach ($sjPath in $sjParts.Keys) { $null = Write-ProbeRead $sjPath $sjParts[$sjPath] }
    }
}
# The raw objects behind the NAS rows (#57), one NAS backup per [JobType|JobLinkState], so a run
# whose NAS rows look wrong can be read without a second run: the backup, one share's newest point,
# its CNasBackup, the point's CNasBackupPoint (from the GetNasPoints() read the rows used), and the
# short-term and long-term parts. The sizes GetSizeByRepository returned are in NasStorage_*.csv.
Invoke-ProbeSection 'NAS samples' {
    [void]$probe.AppendLine("==== NAS samples: $($nasSamples.Count) of $($nasBackupList.Count) NAS backups")
    foreach ($key in $nasSamples.Keys) {
        $s = $nasSamples[$key]
        $cb = $s.Share.NasBackup
        [void]$probe.AppendLine("==== NAS sample [JobType|JobLinkState] = $key  (backup '$($s.BackupName)', share '$($s.Share.ShareName)')")
        [void]$probe.AppendLine('-- Get-VBRUnstructuredBackup')
        [void]$probe.AppendLine(($s.Backup | Format-ProbeDump))
        [void]$probe.AppendLine('-- Get-VBRUnstructuredBackupRestorePoint (newest point of the share)')
        [void]$probe.AppendLine(($s.Point | Format-ProbeDump))
        [void]$probe.AppendLine('-- CNasBackup')
        [void]$probe.AppendLine(($cb | Format-ProbeDump))
        [void]$probe.AppendLine('-- CNasBackup.Info')
        [void]$probe.AppendLine((Get-Safe { $cb.Info | Format-ProbeDump }))
        if ($null -eq $s.CPoint) { [void]$probe.AppendLine('-- CNasBackupPoint: GetNasPoints() did not return this point') }
        else {
            [void]$probe.AppendLine('-- CNasBackupPoint')
            [void]$probe.AppendLine(($s.CPoint | Format-ProbeDump))
            [void]$probe.AppendLine('-- CNasBackupPoint.Info')
            [void]$probe.AppendLine((Get-Safe { $s.CPoint.Info | Format-ProbeDump }))
        }
        $st = $null; $stError = $null
        try { $st = $cb.GetNasBackupShortTerm() } catch { $stError = $_.Exception.Message }
        if ($stError) { [void]$probe.AppendLine("-- Short-term part (GetNasBackupShortTerm) threw: $stError") }
        elseif ($null -eq $st) { [void]$probe.AppendLine('-- Short-term part (GetNasBackupShortTerm): none') }
        else {
            [void]$probe.AppendLine('-- Short-term part (GetNasBackupShortTerm)')
            [void]$probe.AppendLine(($st | Format-ProbeDump))
            [void]$probe.AppendLine('-- Short-term part .Info')
            [void]$probe.AppendLine((Get-Safe { $st.Info | Format-ProbeDump }))
            $exts = @(Get-Safe { $st.GetNasBackupTermExtentInfo() } | Where-Object { $null -ne $_ })
            [void]$probe.AppendLine("-- Short-term extents (GetNasBackupTermExtentInfo): $($exts.Count)")
            for ($i = 0; $i -lt $exts.Count; $i++) {
                $ext = $exts[$i]
                [void]$probe.AppendLine("-- Short-term extent $($i + 1)")
                [void]$probe.AppendLine(($ext | Format-ProbeDump))
                [void]$probe.AppendLine("-- Short-term extent $($i + 1) .Info")
                [void]$probe.AppendLine((Get-Safe { $ext.Info | Format-ProbeDump }))
            }
        }
        $lt = $null; $ltError = $null
        try { $lt = $cb.FindNasBackupLongTerm() } catch { $ltError = $_.Exception.Message }
        if ($ltError) { [void]$probe.AppendLine("-- Long-term part (FindNasBackupLongTerm) threw: $ltError") }
        elseif ($null -eq $lt) { [void]$probe.AppendLine('-- Long-term part (FindNasBackupLongTerm): none') }
        else {
            [void]$probe.AppendLine('-- Long-term part (FindNasBackupLongTerm)')
            [void]$probe.AppendLine(($lt | Format-ProbeDump))
            [void]$probe.AppendLine('-- Long-term part .Info')
            [void]$probe.AppendLine((Get-Safe { $lt.Info | Format-ProbeDump }))
        }
    }
}
# The raw objects behind the Repositories rows (S2, #79), so a run whose space, immutability, tier
# policy, extent status or size limit columns look wrong can be read without a second run. One
# repository per Type (cap 12), from standalone repositories, extents' repositories and archive
# repositories: the repository, its GetContainer() with CachedTotalSpace and CachedFreeSpace, and
# GetImmutabilitySettings() where the object has it. Then up to 4 SOBRs, each with its performance,
# capacity and archive extents and their repositories, and Get-VBREPPermission's
# IsEncryptionEnabled only: never the permission's users, type or key.
Invoke-ProbeSection 'Repository samples' {
    # Both repository lists are read without Get-Safe, so a read that throws fails this section
    # rather than reading as no repositories. Each candidate: the SDK path it was read from, the
    # repository, and the property its Type is read from.
    $repoCandidates = [System.Collections.Generic.List[object]]::new()
    $addCandidate = {
        param([string]$Path, $Repository, [string]$TypeProperty)
        if ($null -ne $Repository) { $repoCandidates.Add([pscustomobject]@{ Path = $Path; Repository = $Repository; TypeProperty = $TypeProperty }) }
    }
    foreach ($r in @(Get-VBRBackupRepository -WarningAction SilentlyContinue -ErrorAction Stop)) {
        & $addCandidate 'Get-VBRBackupRepository' $r 'Type'
    }
    $allSobrs = @(Get-VBRBackupRepository -ScaleOut -WarningAction SilentlyContinue -ErrorAction Stop | Where-Object { $null -ne $_ })
    foreach ($so in $allSobrs) {
        foreach ($e in @(Get-Safe { $so.Extent })) { & $addCandidate 'VBRScaleOutBackupRepository.Extent.Repository' (Get-Safe { $e.Repository }) 'Type' }
    }
    foreach ($list in @($capacityExtentsBySobr.Values)) {
        foreach ($e in @($list)) { & $addCandidate 'Get-VBRCapacityExtent.Repository' (Get-Safe { $e.Repository }) 'Type' }
    }
    foreach ($list in @($archiveExtentsBySobr.Values)) {
        foreach ($e in @($list)) { & $addCandidate 'Get-VBRArchiveExtent.Repository' (Get-Safe { $e.Repository }) 'ArchiveType' }
    }
    foreach ($row in @($repoRows | Where-Object { $_.Kind -eq 'ArchiveRepository' })) {
        & $addCandidate 'CBackupRepository.Get(Id)' (Get-Safe { [Veeam.Backup.Core.CBackupRepository]::Get([guid][string]$row.Id) }) 'Type'
    }

    # One per Type, as the Repositories rows read it (an archive extent's from ArchiveType).
    $repoSamples = [ordered]@{}
    foreach ($cand in $repoCandidates) {
        if ($repoSamples.Count -ge 12) { break }
        $t = [string](Get-Safe { $cand.Repository.($cand.TypeProperty) })
        if (-not $t) { $t = [string](Get-Safe { $cand.Repository.Type }) }
        if (-not $t) { $t = '(unreadable)' }
        if (-not $repoSamples.Contains($t)) { $repoSamples[$t] = $cand }
    }
    [void]$probe.AppendLine("==== Repository samples: $($repoSamples.Count) repository Types (cap 12), from $($repoCandidates.Count) repositories")
    foreach ($t in $repoSamples.Keys) {
        $path = $repoSamples[$t].Path
        $r = $repoSamples[$t].Repository
        [void]$probe.AppendLine("==== Repository sample [Type] = $t  ($path, repository '$(Get-Safe { $r.Name })')")
        [void]$probe.AppendLine("-- $path")
        [void]$probe.AppendLine(($r | Format-ProbeDump))

        # Get-VBRCapacityExtent's Repository has no GetContainer() (13.1.2.57): read the core
        # object CBackupRepository.Get returns for its Id, as the Repositories rows do.
        $cPath = "$path.GetContainer()"
        $cSource = $r
        if (-not (Get-Safe { [bool]$r.PSObject.Methods['GetContainer'] })) {
            $cPath = "CBackupRepository.Get($path.Id).GetContainer()"
            $cSource = Get-Safe { [Veeam.Backup.Core.CBackupRepository]::Get([guid][string]$r.Id) }
        }
        $container = Write-ProbeRead $cPath { if ($null -ne $cSource) { $cSource.GetContainer() } }
        if ($null -ne $container) {
            [void]$probe.AppendLine("-- $cPath.CachedTotalSpace")
            [void]$probe.AppendLine((Get-Safe { $container.CachedTotalSpace | Format-ProbeDump }))
            [void]$probe.AppendLine("-- $cPath.CachedFreeSpace")
            [void]$probe.AppendLine((Get-Safe { $container.CachedFreeSpace | Format-ProbeDump }))
        }

        # Block repositories have GetImmutabilitySettings(); object repositories carry their
        # immutability as properties on the repository, dumped above.
        if (-not (Get-Safe { [bool]$r.PSObject.Methods['GetImmutabilitySettings'] })) {
            [void]$probe.AppendLine("-- $path.GetImmutabilitySettings(): not on this object")
        } else {
            $null = Write-ProbeRead "$path.GetImmutabilitySettings()" { $r.GetImmutabilitySettings() }
        }
    }

    $sobrSamples = @($allSobrs | Select-Object -First 4)
    [void]$probe.AppendLine("==== SOBR samples: $($sobrSamples.Count) of $($allSobrs.Count) SOBRs (cap 4)")
    foreach ($so in $sobrSamples) {
        $soId = [string](Get-Safe { $so.Id })
        [void]$probe.AppendLine("==== SOBR sample '$(Get-Safe { $so.Name })'")
        [void]$probe.AppendLine('-- Get-VBRBackupRepository -ScaleOut')
        [void]$probe.AppendLine(($so | Format-ProbeDump))
        # The encryption flag only: the permission object also holds users, a type and a key.
        $permFlag = $null; $permError = $null
        try {
            $perm = @(Get-VBREPPermission -Repository $so -WarningAction SilentlyContinue)[0]
            if ($null -ne $perm) { $permFlag = [string](Get-Safe { $perm.IsEncryptionEnabled }) } else { $permFlag = '(no permission object)' }
        } catch { $permError = $_.Exception.Message }
        if ($permError) { [void]$probe.AppendLine("-- Get-VBREPPermission -Repository <SOBR>: IsEncryptionEnabled = (threw: $permError)") }
        else { [void]$probe.AppendLine("-- Get-VBREPPermission -Repository <SOBR>: IsEncryptionEnabled = $permFlag") }

        $extentLists = @(
            [pscustomobject]@{ Path = 'VBRScaleOutBackupRepository.Extent'; Extents = @(Get-Safe { $so.Extent } | Where-Object { $null -ne $_ }) }
            [pscustomobject]@{ Path = 'Get-VBRCapacityExtent'; Extents = @($capacityExtentsBySobr[$soId] | Where-Object { $null -ne $_ }) }
            [pscustomobject]@{ Path = 'Get-VBRArchiveExtent'; Extents = @($archiveExtentsBySobr[$soId] | Where-Object { $null -ne $_ }) }
        )
        foreach ($el in $extentLists) {
            $exts = @($el.Extents)
            [void]$probe.AppendLine("-- $($el.Path): $($exts.Count)")
            for ($i = 0; $i -lt $exts.Count; $i++) {
                [void]$probe.AppendLine("-- $($el.Path)[$i]")
                [void]$probe.AppendLine(($exts[$i] | Format-ProbeDump))
                [void]$probe.AppendLine("-- $($el.Path)[$i].Repository")
                [void]$probe.AppendLine((Get-Safe { $exts[$i].Repository | Format-ProbeDump }))
            }
        }
    }
}
# Shows which property on these backups (if any) matches a point's BackupId.
$osBackups = @(Get-Safe { Get-VBRSOBRObjectStorageBackup -WarningAction SilentlyContinue })
[void]$probe.AppendLine("==== Get-VBRSOBRObjectStorageBackup : $($osBackups.Count) backups")
if ($osBackups.Count -gt 0) {
    [void]$probe.AppendLine(($osBackups | Select-Object -First 2 | Format-ProbeDump))
}
# ---- Collection-gap probes (wayfinder map, issue #3). Candidates from the research docs on
# the research/* branches; each section is guarded, so one failure leaves the rest intact.
# Probe file only: none of this becomes a CSV column until a lab run confirms it.
Invoke-ProbeSection 'Retention: job options (#5)' {
    # Retention research (#5): expand the option objects that hold retention, one job per JobType.
    # Both $job.Options.BackupStorageOptions and $job.BackupStorageOptions are dumped because
    # vHC reads both paths; the lab run shows which one is populated.
    $retJobSeen = @{}
    foreach ($rj in @(Get-Safe { [Veeam.Backup.Core.CBackupJob]::GetAll() })) {
        if ($null -eq $rj) { continue }
        $rjType = Get-Safe { [string]$rj.JobType }
        if ($retJobSeen.ContainsKey($rjType) -or $retJobSeen.Count -ge 25) { continue }
        $retJobSeen[$rjType] = $true
        [void]$probe.AppendLine("==== Retention: CBackupJob [JobType] = $rjType  (job '$($rj.Name)', Id $($rj.Id))")
        $rjOpts = Get-Safe { $rj.GetOptions() }
        $rjParts = [ordered]@{
            'Options.BackupStorageOptions'      = Get-Safe { $rj.Options.BackupStorageOptions }
            'BackupStorageOptions'              = Get-Safe { $rj.BackupStorageOptions }
            'GetOptions().BackupStorageOptions' = Get-Safe { $rjOpts.BackupStorageOptions }
            'Options.GfsPolicy'                 = Get-Safe { $rj.Options.GfsPolicy }
            'Options.GfsPolicy.Weekly'          = Get-Safe { $rj.Options.GfsPolicy.Weekly }
            'Options.GfsPolicy.Monthly'         = Get-Safe { $rj.Options.GfsPolicy.Monthly }
            'Options.GfsPolicy.Yearly'          = Get-Safe { $rj.Options.GfsPolicy.Yearly }
            'GetOptions().GenerationPolicy'     = Get-Safe { $rjOpts.GenerationPolicy }
        }
        foreach ($rk in $rjParts.Keys) {
            [void]$probe.AppendLine("-- $rk")
            if ($null -eq $rjParts[$rk]) { [void]$probe.AppendLine('(null)'); continue }
            [void]$probe.AppendLine(($rjParts[$rk] | Format-ProbeDump))
        }
    }
}
Invoke-ProbeSection 'Retention: typed jobs (#5)' {
    # Retention research (#5): retention-shaped properties on the typed job objects, with
    # nested option objects (GFSOptions and its weekly/monthly/yearly parts) expanded one level.
    $retPattern = 'Retain|Retention|GFS|Gfs|Deleted|Keep|ShortTerm|LongTerm|Version'
    $retTyped = [ordered]@{
        'Get-VBRComputerBackupJob'    = { Get-VBRComputerBackupJob -WarningAction SilentlyContinue }
        'Get-VBRBackupCopyJob'        = { Get-VBRBackupCopyJob -WarningAction SilentlyContinue }
        'Get-VBRApplicationBackupJob' = { Get-VBRApplicationBackupJob -WarningAction SilentlyContinue }
        'Get-VBRPluginJob'            = { Get-VBRPluginJob -WarningAction SilentlyContinue }
        'Get-VBRUnstructuredBackupJob' = { Get-VBRUnstructuredBackupJob -WarningAction SilentlyContinue }
    }
    foreach ($rsrc in $retTyped.Keys) {
        $rjobs = @(Get-Safe { & $retTyped[$rsrc] } | Where-Object { $null -ne $_ })
        [void]$probe.AppendLine("==== Retention: $rsrc : $($rjobs.Count) jobs")
        foreach ($tj in @($rjobs | Select-Object -First 2)) {
            [void]$probe.AppendLine("-- job '$($tj.Name)' type $($tj.GetType().FullName)")
            foreach ($p in @($tj.PSObject.Properties | Where-Object { $_.Name -match $retPattern })) {
                $v = Get-Safe { $p.Value }
                [void]$probe.AppendLine(('{0} = {1}' -f $p.Name, $v))
                if ($null -ne $v -and -not ($v -is [string]) -and -not $v.GetType().IsPrimitive -and -not ($v -is [enum])) {
                    [void]$probe.AppendLine(($v | Format-ProbeDump))
                    foreach ($sub in @($v.PSObject.Properties | Where-Object { $_.Name -match 'Weekly|Monthly|Yearly|Quarterly' })) {
                        [void]$probe.AppendLine("   .$($sub.Name)")
                        [void]$probe.AppendLine((Get-Safe { $sub.Value } | Format-ProbeDump))
                    }
                }
            }
        }
    }
}
Invoke-ProbeSection 'Move settings: jobs (#32)' {
    # Open questions for the move-blocking job columns: the job-level Algorithm value of a
    # reverse incremental job, active full (EnableFullBackup) next to synthetic full, and the
    # encryption setting on the typed agent, NAS and application policy objects.
    $mvSeen = @{}
    foreach ($mj in @(Get-Safe { [Veeam.Backup.Core.CBackupJob]::GetAll() })) {
        if ($null -eq $mj) { continue }
        $mjType = Get-Safe { [string]$mj.JobType }
        $mjAlg  = Get-Safe { [string]$mj.Options.BackupTargetOptions.Algorithm }
        $mjKey  = "$mjType|$mjAlg"
        if ($mvSeen.ContainsKey($mjKey) -or $mvSeen.Count -ge 25) { continue }
        $mvSeen[$mjKey] = $true
        [void]$probe.AppendLine(('==== Move settings: CBackupJob [JobType|Algorithm] = {0} (Id {1}) | TransformFullToSyntethic={2} | TransformIncrementsToSyntethic={3} | TransformToRollbacks={4} | EnableFullBackup={5} | EnableCompactFull={6} | StorageEncryptionEnabled={7}' -f
            $mjKey, (Get-Safe { [string]$mj.Id }), (Get-Safe { $mj.Options.BackupTargetOptions.TransformFullToSyntethic }),
            (Get-Safe { $mj.Options.BackupTargetOptions.TransformIncrementsToSyntethic }), (Get-Safe { $mj.Options.BackupTargetOptions.TransformToRollbacks }),
            (Get-Safe { $mj.Options.BackupStorageOptions.EnableFullBackup }), (Get-Safe { $mj.Options.GenerationPolicy.EnableCompactFull }),
            (Get-Safe { $mj.Options.BackupStorageOptions.StorageEncryptionEnabled })))
    }
    $mvTyped = [ordered]@{
        'Get-VBRComputerBackupJob'     = { Get-VBRComputerBackupJob -WarningAction SilentlyContinue }
        'Get-VBRUnstructuredBackupJob' = { Get-VBRUnstructuredBackupJob -WarningAction SilentlyContinue }
        'Get-VBRApplicationBackupJob'  = { Get-VBRApplicationBackupJob -WarningAction SilentlyContinue }
    }
    foreach ($msrc in $mvTyped.Keys) {
        $mjobs = @(Get-Safe { & $mvTyped[$msrc] } | Where-Object { $null -ne $_ })
        [void]$probe.AppendLine("==== Move settings: $msrc : $($mjobs.Count) jobs")
        foreach ($tj in @($mjobs | Select-Object -First 2)) {
            [void]$probe.AppendLine("-- job '$(Get-Safe { $tj.Name })' Id $(Get-Safe { $tj.Id })")
            foreach ($p in @($tj.PSObject.Properties | Where-Object { $_.Name -match 'StorageOptions|ActiveFullOptions|SyntheticFullOptions|CompactFullOptions' })) {
                [void]$probe.AppendLine("   .$($p.Name)")
                $v = Get-Safe { $p.Value }
                if ($null -eq $v) { [void]$probe.AppendLine('(null)'); continue }
                [void]$probe.AppendLine(($v | Format-ProbeDump))
            }
        }
    }
}
Invoke-ProbeSection 'Retention: orphaned and imported backups (#5)' {
    # Retention research (#5): for each orphaned/imported backup sample (JobLinkState NoJob or
    # JobNotFound), list every member whose name looks retention-related (methods listed, not
    # called), try the job named by BackupPolicyTag, and do the same search on one GFS storage.
    $retMemberPattern = 'Retain|Retention|Gfs|GFS|Option|Policy|Expir|Keep|Deleted|Job'
    # Every backup with no live job (up to 10), not $backupSamples: an orphaned and an imported
    # backup can share a JobType|JobLinkState key (both NoJob), and one would hide the other.
    $retOrphans = [ordered]@{}
    foreach ($b in $backups) {
        if ($retOrphans.Count -ge 10) { break }
        $rop = Get-Safe { $b.GetParentOrThis() }
        if ($null -eq $rop) { $rop = $b }
        $ropId = Get-Safe { [string]$rop.Id }
        if (-not $ropId -or $retOrphans.Contains($ropId)) { continue }
        $ropJob = Get-Safe { [string]$rop.JobId }
        $ropState = if (-not $ropJob -or $ropJob -eq [string][guid]::Empty) { 'NoJob' } elseif (-not $jobById.ContainsKey($ropJob)) { 'JobNotFound' } else { $null }
        if ($ropState) { $retOrphans[$ropId] = @{ Key = ('{0}|{1}' -f (Get-Safe { [string]$rop.JobType }), $ropState); Backup = $rop } }
    }
    foreach ($ropId in $retOrphans.Keys) {
        $bkey = $retOrphans[$ropId].Key
        $ob = $retOrphans[$ropId].Backup
        [void]$probe.AppendLine("==== Retention: orphan/imported backup [$bkey] '$($ob.Name)' IsImported=$(Get-Safe { $ob.IsImported })")
        [void]$probe.AppendLine('-- CBackup members matching pattern')
        [void]$probe.AppendLine((Get-Safe { $ob | Get-Member -Force | Where-Object { $_.Name -match $retMemberPattern } | Format-Table Name, MemberType, Definition -AutoSize -Wrap | Out-String -Width 250 }))
        $otag = Get-Safe { [string]$ob.BackupPolicyTag }
        [void]$probe.AppendLine("-- BackupPolicyTag = $otag")
        if ($otag -and $otag -ne [string][guid]::Empty) {
            $ojob = Get-Safe { [Veeam.Backup.Core.CBackupJob]::Get([guid]$otag) }
            [void]$probe.AppendLine("-- CBackupJob::Get(BackupPolicyTag) returned: $(if ($ojob) { $ojob.Name } else { '(null or threw)' })")
            if ($ojob) { [void]$probe.AppendLine((Get-Safe { $ojob.Options.BackupStorageOptions } | Format-ProbeDump)) }
        }
        $ogj = Get-Safe { $ob.GetJob() }
        [void]$probe.AppendLine("-- CBackup.GetJob() returned: $(if ($ogj) { $ogj.Name } else { '(null or threw)' })")
        # One GFS-flagged storage, if any: does a GFS point carry its own expiry? (Get-VBRRestorePoint
        # -Backup can return other backups' points; the dump shows the storage's own BackupId.)
        $opts2 = @(Get-Safe { Get-VBRRestorePoint -Backup $ob -WarningAction SilentlyContinue } | Select-Object -First 300)
        $ogfs = $null
        foreach ($orp in $opts2) {
            $ost = Get-Safe { $orp.GetStorage() }
            if ($ost -and (Get-Safe { [string]$ost.GfsPeriod }) -and [string]$ost.GfsPeriod -ne 'None') { $ogfs = $ost; break }
        }
        if ($ogfs) {
            [void]$probe.AppendLine("-- GFS storage members matching pattern (GfsPeriod = $($ogfs.GfsPeriod))")
            [void]$probe.AppendLine((Get-Safe { $ogfs | Get-Member -Force | Where-Object { $_.Name -match $retMemberPattern } | Format-Table Name, MemberType, Definition -AutoSize -Wrap | Out-String -Width 250 }))
            [void]$probe.AppendLine(($ogfs | Format-ProbeDump))
        } else {
            [void]$probe.AppendLine('-- no GFS-flagged storage found in the first 300 points')
        }
    }
}
Invoke-ProbeSection 'Encryption (#6)' {
    # ---- Encryption probe (#6): list every member whose name suggests encryption, on the
    # objects that could carry it. Property values are read; methods are only named.
    $encPattern = 'Encrypt|Crypt|KeySet|Kms|Key'
    $encNested  = @('Info', 'Options', 'Stats', 'BackupStorageOptions', 'StorageOptions', 'EncryptionOptions')
    $encDump = {
        param($Object, [string]$Label, [int]$Depth)
        if ($null -eq $Object) { [void]$probe.AppendLine("  $Label = <null>"); return }
        $typeName = Get-Safe { $Object.GetType().FullName }
        [void]$probe.AppendLine("  $Label [$typeName]")
        $members = @(Get-Safe { Get-Member -InputObject $Object -MemberType Properties })
        foreach ($m in $members) {
            $n = $m.Name
            if ($n -match $encPattern) {
                $v = Get-Safe { $Object.$n }
                [void]$probe.AppendLine("    $n = $v")
            }
        }
        $methods = @(Get-Safe { Get-Member -InputObject $Object -MemberType Method } |
            Where-Object { $_.Name -match $encPattern } | ForEach-Object { $_.Name } | Select-Object -Unique)
        if ($methods.Count -gt 0) { [void]$probe.AppendLine("    methods (not called): $($methods -join ', ')") }
        if ($Depth -gt 0) {
            foreach ($m in $members) {
                if ($encNested -contains $m.Name) {
                    $n = $m.Name
                    & $encDump (Get-Safe { $Object.$n }) "$Label.$n" ($Depth - 1)
                }
            }
        }
    }

    [void]$probe.AppendLine("==== Encryption probe: $($encSamples.Count) backups sampled")
    foreach ($k in $encSamples.Keys) {
        $e = $encSamples[$k]
        [void]$probe.AppendLine("== Backup '$($e.Backup.Name)' [$k] JobId=$(Get-Safe { $e.Backup.JobId })")
        & $encDump $e.Backup 'Backup' 1
        foreach ($which in 'Oldest', 'Newest') {
            $it = $e[$which]
            [void]$probe.AppendLine("  -- $which point $(ConvertTo-UtcString $it.When)")
            & $encDump $it.Rp "$which.Rp" 1
            & $encDump $it.Storage "$which.Storage" 1
            if ($it.Shadow) { & $encDump $it.Shadow "$which.ShadowStorage" 1 }
        }
    }

    # Job-level settings (hint only): one entry per sampled job source.
    foreach ($src in $jobSamples.Keys) {
        [void]$probe.AppendLine("== Encryption on job sample from $src")
        & $encDump $jobSamples[$src] 'Job' 1
    }
    # Every CBackupJob's storage encryption flags, so lab jobs can be told apart.
    foreach ($j in @(Get-Safe { [Veeam.Backup.Core.CBackupJob]::GetAll() })) {
        $o = Get-Safe { $j.BackupStorageOptions }
        [void]$probe.AppendLine(("  JOB {0} [{1}] StorageEncryptionEnabled={2} UseSpecificStorageEncryption={3}" -f
            $j.Name, $j.Id, (Get-Safe { $o.StorageEncryptionEnabled }), (Get-Safe { $o.UseSpecificStorageEncryption })))
    }

    # Unstructured backups carry a documented IsEncrypted.
    foreach ($ub in @(Get-Safe { Get-VBRUnstructuredBackup -WarningAction SilentlyContinue } | Select-Object -First 10)) {
        [void]$probe.AppendLine(("  UNSTRUCTURED {0} [{1}] IsEncrypted={2}" -f $ub.Name, $ub.Id, (Get-Safe { $ub.IsEncrypted })))
    }

    # SOBR tier encryption and repository options.
    foreach ($sobr in @(Get-Safe { Get-VBRBackupRepository -ScaleOut -WarningAction SilentlyContinue })) {
        [void]$probe.AppendLine(("  SOBR {0} EncryptionEnabled={1} ArchiveTierEncryptionEnabled={2}" -f
            $sobr.Name, (Get-Safe { $sobr.EncryptionEnabled }), (Get-Safe { $sobr.ArchiveTierEncryptionEnabled })))
        & $encDump $sobr 'Sobr' 0
    }
    foreach ($r in @(Get-Safe { Get-VBRBackupRepository -WarningAction SilentlyContinue } | Select-Object -First 5)) {
        [void]$probe.AppendLine("  REPO $($r.Name) Options.EpEncryptionEnabled=$(Get-Safe { $r.Options.EpEncryptionEnabled })")
    }

    # What Get-VBREncryptedBackup returns on a normal server (expected: imported, locked backups only).
    $encImported = @(Get-Safe { Get-VBREncryptedBackup -WarningAction SilentlyContinue })
    [void]$probe.AppendLine("==== Get-VBREncryptedBackup : $($encImported.Count) backups")
    foreach ($x in ($encImported | Select-Object -First 5)) { [void]$probe.AppendLine("  $(Get-Safe { $x.Path })") }
    # Which fields a locked backup gives (#22, #43): type, every property, and every member, of the
    # first two. Backups_*.csv fills only PointsRead/BackupIsImported/RetentionSource until known.
    foreach ($x in ($encImported | Select-Object -First 2)) {
        [void]$probe.AppendLine("-- Locked backup type $(Get-Safe { $x.GetType().FullName })")
        [void]$probe.AppendLine((Get-Safe { $x | Format-ProbeDump }))
        foreach ($m in @(Get-Safe { $x | Get-Member })) {
            [void]$probe.AppendLine(('   {0} {1}' -f $m.MemberType, $m.Definition))
        }
    }
}
Invoke-ProbeSection 'Chain format (#7)' {
    # Chain format candidates (ticket #7). One sample per JobType, IsTruePerVmContainer value
    # and child-count bucket (0, 1, 2+), so each format seen in the lab shows up once. Dumps the
    # parent and one child, the values of chain-format members, and the members themselves.
    $chainPattern = 'TruePerVm|PerVm|Split|Single|Container|Meta|Child|Parent|Vbm'
    $chainKeys = @{}
    foreach ($b in $backups) {
        if ($chainKeys.Count -ge 12) { break }
        if (Get-Safe { [bool]$b.IsTapeBackup }) { continue }
        $parent = Get-Safe { $b.GetParentOrThis() }
        if ($null -eq $parent) { $parent = $b }
        $children = @(Get-Safe { $parent.FindChildBackups() } | Where-Object { $null -ne $_ })
        $childBucket = [math]::Min($children.Count, 2)
        $parentFlag = Get-Safe { $parent.IsTruePerVmContainer }
        $key = '{0}|TruePerVm={1}|Children={2}' -f (Get-Safe { [string]$parent.JobType }), $parentFlag, $childBucket
        if ($chainKeys.ContainsKey($key)) { continue }
        $chainKeys[$key] = $true

        [void]$probe.AppendLine("==== Chain format sample [JobType|TruePerVm|Children] = $key  (child count $($children.Count))")
        $pair = [System.Collections.Generic.List[object]]::new()
        $pair.Add(@('Parent', $parent))
        if ($children.Count -gt 0) { $pair.Add(@('Child', $children[0])) }
        foreach ($p in $pair) {
            $label = $p[0]
            $obj = $p[1]
            [void]$probe.AppendLine("-- $label backup Id=$(Get-Safe { $obj.Id }) RepositoryId=$(Get-Safe { $obj.RepositoryId })")
            foreach ($prop in @(Get-Safe { $obj.PSObject.Properties } | Where-Object { $_.Name -match $chainPattern })) {
                $val = Get-Safe { $prop.Value }
                [void]$probe.AppendLine(('   {0} = {1}' -f $prop.Name, $val))
            }
            $members = @(Get-Safe { $obj | Get-Member } | Where-Object { $_.Name -match $chainPattern })
            if ($members.Count -gt 0) {
                [void]$probe.AppendLine(($members | Format-Table Name, MemberType, Definition -AutoSize | Out-String -Width 250))
            }
        }
    }

    # Repository-level per-machine flags. These describe new chains only, not existing ones.
    foreach ($r in @(Get-Safe { Get-VBRBackupRepository -WarningAction SilentlyContinue })) {
        [void]$probe.AppendLine(('==== Repo chain flags: Id={0} SplitStoragesPerVm={1} Options.OneBackupFilePerVm={2} VersionOfCreation={3}' -f
            (Get-Safe { $r.Id }), (Get-Safe { $r.SplitStoragesPerVm }), (Get-Safe { $r.Options.OneBackupFilePerVm }), (Get-Safe { $r.VersionOfCreation })))
    }
    foreach ($s in @(Get-Safe { Get-VBRBackupRepository -ScaleOut -WarningAction SilentlyContinue })) {
        [void]$probe.AppendLine(('==== SOBR chain flags: Id={0} UsePerVMBackupFiles={1}' -f (Get-Safe { $s.Id }), (Get-Safe { $s.UsePerVMBackupFiles })))
    }
}
Invoke-ProbeSection 'Scale-out tier settings (#8)' {
    # --- SOBR tier settings (issue #8). Paste inside #region Probe dump. ---
    # Raw SOBR objects, plus a presence check per candidate name. A missing property and a
    # null value look the same under Select-Object, and that difference matters on v12.
    $sobrTierNames = @(
        'PolicyType', 'EnableCapacityTier', 'CapacityExtent', 'CapacityTierCopyPolicyEnabled',
        'CapacityTierMovePolicyEnabled', 'OperationalRestorePeriod', 'OverridePolicyEnabled',
        'OverrideSpaceThreshold', 'OffloadWindowOptions', 'EncryptionEnabled',
        'PluginBackupsOffloadEnabled', 'CopyAllPluginBackupsEnabled', 'CopyAllMachineBackupsEnabled',
        'ArchiveTierEnabled', 'ArchiveExtent', 'ArchivePeriod', 'CostOptimizedArchiveEnabled',
        'ArchiveFullBackupModeEnabled', 'ArchiveTierEncryptionEnabled',
        'ArchiveTierCopyPolicyEnabled', 'ArchiveTierMovePolicyEnabled'   # last two: inferred names
    )
    foreach ($sobr in @(Get-Safe { Get-VBRBackupRepository -ScaleOut -WarningAction SilentlyContinue })) {
        if ($null -eq $sobr) { continue }
        [void]$probe.AppendLine("==== SOBR '$($sobr.Name)' ($($sobr.GetType().FullName))")
        [void]$probe.AppendLine(($sobr | Format-ProbeDump))
        foreach ($n in $sobrTierNames) {
            $p = $sobr.PSObject.Properties[$n]
            if ($null -eq $p) { [void]$probe.AppendLine("  [absent] $n"); continue }
            $v = Get-Safe { $p.Value }
            $t = if ($null -ne $v) { $v.GetType().FullName } else { 'null' }
            [void]$probe.AppendLine(("  [present] {0} = {1}  ({2})" -f $n, $v, $t))
        }
        # Every property whose name mentions a tier, archive, offload or immutability, so names
        # neither source knows still show up.
        $extra = @($sobr.PSObject.Properties | Where-Object { $_.Name -match 'Archive|Capacity|Offload|Immut|Tier|Period|Window' } | ForEach-Object { $_.Name })
        [void]$probe.AppendLine('  Tier-related property names: ' + ($extra -join ', '))
        # Nested objects only show their type name in a probe dump, so expand them.
        foreach ($n in 'CapacityExtent', 'ArchiveExtent', 'OffloadWindowOptions') {
            $nested = Get-Safe { $sobr.$n }
            if ($null -ne $nested) {
                [void]$probe.AppendLine("  -- $n")
                [void]$probe.AppendLine((@($nested) | Format-ProbeDump))
            }
        }
    }
}
Invoke-ProbeSection 'Tier immutability and extent types (#8)' {
    # --- Tier immutability and extent types (issue #8). Paste inside #region Probe dump. ---
    $immutNames = @('Type', 'ArchiveType', 'BackupImmutabilityEnabled', 'EnableBackupImmutability',
                    'ImmutabilityPeriod', 'ImmutabilityMode', 'ImmutabilityEnabled')
    function Add-ProbePresence {
        param($Object, [string[]]$Names)
        foreach ($n in $Names) {
            $p = $Object.PSObject.Properties[$n]
            if ($null -eq $p) { [void]$probe.AppendLine("  [absent] $n"); continue }
            $v = Get-Safe { $p.Value }
            [void]$probe.AppendLine(("  [present] {0} = {1}" -f $n, $v))
        }
    }
    foreach ($sobr in @(Get-Safe { Get-VBRBackupRepository -ScaleOut -WarningAction SilentlyContinue })) {
        if ($null -eq $sobr) { continue }
        $sobrId = [string]$sobr.Id
        # Does standalone encryption read on a SOBR (#35)? Only IsEncryptionEnabled is printed:
        # never the permission's users, type or key.
        $sobrPermErr = $null
        $sobrPerm = try { @(Get-VBREPPermission -Repository $sobr -WarningAction SilentlyContinue)[0] } catch { $sobrPermErr = $_.Exception.Message; $null }
        [void]$probe.AppendLine(("==== SOBR '{0}': Get-VBREPPermission IsEncryptionEnabled={1} error={2}" -f (Get-Safe { $sobr.Name }), (Get-Safe { $sobrPerm.IsEncryptionEnabled }), $sobrPermErr))
        foreach ($ext in @(Get-Safe { $sobr.Extent })) {
            if ($null -eq $ext) { continue }
            $r = Get-Safe { $ext.Repository }
            [void]$probe.AppendLine("==== Performance extent of '$($sobr.Name)': repository type $(Get-Safe { $r.GetType().FullName })")
            [void]$probe.AppendLine(($ext | Format-ProbeDump))
            Add-ProbePresence $r $immutNames
            # Getter only; dumps every field, so the period's property name shows up.
            $imm = Get-Safe { $r.GetImmutabilitySettings() }
            [void]$probe.AppendLine('  -- GetImmutabilitySettings()')
            [void]$probe.AppendLine(($imm | Format-ProbeDump))
        }
        foreach ($c in @($capacityExtentsBySobr[$sobrId])) {
            if ($null -eq $c) { continue }
            [void]$probe.AppendLine("==== Capacity extent of '$($sobr.Name)': Status=$(Get-Safe { $c.Status }) repository type $(Get-Safe { $c.Repository.GetType().FullName })")
            [void]$probe.AppendLine(($c.Repository | Format-ProbeDump))
            Add-ProbePresence $c.Repository $immutNames
        }
        foreach ($a in @($archiveExtentsBySobr[$sobrId])) {
            if ($null -eq $a) { continue }
            [void]$probe.AppendLine("==== Archive extent of '$($sobr.Name)': Status=$(Get-Safe { $a.Status }) repository type $(Get-Safe { $a.Repository.GetType().FullName })")
            [void]$probe.AppendLine(($a.Repository | Format-ProbeDump))
            Add-ProbePresence $a.Repository $immutNames
        }
    }
}
Invoke-ProbeSection 'Backup copy jobs (#9)' {
    # Backup copy job settings (ticket #9): sources, mode, target. Candidates only.
    # Expands nested values, since a probe dump prints them as type names.
    $copyTypes = @('SimpleBackupCopyPolicy', 'BackupSync', 'SimpleBackupCopyParentWorker', 'SimpleBackupCopyWorker')
    $copyCbj = @(Get-Safe { [Veeam.Backup.Core.CBackupJob]::GetAll() } |
        Where-Object { $null -ne $_ -and $copyTypes -contains [string]$_.JobType })
    $bcjById = @{}
    foreach ($b in @(Get-Safe { Get-VBRBackupCopyJob -WarningAction SilentlyContinue })) {
        if ($null -ne $b) { $bcjById[[string]$b.Id] = $b }
    }
    $cbcjIds = @{}
    foreach ($b in @(Get-Safe { Get-VBRComputerBackupCopyJob -WarningAction SilentlyContinue })) {
        if ($null -ne $b) { $cbcjIds[[string]$b.Id] = $true }
    }
    [void]$probe.AppendLine(("==== Backup copy jobs: CBackupJob copy types = {0}, Get-VBRBackupCopyJob = {1}, Get-VBRComputerBackupCopyJob = {2}" -f $copyCbj.Count, $bcjById.Count, $cbcjIds.Count))

    # Cross-reference: which job types each cmdlet returns, and the CBackupJob-side candidates.
    foreach ($j in @($copyCbj | Select-Object -First 30)) {
        $jid = Get-Safe { [string]$j.Id }
        [void]$probe.AppendLine(('-- {0} | {1} | JobType={2} | InGetVBRBackupCopyJob={3} | InGetVBRComputerBackupCopyJob={4}' -f
            $jid, (Get-Safe { [string]$j.Name }), (Get-Safe { [string]$j.JobType }), $bcjById.ContainsKey([string]$jid), $cbcjIds.ContainsKey([string]$jid)))
        [void]$probe.AppendLine('   Info.TargetRepositoryId          : ' + (Get-Safe { [string]$j.Info.TargetRepositoryId }))
        [void]$probe.AppendLine('   ScheduleOptions.OptionsContinuous: ' + (Get-Safe { ($j.ScheduleOptions.OptionsContinuous | Format-ProbeDump).Trim() }))
        [void]$probe.AppendLine('   IsContinuous                     : ' + (Get-Safe { [string]$j.IsContinuous }))
        foreach ($o in @(Get-Safe { $j.GetObjectsInJob() })) {
            if ($null -eq $o) { continue }
            [void]$probe.AppendLine(('   ObjectInJob: Name={0} | Type={1} | ObjectId={2} | Location={3}' -f
                (Get-Safe { [string]$o.Name }), (Get-Safe { [string]$o.Type }), (Get-Safe { [string]$o.ObjectId }), (Get-Safe { [string]$o.Location })))
        }
        if ((Get-Safe { [string]$j.JobType }) -eq 'BackupSync') {
            foreach ($s in @(Get-Safe { Get-VBRLegacyBackupCopySourceJob -Job $j -WarningAction SilentlyContinue })) {
                if ($null -ne $s) { [void]$probe.AppendLine(('   LegacySourceJob: {0} [{1}] {2}' -f (Get-Safe { [string]$s.Name }), (Get-Safe { [string]$s.Id }), (Get-Safe { [string]$s.JobType }))) }
            }
        }
    }

    # VBRBackupCopyJob objects: the full object, then each nested value expanded one level.
    foreach ($b in @($bcjById.Values | Select-Object -First 10)) {
        [void]$probe.AppendLine(("==== VBRBackupCopyJob '{0}' [{1}] Mode={2}" -f (Get-Safe { [string]$b.Name }), (Get-Safe { [string]$b.Id }), (Get-Safe { [string]$b.Mode })))
        [void]$probe.AppendLine(($b | Format-ProbeDump))
        foreach ($p in @(Get-Safe { $b.PSObject.Properties })) {
            $v = Get-Safe { $p.Value }
            if ($null -eq $v -or $v -is [string] -or $v -is [System.ValueType]) { continue }
            [void]$probe.AppendLine(('-- .{0} ({1})' -f $p.Name, (Get-Safe { $v.GetType().FullName })))
            [void]$probe.AppendLine((Get-Safe { @($v) | Select-Object -First 5 | Format-ProbeDump }))
        }
    }
}
Invoke-ProbeSection 'Plug-in backups (#10)' {
    # Plug-in backups (AHV, Proxmox, Morpheus): what can be read when Get-VBRRestorePoint
    # refuses the backup. Research: docs/research/plugin-backups.md (ticket #10).
    $listedBackupIds = @{}
    foreach ($b in $backups) { $bid = Get-Safe { [string]$b.Id }; if ($bid) { $listedBackupIds[$bid] = $true } }
    [void]$probe.AppendLine("==== Plug-in backups refused by Get-VBRRestorePoint: $($pluginBackups.Count)")
    # One sample per backup type, so a plug-in copy isn't crowded out by several SQL backups.
    $pluginByType = [ordered]@{}
    foreach ($x in $pluginBackups) { $ptype = [string](Get-Safe { [string]$x.JobType }); if (-not $pluginByType.Contains($ptype)) { $pluginByType[$ptype] = $x } }
    foreach ($pb in @($pluginByType.Values | Select-Object -First 8)) {
        [void]$probe.AppendLine("==== Plug-in backup [$(Get-Safe { [string]$pb.Id })]")
        [void]$probe.AppendLine(('TypeToString={0} | JobType={1} | IsChildBackup={2} | JobId={3} | RepositoryId={4}' -f `
            (Get-Safe { [string]$pb.TypeToString }), (Get-Safe { [string]$pb.JobType }), (Get-Safe { [string]$pb.IsChildBackup }),
            (Get-Safe { [string]$pb.JobId }), (Get-Safe { [string]$pb.RepositoryId })))
        [void]$probe.AppendLine(($pb | Format-ProbeDump))

        # 1. Child backups (forum workaround, F1), and whether Get-VBRBackup already lists them.
        $all = @()
        try { $all = @($pb.GetAllChildBackupsIncludingThis() | Where-Object { $null -ne $_ }) }
        catch { [void]$probe.AppendLine("GetAllChildBackupsIncludingThis threw: $($_.Exception.Message)") }
        $found = @(Get-Safe { $pb.FindChildBackups() } | Where-Object { $null -ne $_ })
        # IsChildBackup can read False on a real child, so take everything but the backup itself.
        $pbId = Get-Safe { [string]$pb.Id }
        $children = @(@($all) + @($found) | Where-Object { (Get-Safe { [string]$_.Id }) -ne $pbId } | Sort-Object -Property Id -Unique)
        [void]$probe.AppendLine(('-- GetAllChildBackupsIncludingThis={0} Children={1} FindChildBackups={2}' -f $all.Count, $children.Count, $found.Count))
        foreach ($c in @($children | Select-Object -First 2)) {
            $cid = Get-Safe { [string]$c.Id }
            [void]$probe.AppendLine(('-- Child [{0}] listed by Get-VBRBackup={1} RepositoryId={2}' -f $cid, $listedBackupIds.ContainsKey([string]$cid), (Get-Safe { [string]$c.RepositoryId })))
            try {
                $cp = @(Get-VBRRestorePoint -Backup $c -WarningAction SilentlyContinue | Where-Object { $null -ne $_ })
                [void]$probe.AppendLine("   Get-VBRRestorePoint -Backup <child>: $($cp.Count) points")
                if ($cp.Count -gt 0) {
                    [void]$probe.AppendLine((Get-Safe { $cp[0] | Format-ProbeDump }))
                    $cs = Get-Safe { $cp[0].GetStorage() }
                    [void]$probe.AppendLine('   -- Storage of first child point')
                    [void]$probe.AppendLine(($cs | Format-ProbeDump))
                    [void]$probe.AppendLine(('   Stats: BackupSize={0} DataSize={1}' -f (Get-Safe { [string]$cs.Stats.BackupSize }), (Get-Safe { [string]$cs.Stats.DataSize })))
                }
            } catch {
                [void]$probe.AppendLine("   Get-VBRRestorePoint -Backup <child> threw: $($_.Exception.Message)")
            }
        }

        # 2. Storages without restore points (F2): counts, size and tier flags.
        $storageSets = [ordered]@{
            'GetAllChildrenStorages' = @(Get-Safe { $pb.GetAllChildrenStorages() } | Where-Object { $null -ne $_ })
            'GetAllStorages'         = @(Get-Safe { $pb.GetAllStorages() } | Where-Object { $null -ne $_ })
        }
        foreach ($name in $storageSets.Keys) {
            $set = $storageSets[$name]
            $ids = @($set | ForEach-Object { Get-Safe { [string]$_.Id } } | Where-Object { $_ } | Select-Object -Unique)
            $sum = ($set | ForEach-Object { Get-Safe { [int64]$_.Stats.BackupSize } } | Measure-Object -Sum).Sum
            [void]$probe.AppendLine(('-- {0}: {1} storages, {2} distinct Id, BackupSize sum={3}, Internal={4} External={5} Frozen={6}' -f $name, $set.Count, $ids.Count, $sum,
                @($set | Where-Object { Get-Safe { $_.IsContentInternal } }).Count,
                @($set | Where-Object { Get-Safe { $_.IsContentExternal } }).Count,
                @($set | Where-Object { Get-Safe { $_.IsContentFrozen } }).Count))
            if ($set.Count -gt 0) { [void]$probe.AppendLine(($set[0] | Format-ProbeDump)) }
        }

        # 3. Latest point per workload (V4), if the plug-in check doesn't apply here.
        $oibs = $null
        try { $oibs = @($pb.GetLastOibs($true)) } catch {
            try { $oibs = @($pb.GetLastOibs()) } catch { [void]$probe.AppendLine("GetLastOibs threw: $($_.Exception.Message)") }
        }
        $oibs = @($oibs | Where-Object { $null -ne $_ })
        [void]$probe.AppendLine(('-- GetLastOibs: {0} points, {1} distinct ObjectId' -f $oibs.Count, @($oibs | ForEach-Object { Get-Safe { [string]$_.ObjectId } } | Select-Object -Unique).Count))
        if ($oibs.Count -gt 0) { [void]$probe.AppendLine((Get-Safe { $oibs[0] | Format-ProbeDump })) }

        # 4. Job and retention (V3, V5). GetJob throws on an orphaned backup.
        try {
            $pj = $pb.GetJob()
            [void]$probe.AppendLine(('-- GetJob: Id={0} JobType={1} TypeToString={2}' -f (Get-Safe { [string]$pj.Id }), (Get-Safe { [string]$pj.JobType }), (Get-Safe { [string]$pj.TypeToString })))
            [void]$probe.AppendLine('   -- BackupStorageOptions')
            [void]$probe.AppendLine((Get-Safe { $pj.BackupStorageOptions | Format-ProbeDump }))
            [void]$probe.AppendLine('   -- Options')
            [void]$probe.AppendLine((Get-Safe { $pj.Options | Format-ProbeDump }))
        } catch {
            [void]$probe.AppendLine("-- GetJob threw: $($_.Exception.Message)")
        }
    }
    # Capacity/archive points that matched no main-CSV row: plug-in points may show up here.
    [void]$probe.AppendLine(('==== ObjectStorageRestorePoints with no matched row: {0} of {1}' -f @($osRows | Where-Object { -not $_.MatchedRestorePointId }).Count, $osRows.Count))
}
Invoke-ProbeSection 'Vault move and copy facts (#11)' {
    # ---- Vault move/copy eligibility probe (ticket #11). Read-only. ----
    $vaultPattern = 'Encrypt|Crypt|KeySet|PwdKey|Kms|PerVm|Meta|Vbm|Format|Compact|Synthe|Algorithm|Transform|Reverse|Mode|Periodic|Legacy|Policy|Import|Export|Zip|Rotat|Immutab|Status|Seal|Mainten|Platform|OsType|Linux|Appliance'
    $vaultDump = {
        param($Title, $Object)
        if ($null -eq $Object) { [void]$probe.AppendLine("==== Vault probe: $Title : <null>"); return }
        $typeName = Get-Safe { $Object.GetType().FullName }
        [void]$probe.AppendLine("==== Vault probe: $Title [$typeName]")
        foreach ($p in @(Get-Safe { $Object.PSObject.Properties })) {
            if ($null -eq $p -or $p.Name -notmatch $vaultPattern) { continue }
            $v = Get-Safe { $p.Value }
            $text = if ($v -is [string] -or $v -is [System.ValueType]) { [string]$v } else { Get-Safe { ($v | Out-String -Width 250).Trim() } }
            [void]$probe.AppendLine(('  {0} = {1}' -f $p.Name, $text))
        }
    }

    # X2: backup server host, for OS / appliance detection.
    $localHost = @(Get-Safe { Get-VBRServer -Type Local -WarningAction SilentlyContinue }) | Select-Object -First 1
    if ($localHost) {
        [void]$probe.AppendLine('==== Vault probe: Get-VBRServer -Type Local')
        [void]$probe.AppendLine(($localHost | Format-ProbeDump))
        [void]$probe.AppendLine("-- .Info ($(Get-Safe { $localHost.Info.GetType().FullName }))")
        [void]$probe.AppendLine((Get-Safe { $localHost.Info | Format-ProbeDump }))
    }

    # X3, X4, X7, X8: backup objects, their first child, and one storage per sample.
    foreach ($key in $backupSamples.Keys) {
        $b = $backupSamples[$key]
        & $vaultDump "Backup [$key]" $b
        $child = @(Get-Safe { $b.FindChildBackups() }) | Select-Object -First 1
        if ($child) { & $vaultDump "Child of backup [$key]" $child }
        $stg = @(Get-Safe { $b.GetAllStorages() }) | Select-Object -First 1
        if ($stg) { & $vaultDump "First storage of backup [$key]" $stg }
    }
    foreach ($key in $probeSamples.Keys) {
        & $vaultDump "Storage [$key]" $probeSamples[$key].Storage
    }

    # X5, X6, X12: job objects and their nested option blocks.
    foreach ($src in $jobSamples.Keys) {
        $j = $jobSamples[$src]
        & $vaultDump "Job from $src" $j
        foreach ($path in 'Options.BackupTargetOptions', 'Options.BackupStorageOptions', 'Options.GenerationPolicy', 'BackupStorageOptions', 'Info') {
            $o = $j
            foreach ($part in $path.Split('.')) { $o = Get-Safe { $o.$part }; if ($null -eq $o) { break } }
            if ($o) {
                [void]$probe.AppendLine("==== Vault probe: Job from $src .$path")
                [void]$probe.AppendLine(($o | Format-ProbeDump))
            }
        }
    }
    # X5: one CBackupJob of each JobType, so BackupSync (legacy copy) shows up if present.
    $seenTypes = @{}
    foreach ($j in @(Get-Safe { [Veeam.Backup.Core.CBackupJob]::GetAll() })) {
        $t = Get-Safe { [string]$j.JobType }
        if (-not $t -or $seenTypes.ContainsKey($t)) { continue }
        $seenTypes[$t] = $true
        & $vaultDump "CBackupJob type $t" $j
    }

    # X10, X11: extent status and repository flags.
    foreach ($sobr in @(Get-Safe { Get-VBRBackupRepository -ScaleOut -WarningAction SilentlyContinue })) {
        foreach ($ext in @(Get-Safe { $sobr.Extent })) {
            [void]$probe.AppendLine(('==== Vault probe: perf extent {0} Status={1} RepoType={2}' -f (Get-Safe { $ext.Repository.Name }), (Get-Safe { [string]$ext.Status }), (Get-Safe { [string]$ext.Repository.Type })))
        }
        foreach ($c in @(Get-Safe { Get-VBRCapacityExtent -Repository $sobr -WarningAction SilentlyContinue })) {
            & $vaultDump ("Capacity extent " + (Get-Safe { $c.Repository.Name })) $c
        }
    }
    foreach ($r in @(Get-Safe { Get-VBRBackupRepository -WarningAction SilentlyContinue }) | Select-Object -First 10) {
        & $vaultDump ("Repository " + $r.Name) $r
    }
}
Invoke-ProbeSection 'Backup nesting (#4)' {
    # Backup nesting (ticket #4): which parent and child levels VBR returns for each job type,
    # and how a child links to its parent. Backups_*.csv will hold one row per backup object.
    $nestListed = @{}
    foreach ($b in $backups) { $nid = Get-Safe { [string]$b.Id }; if ($nid) { $nestListed[$nid] = $true } }
    $nestSeen = [ordered]@{}
    foreach ($b in $backups) {
        $np = Get-Safe { $b.GetParentOrThis() }
        if ($null -eq $np) { $np = $b }
        $nkey = '{0}|IsChildBackup={1}' -f (Get-Safe { [string]$np.JobType }), (Get-Safe { [string]$b.IsChildBackup })
        if ($nestSeen.Contains($nkey)) { $nestSeen[$nkey].N++; continue }
        $nestSeen[$nkey] = @{ N = 1; Backup = $b; Parent = $np }
    }
    [void]$probe.AppendLine("==== Backup nesting: $($backups.Count) backups listed by Get-VBRBackup, $($nestSeen.Count) JobType|IsChildBackup groups")
    foreach ($nkey in $nestSeen.Keys) {
        $ne = $nestSeen[$nkey]
        $nb = $ne.Backup
        $np = $ne.Parent
        $nkids = @(Get-Safe { $np.FindChildBackups() } | Where-Object { $null -ne $_ })
        $nkidsListed = @($nkids | Where-Object { $nestListed.ContainsKey([string](Get-Safe { $_.Id })) }).Count
        [void]$probe.AppendLine(('== [{0}] listed={1} | sample Id={2} ParentBackupId={3} parent Id={4} SameAsParent={5} | parent JobId={6} JobName={7} | parent FindChildBackups={8} ({9} also listed by Get-VBRBackup)' -f
            $nkey, $ne.N, (Get-Safe { [string]$nb.Id }), (Get-Safe { [string]$nb.ParentBackupId }), (Get-Safe { [string]$np.Id }),
            ((Get-Safe { [string]$nb.Id }) -eq (Get-Safe { [string]$np.Id })), (Get-Safe { [string]$np.JobId }), (Get-Safe { [string]$np.JobName }),
            $nkids.Count, $nkidsListed))
        foreach ($nk in @($nkids | Select-Object -First 3)) {
            $nkj = Get-Safe { $nk.GetJob() }
            [void]$probe.AppendLine(('   child Id={0} Name={1} ParentBackupId={2} IsChildBackup={3} JobId={4} JobName={5} JobType={6} | GetJob: Name={7} JobType={8} | BackupPolicyTag={9} RepositoryId={10}' -f
                (Get-Safe { [string]$nk.Id }), (Get-Safe { [string]$nk.Name }), (Get-Safe { [string]$nk.ParentBackupId }), (Get-Safe { [string]$nk.IsChildBackup }),
                (Get-Safe { [string]$nk.JobId }), (Get-Safe { [string]$nk.JobName }), (Get-Safe { [string]$nk.JobType }),
                (Get-Safe { [string]$nkj.Name }), (Get-Safe { [string]$nkj.JobType }), (Get-Safe { [string]$nk.BackupPolicyTag }), (Get-Safe { [string]$nk.RepositoryId })))
        }
        # Members that look like parent/child links, on the sample and on one child.
        foreach ($nobj in @($nb, ($nkids | Select-Object -First 1))) {
            if ($null -eq $nobj) { continue }
            $nm = @(Get-Safe { $nobj | Get-Member -Force } | Where-Object { $_.Name -match 'Parent|Child|Owner|Source|Policy|Worker' } | ForEach-Object { $_.Name } | Select-Object -Unique)
            [void]$probe.AppendLine("   link members on [$(Get-Safe { [string]$nobj.Id })]: $($nm -join ', ')")
        }
    }
}
# ---- Second-round probes (issue #22): read-only getters the first lab run found but
# didn't call. $probeCall calls a method only when its name reads as a query (Is/Get/Find/Has)
# and it has a no-argument overload; anything else is listed with its signature, not called.
$probeCall = {
    param($Object, [string]$Name)
    if ($null -eq $Object) { return '<null object>' }
    $m = Get-Safe { $Object.PSObject.Methods[$Name] }
    if ($null -eq $m) { return '<absent>' }
    $defs = @(Get-Safe { $m.OverloadDefinitions })
    if ($Name -notmatch '^(Is|Get|Find|Has)' -or -not ($defs | Where-Object { $_ -match ('\b' + [regex]::Escape($Name) + '\(\)') })) {
        return '<not called> ' + ($defs -join ' | ')
    }
    try { $r = $Object.$Name() } catch { return '<threw> ' + $_.Exception.Message }
    if ($null -eq $r) { return '<null>' }
    if ($r -is [string] -or $r -is [System.ValueType]) { return [string]$r }
    $items = @($r)
    return ('[{0}] count={1}' -f (Get-Safe { $r.GetType().FullName }), $items.Count)
}
$probeObjectDump = {
    param($Value)
    if ($null -eq $Value -or $Value -is [string] -or $Value -is [System.ValueType]) { return }
    [void]$probe.AppendLine((Get-Safe { @($Value) | Select-Object -First 3 | Format-ProbeDump }))
}

Invoke-ProbeSection 'Encryption methods (#22)' {
    [void]$probe.AppendLine("==== Encryption methods on $($encSamples.Count) sampled backups")
    foreach ($k in $encSamples.Keys) {
        $eb = $encSamples[$k].Backup
        $line = 'EncryptionState={0} | IsBackupWithEncryption={1} | IsExistsNonEncryptedObject={2} | GetUnencryptedObjects={3} | GetAllStorageAndMetaCryptoKeyIds={4}' -f
            (Get-Safe { [string]$eb.EncryptionState }), (& $probeCall $eb 'IsBackupWithEncryption'), (& $probeCall $eb 'IsExistsNonEncryptedObject'),
            (& $probeCall $eb 'GetUnencryptedObjects'), (& $probeCall $eb 'GetAllStorageAndMetaCryptoKeyIds')
        [void]$probe.AppendLine(('== [{0}] JobType={1} | {2}' -f $k, (Get-Safe { [string]$eb.JobType }), $line))
    }
}

Invoke-ProbeSection 'Chain format methods (#22)' {
    $cfSeen = @{}
    foreach ($b in $backups) {
        $cp = Get-Safe { $b.GetParentOrThis() }
        if ($null -eq $cp) { $cp = $b }
        $cfKey = '{0}|TruePerVm={1}' -f (Get-Safe { [string]$cp.JobType }), (Get-Safe { [string]$cp.IsTruePerVmContainer })
        if ($cfSeen.ContainsKey($cfKey) -or $cfSeen.Count -ge 12) { continue }
        $cfSeen[$cfKey] = $true
        [void]$probe.AppendLine(('==== Chain format methods [{0}] backup {1}: IsMixedSplitVmSingleStorageBackup={2} | GetPerVmState={3}' -f
            $cfKey, (Get-Safe { [string]$cp.Id }), (& $probeCall $cp 'IsMixedSplitVmSingleStorageBackup'), (& $probeCall $cp 'GetPerVmState')))
        & $probeObjectDump (Get-Safe { $cp.GetPerVmState() })
    }
}

Invoke-ProbeSection 'Retention methods (#22)' {
    # Backups with no live job first (where retention is the open question), then others, up to 12.
    $rmList = [System.Collections.Generic.List[object]]::new()
    foreach ($pass in 'NoLiveJob', 'Other') {
        foreach ($b in $backups) {
            if ($rmList.Count -ge 12) { break }
            $jid = Get-Safe { [string]$b.JobId }
            $noJob = (-not $jid) -or $jid -eq [string][guid]::Empty -or -not $jobById.ContainsKey($jid)
            if (($pass -eq 'NoLiveJob') -ne $noJob) { continue }
            if (-not $rmList.Contains($b)) { $rmList.Add($b) }
        }
    }
    foreach ($b in $rmList) {
        [void]$probe.AppendLine(('==== Retention methods: backup {0} JobType={1} | FindVeeamZipRetention={2} | IsJobExists={3} | FindJob={4} | FindParentJob={5}' -f
            (Get-Safe { [string]$b.Id }), (Get-Safe { [string]$b.JobType }), (& $probeCall $b 'FindVeeamZipRetention'), (& $probeCall $b 'IsJobExists'),
            (Get-Safe { [string]$b.FindJob().JobType }), (Get-Safe { [string]$b.FindParentJob().JobType })))
        # One GFS storage of this backup or its first child: does it carry its own dates or hold?
        $rmOwners = @($b) + @(Get-Safe { $b.FindChildBackups() } | Where-Object { $null -ne $_ } | Select-Object -First 1)
        $rmGfs = $null
        foreach ($o in $rmOwners) {
            foreach ($st in @(Get-Safe { $o.GetAllStorages() })) {
                $gp = Get-Safe { [string]$st.GfsPeriod }
                if ($gp -and $gp -ne 'None') { $rmGfs = $st; break }
            }
            if ($rmGfs) { break }
        }
        if ($rmGfs) {
            [void]$probe.AppendLine(('   GFS storage {0} GfsPeriod={1} | FindRetentionHold={2} | FindStorageGfsDates={3}' -f
                (Get-Safe { [string]$rmGfs.Id }), (Get-Safe { [string]$rmGfs.GfsPeriod }), (& $probeCall $rmGfs 'FindRetentionHold'), (& $probeCall $rmGfs 'FindStorageGfsDates')))
            & $probeObjectDump (Get-Safe { $rmGfs.FindStorageGfsDates() })
        } else {
            [void]$probe.AppendLine('   no GFS storage found on the backup or its first child')
        }
    }
}

Invoke-ProbeSection 'Backup copy links (#22)' {
    $lcTypes = @('SimpleBackupCopyPolicy', 'SimpleBackupCopyParentWorker', 'BackupSync')
    foreach ($j in @(Get-Safe { [Veeam.Backup.Core.CBackupJob]::GetAll() } | Where-Object { $null -ne $_ -and $lcTypes -contains [string]$_.JobType } | Select-Object -First 20)) {
        $fmt = { param($v) (@($v) | Where-Object { $null -ne $_ } | ForEach-Object { if ($_ -is [System.ValueType] -or $_ -is [string]) { [string]$_ } else { Get-Safe { [string]$_.Id } } }) -join ';' }
        [void]$probe.AppendLine(('==== Copy links: job {0} JobType={1} Enabled={2} | LinkedJobs={3} | LinkedJobIds={4} | LinkedRepositoryIds={5} | LinkedBackupIds={6}' -f
            (Get-Safe { [string]$j.Id }), (Get-Safe { [string]$j.JobType }), (Get-Safe { [string]$j.IsScheduleEnabled }),
            (& $fmt (Get-Safe { $j.LinkedJobs })), (& $fmt (Get-Safe { $j.LinkedJobIds })), (& $fmt (Get-Safe { $j.LinkedRepositoryIds })), (& $fmt (Get-Safe { $j.LinkedBackupIds }))))
    }
}

Invoke-ProbeSection 'Child backup parent links (#22)' {
    $plSeen = @{}
    foreach ($b in $backups) {
        $pj = Get-Safe { [string]$b.JobType }
        if ($plSeen.ContainsKey($pj) -or $plSeen.Count -ge 12) { continue }
        $plKids = @(Get-Safe { $b.FindChildBackups() } | Where-Object { $null -ne $_ } | Select-Object -First 3)
        if ($plKids.Count -eq 0) { continue }
        $plSeen[$pj] = $true
        foreach ($c in $plKids) {
            [void]$probe.AppendLine(('==== Parent links: parent JobType={0} parent {1} | child {2} JobType={3} ParentBackupId={4} AnyParentId={5} HasTwoParents={6} SecondParentId={7}' -f
                $pj, (Get-Safe { [string]$b.Id }), (Get-Safe { [string]$c.Id }), (Get-Safe { [string]$c.JobType }), (Get-Safe { [string]$c.ParentBackupId }),
                (Get-Safe { [string]$c.AnyParentId }), (Get-Safe { [string]$c.HasTwoParents }), (Get-Safe { [string]$c.SecondParentId })))
        }
    }
}

Invoke-ProbeSection 'Application Backup Repository (ABR)' {
    # An ABR (a ZFS store VBR snapshots) shows as a backup with JobType ABRRescan and no job, on a
    # repository of Type AbrVirtual that only CBackupRepository.Get finds; its restore points are
    # the snapshots and read size 0 (13.2.0.193). Its own repository Id, from
    # Get-VBRApplicationBackupRepository, differs from the AbrVirtual one: the snapshots' RepositoryId
    # is the ABR's. Dumped here to see whether ABR data needs sizing and how to link the two: an
    # investigation, open in #75.
    $abrRepos = @(Get-Safe { Get-VBRApplicationBackupRepository -WarningAction SilentlyContinue } | Where-Object { $null -ne $_ })
    [void]$probe.AppendLine("==== ABR: Get-VBRApplicationBackupRepository returned $($abrRepos.Count)")
    foreach ($ar in ($abrRepos | Select-Object -First 3)) { [void]$probe.AppendLine((Get-Safe { $ar | Format-ProbeDump })) }
    $abrSnaps = @(Get-Safe { Get-VBRApplicationBackupSnapshot -WarningAction SilentlyContinue } | Where-Object { $null -ne $_ })
    [void]$probe.AppendLine("==== ABR: Get-VBRApplicationBackupSnapshot returned $($abrSnaps.Count)")
    foreach ($sn in ($abrSnaps | Select-Object -First 3)) { [void]$probe.AppendLine((Get-Safe { $sn | Format-ProbeDump })) }
    $abrBackups = @($allBackups | Where-Object { (Get-Safe { [string]$_.JobType }) -eq 'ABRRescan' } | Select-Object -First 2)
    $abrBackups += @($pointBackupsById.Values | Where-Object { (Get-Safe { [string]$_.JobType }) -eq 'ABRRescan' } | Select-Object -First 2)
    [void]$probe.AppendLine("==== ABR: backups with JobType ABRRescan: $($abrBackups.Count)")
    foreach ($ab in ($abrBackups | Select-Object -First 2)) {
        [void]$probe.AppendLine((Get-Safe { $ab | Format-ProbeDump }))
        $abRepo = Get-Safe { [Veeam.Backup.Core.CBackupRepository]::Get([guid][string]$ab.RepositoryId) }
        [void]$probe.AppendLine("-- its repository ($(Get-Safe { $abRepo.GetType().FullName }))")
        if ($null -ne $abRepo) { [void]$probe.AppendLine((Get-Safe { $abRepo | Format-ProbeDump })) }
    }
}

Invoke-ProbeSection 'External repositories and unresolved repository Ids' {
    # The external repositories and the source that listed them (CExternalRepository.GetAll, else
    # Get-VBRExternalRepository), the repository Ids no listing, CBackupRepository.Get or
    # CExternalRepository.Get resolved (and whether an external repository has that Id), and the
    # raw job objects LinkedByPolicyTag and LinkedByName backups were matched to, to confirm what links them.
    # The list read for Repositories_*.csv (region Repository map), not a second call.
    $extList = @($extRepos)
    if ($extReposError) { [void]$probe.AppendLine("==== External repositories: CExternalRepository.GetAll returned none; Get-VBRExternalRepository unreadable: $extReposError") }
    else { [void]$probe.AppendLine("==== External repositories: $extReposSource returned $($extList.Count)") }
    foreach ($x in ($extList | Select-Object -First 3)) {
        [void]$probe.AppendLine("-- type $(Get-Safe { $x.GetType().FullName })")
        [void]$probe.AppendLine((Get-Safe { $x | Format-ProbeDump }))
    }
    $extIds = @($extList | ForEach-Object { Get-Safe { [string]$_.Id } } | Where-Object { $_ })
    [void]$probe.AppendLine("==== Unresolved repository Ids: $($repoLookupMisses.Count)")
    foreach ($miss in $repoLookupMisses) {
        $isExt = @($extIds | Where-Object { $_ -eq $miss }).Count -gt 0
        [void]$probe.AppendLine("  $miss external=$isExt")
    }
    $byLink = @(foreach ($state in $jobMatchedLinkStates) {
        $contextByBackupId.Values | Where-Object { $null -ne $_ -and $_.JobLinkState -eq $state } | Select-Object -First 2
    })
    foreach ($ctx in $byLink) {
        [void]$probe.AppendLine("==== $($ctx.JobLinkState): '$($ctx.BackupName)' [$($ctx.BackupId)] -> job $($ctx.MatchedJobId)")
        $objs = $jobObjectsById[[string]$ctx.MatchedJobId]
        if ($null -eq $objs) { continue }
        foreach ($src in $objs.Keys) {
            [void]$probe.AppendLine("-- from $src ($(Get-Safe { $objs[$src].GetType().FullName }))")
            [void]$probe.AppendLine((Get-Safe { $objs[$src] | Format-ProbeDump }))
        }
    }
}

Invoke-ProbeSection 'Hidden jobs (OwnJobId not in Jobs)' {
    # A diagnostic: a backup's own job that CBackupJob.GetAll leaves out of Jobs_*.csv, such as a
    # copy's per-VM worker (13.1.2.57), a per-machine agent job (13.1.2.57), or a type not seen yet.
    # Every one is counted, and the jobs CBackupJob.Get returns are counted by JobType; the first of
    # each JobType, by Id, is dumped with the OwnParentJobId it gave, so a new kind of hidden job can
    # be read from the zip without many dumps of one kind. Ids Get finds nothing for are counted, and
    # the first is named. The jobs are the ones the OwnParentJobId fill read ($hiddenJobById).
    $hiddenIds = @($hiddenJobById.Keys | Sort-Object)
    [void]$probe.AppendLine("==== Hidden jobs (OwnJobId not in Jobs): $($hiddenIds.Count)")
    $hiddenByType = [ordered]@{}
    $hiddenMissing = [System.Collections.Generic.List[string]]::new()
    foreach ($hid in $hiddenIds) {
        $hjob = $hiddenJobById[$hid]
        if ($null -eq $hjob) { $hiddenMissing.Add([string]$hid); continue }
        $htype = Get-Safe { [string]$hjob.JobType }
        if (-not $htype) { $htype = '(unreadable)' }
        if (-not $hiddenByType.Contains($htype)) { $hiddenByType[$htype] = [pscustomobject]@{ Id = $hid; Job = $hjob; Count = 0 } }
        $hiddenByType[$htype].Count++
    }
    if ($hiddenMissing.Count -gt 0) {
        [void]$probe.AppendLine("-- CBackupJob.Get returned nothing for $(Format-Count $hiddenMissing.Count 'hidden job')")
        [void]$probe.AppendLine("-- CBackupJob.Get($($hiddenMissing[0])): none")
    }
    foreach ($htype in $hiddenByType.Keys) {
        $first = $hiddenByType[$htype]
        [void]$probe.AppendLine("-- JobType ${htype}: $(Format-Count $first.Count 'hidden job')")
        $hparent = $ownParentJobIdCache[$first.Id]
        $hjob = $first.Job
        [void]$probe.AppendLine("-- CBackupJob.Get($($first.Id))  (OwnParentJobId $(if ($hparent) { $hparent } else { '(empty)' }), $(Get-Safe { $hjob.GetType().FullName }))")
        [void]$probe.AppendLine((Get-Safe { $hjob | Format-ProbeDump }))
    }
}

Invoke-ProbeSection 'Repository space and used space' {
    # CapacityBytes and FreeBytes come from GetContainer().CachedTotalSpace/CachedFreeSpace. The
    # console's Used Space column has no known source yet: it is not capacity minus free (a dedupe
    # appliance shows far more used than its disk holds, and an object repository with no size limit
    # shows N/A capacity but still a used figure). Dumped for one repository of each Type: its
    # container, both sizes, and every property or method whose name holds Used, Space, Size or
    # Capacity on the repository, its Info and its container.
    $spaceRepos = [System.Collections.Generic.List[object]]::new()
    foreach ($r in @(Get-Safe { Get-VBRBackupRepository -WarningAction SilentlyContinue })) { if ($null -ne $r) { $spaceRepos.Add($r) } }
    foreach ($so in @(Get-Safe { Get-VBRBackupRepository -ScaleOut -WarningAction SilentlyContinue })) {
        foreach ($e in @(Get-Safe { $so.Extent })) { $er = Get-Safe { $e.Repository }; if ($null -ne $er) { $spaceRepos.Add($er) } }
    }
    foreach ($list in @($capacityExtentsBySobr.Values) + @($archiveExtentsBySobr.Values)) {
        foreach ($e in @($list)) { $er = Get-Safe { $e.Repository }; if ($null -ne $er) { $spaceRepos.Add($er) } }
    }
    foreach ($row in @($repoRows | Where-Object { $_.Kind -eq 'ArchiveRepository' })) {
        $ar = Get-Safe { [Veeam.Backup.Core.CBackupRepository]::Get([guid][string]$row.Id) }
        if ($null -ne $ar) { $spaceRepos.Add($ar) }
    }
    $seenTypes = @{}
    $pattern = 'Used|Space|Size|Capacity'
    foreach ($sr in $spaceRepos) {
        $t = [string](Get-Safe { $sr.Type })
        if ($seenTypes.ContainsKey($t) -or $seenTypes.Count -ge 10) { continue }
        $seenTypes[$t] = $true
        [void]$probe.AppendLine("==== Space: '$(Get-Safe { $sr.Name })' Type $t ($(Get-Safe { $sr.GetType().FullName }))")
        foreach ($src in @(@('repository', $sr), @('Info', (Get-Safe { $sr.Info })))) {
            if ($null -eq $src[1]) { continue }
            foreach ($p in @(Get-Safe { $src[1].PSObject.Properties } | Where-Object { $_.Name -match $pattern })) {
                [void]$probe.AppendLine(("  {0}.{1} = {2}" -f $src[0], $p.Name, (Get-Safe { [string]$p.Value })))
            }
            # Signatures, not calls: UpdateUsedSpace and UpdateSpaceInfo change state.
            $methods = @(Get-Safe { $src[1].GetType().GetMethods() } | Where-Object { $_.Name -match $pattern -and $_.Name -notlike 'get_*' } | ForEach-Object { [string]$_ } | Sort-Object -Unique)
            if ($methods.Count) { [void]$probe.AppendLine("  $($src[0]) methods: $($methods -join ', ')") }
        }
        $container = Get-Safe { $sr.GetContainer() }
        [void]$probe.AppendLine("-- GetContainer() ($(Get-Safe { $container.GetType().FullName }))")
        if ($null -ne $container) {
            [void]$probe.AppendLine((Get-Safe { $container | Format-ProbeDump }))
            foreach ($sz in 'CachedTotalSpace', 'CachedFreeSpace') {
                [void]$probe.AppendLine("-- $sz")
                [void]$probe.AppendLine((Get-Safe { $container.$sz | Format-ProbeDump }))
            }
            [void]$probe.AppendLine("-- container Info ($(Get-Safe { $container.Info.GetType().FullName }))")
            [void]$probe.AppendLine((Get-Safe { $container.Info | Format-ProbeDump }))
            $cMethods = @(Get-Safe { $container.GetType().GetMethods() } | Where-Object { $_.Name -match $pattern } | ForEach-Object { $_.Name } | Sort-Object -Unique)
            if ($cMethods.Count) { [void]$probe.AppendLine("  container methods: $($cMethods -join ', ')") }
        }
    }
}

# The raw child backups behind the Backups rows (S3, #80): for each backup sample above
# ([JobType|JobLinkState]), the first child of that sample's backup, from the same child calls as
# the rows (Get-ChildBackupMap), with CBackup.BackupPlatform under its own heading, which tells
# hypervisor plug-in, Kasten and public cloud backups apart (#48). A sample with no child says so,
# and one whose child calls throw names the errors.
Invoke-ProbeSection 'Child backup samples' {
    $childSampleKeys = @($backupSamples.Keys | Sort-Object)
    $childSamples = [ordered]@{}
    foreach ($key in $childSampleKeys) { $childSamples[$key] = @((Get-ChildBackupMap $backupSamples[$key]).Values) }
    $withChild = @($childSampleKeys | Where-Object { $childSamples[$_].Count -gt 0 }).Count
    [void]$probe.AppendLine("==== Child backup samples: $withChild of $($childSampleKeys.Count) backup samples have a child backup")
    foreach ($key in $childSampleKeys) {
        $parentName = Get-Safe { [string]$backupSamples[$key].Name }
        $kids = $childSamples[$key]
        if ($kids.Count -eq 0) {
            # Get-ChildBackupMap swallows a throw, so ask again to tell "no child" from "unreadable".
            $childErrors = @()
            $sampleBackup = $backupSamples[$key]
            try { $null = $sampleBackup.GetAllChildBackupsIncludingThis() } catch { $childErrors += "GetAllChildBackupsIncludingThis threw: $($_.Exception.Message)" }
            try { $null = $sampleBackup.FindChildBackups() } catch { $childErrors += "FindChildBackups threw: $($_.Exception.Message)" }
            if ($childErrors.Count -gt 0) {
                [void]$probe.AppendLine("==== Child backup sample [JobType|JobLinkState] = ${key}: child backups could not be read  (parent '$parentName'): $($childErrors -join '; ')")
            } else {
                [void]$probe.AppendLine("==== Child backup sample [JobType|JobLinkState] = ${key}: no child backup  (parent '$parentName')")
            }
            continue
        }
        [void]$probe.AppendLine("==== Child backup sample [JobType|JobLinkState] = $key  (parent '$parentName', $(Format-Count $kids.Count 'child backup'))")
        $child = $kids[0]
        [void]$probe.AppendLine("-- $childBackupsPath[0]")
        [void]$probe.AppendLine(($child | Format-ProbeDump))
        $null = Write-ProbeRead "$childBackupsPath[0].BackupPlatform" { $child.BackupPlatform }
    }
}

# The raw object behind a Locked Backups row (S5, #80): how many locked imported backups
# Get-VBREncryptedBackup returned, and the first, dumped whole. Read without Get-Safe, so a read
# that throws fails this section rather than reading as none.
Invoke-ProbeSection 'Locked backup sample' {
    $lockedAll = @(Get-VBREncryptedBackup -WarningAction SilentlyContinue -ErrorAction Stop | Where-Object { $null -ne $_ })
    if ($lockedAll.Count -eq 0) {
        [void]$probe.AppendLine('==== Locked backup sample: Get-VBREncryptedBackup returned 0 locked backups, none to dump')
    } else {
        [void]$probe.AppendLine("==== Locked backup sample: Get-VBREncryptedBackup returned $(Format-Count $lockedAll.Count 'locked backup')")
        [void]$probe.AppendLine('-- Get-VBREncryptedBackup[0]')
        [void]$probe.AppendLine(($lockedAll[0] | Format-ProbeDump))
    }
}

Invoke-ProbeSection 'Backup server OS (#24)' {
    # Find the backup server's own host record and read its OS through GetPhysicalHost().
    # Its Type is Local on Windows but Linux on the appliance, so try every lookup and compare.
    # Research: docs/research/backup-server-os.md on branch research/backup-server-os (#24).
    $bsHostId = '6745a759-2205-4cd2-b172-8ec8f7e60ef8'
    [void]$probe.AppendLine('==== Backup server: Get-VBRBackupServerInfo')
    [void]$probe.AppendLine((Get-Safe { $serverInfo | Format-ProbeDump }))
    $bsAll = @(Get-Safe { Get-VBRServer -WarningAction SilentlyContinue } | Where-Object { $null -ne $_ })
    [void]$probe.AppendLine("==== Backup server: Get-VBRServer returned $($bsAll.Count) servers; types: " + ((@($bsAll | ForEach-Object { Get-Safe { [string]$_.Type } }) | Group-Object | ForEach-Object { "$($_.Name)=$($_.Count)" }) -join ', '))
    [void]$probe.AppendLine("-- fixed host Id present in the list: $(@($bsAll | Where-Object { (Get-Safe { [string]$_.Id }) -eq $bsHostId }).Count -gt 0)")
    $bsCandidates = [ordered]@{
        'ById'          = Get-Safe { $bsAll | Where-Object { [string]$_.Id -eq $bsHostId } | Select-Object -First 1 }
        'ByName'        = Get-Safe { $bsAll | Where-Object { [string]$_.Name -eq [string]$serverInfo.Name } | Select-Object -First 1 }
        'LocalhostCmd'  = Get-Safe { Get-VBRLocalhost -WarningAction SilentlyContinue }
        'TypeBackupSrv' = Get-Safe { Get-VBRServer -Type BackupServer -WarningAction SilentlyContinue }
    }
    foreach ($k in $bsCandidates.Keys) {
        $h = @($bsCandidates[$k]) | Where-Object { $null -ne $_ } | Select-Object -First 1
        [void]$probe.AppendLine(("==== Backup server host [{0}]: type {1} | Id {2} | Type {3} | same Id as ById: {4}" -f $k,
            (Get-Safe { $h.GetType().FullName }), (Get-Safe { [string]$h.Id }), (Get-Safe { [string]$h.Type }),
            (Get-Safe { [string]$h.Id -eq [string](@($bsCandidates['ById'])[0]).Id })))
        if ($null -eq $h) { continue }
        [void]$probe.AppendLine((Get-Safe { $h | Format-ProbeDump }))
        $ph = Get-Safe { @($h.GetPhysicalHost())[0] }
        [void]$probe.AppendLine("-- GetPhysicalHost(): type $(Get-Safe { $ph.GetType().FullName }), OsType type $(Get-Safe { $ph.OsType.GetType().FullName })")
        if ($null -ne $ph) {
            # BiosUuid is a hardware identifier: keep it out of the file, like AuxData* on points.
            [void]$probe.AppendLine((Get-Safe { $ph | Format-ProbeDump }))
            [void]$probe.AppendLine('-- UnixBasedOsInfo')
            [void]$probe.AppendLine((Get-Safe { $ph.UnixBasedOsInfo | Format-ProbeDump }))
            [void]$probe.AppendLine('-- OsWindowsVersion')
            [void]$probe.AppendLine((Get-Safe { $ph.OsWindowsVersion | Format-ProbeDump }))
        }
    }
}
# The raw objects behind the StorageFiles rows (S4, #81): one refused backup per JobType (PointsRead
# RefusedPlugin: application plug-in backups and plug-in backup copies, whose points VBR won't list),
# the backup, its first GetAllStorages() file and its first child backup, if any. A plug-in copy's
# files can sit on a child (13.2.0.193), so its child is dumped too. A hypervisor plug-in parent is
# refused with the same message but read through its children, so it isn't one (PointsRead Yes).
Invoke-ProbeSection 'Refused backup samples' {
    # The backups StorageFiles lists as refused: Backups rows ($bkById) whose PointsRead is RefusedPlugin.
    $refused = @(foreach ($rbId in @($bkById.Keys)) { if ($pointsReadById[$rbId] -eq 'RefusedPlugin') { $bkById[$rbId] } })
    $refusedByType = [ordered]@{}
    foreach ($rb in $refused) {
        $rtype = [string](Get-Safe { [string]$rb.JobType })
        if (-not $refusedByType.Contains($rtype)) { $refusedByType[$rtype] = $rb }
    }
    [void]$probe.AppendLine("==== Refused backup samples: $($refusedByType.Count) of $($refused.Count) refused backups")
    foreach ($rtype in $refusedByType.Keys) {
        $rb = $refusedByType[$rtype]
        [void]$probe.AppendLine("==== Refused backup sample [JobType] = $rtype  (backup '$(Get-Safe { [string]$rb.Name })')")
        [void]$probe.AppendLine('-- CBackup')
        [void]$probe.AppendLine(($rb | Format-ProbeDump))
        $null = Write-ProbeRead 'CBackup.GetAllStorages()' { $rb.GetAllStorages() } -FirstOfList
        $rbChild = @((Get-ChildBackupMap $rb).Values) | Select-Object -First 1
        if ($null -eq $rbChild) { [void]$probe.AppendLine("-- ${childBackupsPath}: none") }
        else {
            [void]$probe.AppendLine("-- $childBackupsPath[0]")
            [void]$probe.AppendLine(($rbChild | Format-ProbeDump))
        }
    }
}
# The raw objects behind the BackupServer row (S6, #81): Get-VBRBackupServerInfo, the host record
# the Backup server region chose ($bsHost, not looked up again), and its GetPhysicalHost() with the
# UnixBasedOsInfo the OS columns read. A host that wasn't found, or a GetPhysicalHost() that
# throws, is named rather than left out.
Invoke-ProbeSection 'Backup server sample' {
    [void]$probe.AppendLine('==== Backup server sample')
    [void]$probe.AppendLine('-- Get-VBRBackupServerInfo')
    [void]$probe.AppendLine((Get-Safe { $serverInfo | Format-ProbeDump }))
    if ($null -eq $bsHost) {
        [void]$probe.AppendLine('-- Get-VBRServer, Get-VBRLocalhost: no backup server host found (fixed host Id, Get-VBRLocalhost, name match on Get-VBRBackupServerInfo.Name)')
        return
    }
    [void]$probe.AppendLine("-- $bsHostSource")
    [void]$probe.AppendLine(($bsHost | Format-ProbeDump))
    $bsSamplePhys = Write-ProbeRead "$bsHostSource.GetPhysicalHost()" { @($bsHost.GetPhysicalHost())[0] }
    if ($null -ne $bsSamplePhys) {
        [void]$probe.AppendLine("-- $bsHostSource.GetPhysicalHost().UnixBasedOsInfo")
        [void]$probe.AppendLine((Get-Safe { $bsSamplePhys.UnixBasedOsInfo | Format-ProbeDump }))
    }
}
Set-Content -Path $probeTxt -Value $probe.ToString() -Encoding UTF8
Write-Log ("Probe dump written in {0:N1}s." -f ((Get-Date) - $probeStarted).TotalSeconds)
#endregion

$summary = $rows | Group-Object RepositoryName | ForEach-Object {
    # BackupSizeBytes is the whole file's size, repeated on every point in that file: add each
    # file once, keyed as the offline scripts key it (StorageId, else BackupId + StorageFile,
    # else the point itself, so no size is dropped). Per repository: a file whose points sit
    # under two repositories counts in each.
    $fileBytes = @{}
    foreach ($point in $_.Group) {
        $fileKey = if ($point.StorageId) { $point.StorageId }
                   elseif ($point.StorageFile) { '{0}|{1}' -f $point.BackupId, $point.StorageFile }
                   else { $point.RestorePointId }
        if ($null -ne $point.BackupSizeBytes -or -not $fileBytes.ContainsKey($fileKey)) { $fileBytes[$fileKey] = $point.BackupSizeBytes }
    }
    $sizeBytes = [int64](($fileBytes.Values | Measure-Object -Sum).Sum)
    [pscustomobject]@{
        Repository   = $_.Name
        Points       = $_.Count
        OnPerf       = @($_.Group | Where-Object OnPerformanceTier).Count
        OnCapacity   = @($_.Group | Where-Object OnCapacityTier).Count
        OnArchive    = @($_.Group | Where-Object OnArchiveTier).Count
        Unavailable  = @($_.Group | Where-Object { $_.IsAvailable -eq $false }).Count
        Corrupted    = @($_.Group | Where-Object { $_.IsCorrupted -eq $true }).Count
        BackupSizeGB = [math]::Round($sizeBytes / 1GB, 1)
    }
}
$summary | Format-Table -AutoSize | Out-String | Write-Host
Write-Log ('Restore points by job link: ' + (($rows | Group-Object JobLinkState | ForEach-Object { "$($_.Name)=$($_.Count)" }) -join ', '))
Write-Log "Done. Send the contents of $OutputFolder back for analysis."

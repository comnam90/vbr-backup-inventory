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
      <OutputFolder>\Repositories_<server>_<timestamp>.csv    SOBRs/extents/repositories
      <OutputFolder>\Jobs_<server>_<timestamp>.csv            jobs, with enabled state
      <OutputFolder>\ObjectStorageRestorePoints_<server>_<timestamp>.csv
                                                              capacity/archive tier points
      <OutputFolder>\Probe_<server>_<timestamp>.txt           raw object dumps of a few
                                                              sample points (for review)
      <OutputFolder>\Log_<server>_<timestamp>.txt             warnings and progress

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
    Optional: limit collection to backups whose name matches (wildcards allowed).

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

#region Connect
Write-Log "Starting backup inventory against '$Server'. Output: $OutputFolder"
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

#region Repository map
# RepositoryId -> repository details; SOBR extents point back at their SOBR.
$repoById = @{}
$repoRows = [System.Collections.Generic.List[object]]::new()
$capacityExtentsBySobr = @{}
$archiveExtentsBySobr  = @{}

foreach ($r in @(Get-Safe { Get-VBRBackupRepository -WarningAction SilentlyContinue })) {
    if ($null -eq $r) { continue }
    $repoById[[string]$r.Id] = [pscustomobject]@{ Name = $r.Name; Kind = 'Repository'; Sobr = $null }
    $repoRows.Add([pscustomobject]@{ Kind = 'Repository'; Name = $r.Name; Id = $r.Id; Type = [string]$r.Type; Sobr = $null })
}

foreach ($sobr in @(Get-Safe { Get-VBRBackupRepository -ScaleOut -WarningAction SilentlyContinue })) {
    if ($null -eq $sobr) { continue }
    $sobrId = [string]$sobr.Id
    # SOBR entries win over a same-Id plain repository entry.
    $repoById[$sobrId] = [pscustomobject]@{ Name = $sobr.Name; Kind = 'SOBR'; Sobr = $sobr.Name; SobrId = $sobrId }
    $repoRows.Add([pscustomobject]@{ Kind = 'SOBR'; Name = $sobr.Name; Id = $sobr.Id; Type = 'ScaleOut'; Sobr = $sobr.Name })

    # Extents are keyed by both the extent Id and its repository Id, and point back at the
    # SOBR, so a backup whose RepositoryId names an extent still resolves to its SOBR.
    foreach ($ext in @(Get-Safe { $sobr.Extent })) {
        if ($null -eq $ext) { continue }
        $repoRows.Add([pscustomobject]@{ Kind = 'PerformanceExtent'; Name = $ext.Repository.Name; Id = $ext.Id; Type = [string]$ext.Repository.Type; Sobr = $sobr.Name })
        foreach ($k in @([string]$ext.Id, [string](Get-Safe { $ext.Repository.Id }))) {
            if ($k -and $k -ne $sobrId) { $repoById[$k] = [pscustomobject]@{ Name = $ext.Repository.Name; Kind = 'PerformanceExtent'; Sobr = $sobr.Name; SobrId = $sobrId } }
        }
    }

    $cap = @(Get-Safe { Get-VBRCapacityExtent -Repository $sobr -WarningAction SilentlyContinue } | Where-Object { $_ })
    $capacityExtentsBySobr[$sobrId] = $cap
    foreach ($c in $cap) {
        $repoRows.Add([pscustomobject]@{ Kind = 'CapacityExtent'; Name = $c.Repository.Name; Id = $c.Id; Type = [string]$c.Repository.Type; Sobr = $sobr.Name })
        foreach ($k in @([string]$c.Id, [string](Get-Safe { $c.Repository.Id }))) {
            if ($k -and $k -ne $sobrId) { $repoById[$k] = [pscustomobject]@{ Name = $c.Repository.Name; Kind = 'CapacityExtent'; Sobr = $sobr.Name; SobrId = $sobrId } }
        }
    }

    $arch = @(Get-Safe { Get-VBRArchiveExtent -Repository $sobr -WarningAction SilentlyContinue } | Where-Object { $_ })
    $archiveExtentsBySobr[$sobrId] = $arch
    foreach ($a in $arch) {
        $repoRows.Add([pscustomobject]@{ Kind = 'ArchiveExtent'; Name = $a.Repository.Name; Id = $a.Id; Type = [string]$a.Repository.ArchiveType; Sobr = $sobr.Name })
        foreach ($k in @([string]$a.Id, [string](Get-Safe { $a.Repository.Id }))) {
            if ($k -and $k -ne $sobrId) { $repoById[$k] = [pscustomobject]@{ Name = $a.Repository.Name; Kind = 'ArchiveExtent'; Sobr = $sobr.Name; SobrId = $sobrId } }
        }
    }
}
Export-InventoryCsv $repoRows $repoCsv @('Kind', 'Name', 'Id', 'Type', 'Sobr')
Write-Log "Mapped $($repoRows.Count) repositories/extents."
#endregion

#region Jobs
# Every job the server knows about, so each backup can be checked for a live job link.
# A backup whose JobId is empty or names no existing job is what the console shows under
# Disk (Imported) or Orphaned: nothing applies retention to it any more.
$jobById     = @{}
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

$jobQueries = [ordered]@{
    'CBackupJob.GetAll'             = { [Veeam.Backup.Core.CBackupJob]::GetAll() }
    'Get-VBRJob'                    = { Get-VBRJob -WarningAction SilentlyContinue }
    'Get-VBRBackupCopyJob'          = { Get-VBRBackupCopyJob -WarningAction SilentlyContinue }
    'Get-VBRComputerBackupJob'      = { Get-VBRComputerBackupJob -WarningAction SilentlyContinue }
    'Get-VBRComputerBackupCopyJob'  = { Get-VBRComputerBackupCopyJob -WarningAction SilentlyContinue }
    'Get-VBRUnstructuredBackupJob'  = { Get-VBRUnstructuredBackupJob -WarningAction SilentlyContinue }
    'Get-VBRNASBackupCopyJob'       = { Get-VBRNASBackupCopyJob -WarningAction SilentlyContinue }
    'Get-VBRPluginJob'              = { Get-VBRPluginJob -WarningAction SilentlyContinue }
}
foreach ($src in $jobQueries.Keys) {
    $found = $null
    try { $found = @(& $jobQueries[$src] | Where-Object { $null -ne $_ }) } catch { continue }
    $jobSources.Add("$src=$($found.Count)")
    if ($found.Count -gt 0) { $jobSamples[$src] = $found[0] }
    foreach ($j in $found) {
        $jid = Get-Safe { [string]$j.Id }
        if (-not $jid -or $jid -eq [string][guid]::Empty -or $jobById.ContainsKey($jid)) { continue }
        $jobById[$jid] = [pscustomobject][ordered]@{
            JobId      = $jid
            JobName    = Get-Safe { [string]$j.Name }
            JobType    = Get-Safe { [string](Get-FirstProperty $j @('JobType', 'Type', 'TypeToString')) }
            # Schedule switched off = the job is disabled in the console.
            Enabled    = Get-Safe { $v = Get-FirstProperty $j @('IsScheduleEnabled', 'JobEnabled', 'IsEnabled', 'Enabled'); if ($null -ne $v) { [bool]$v } else { $null } }
            Source     = $src
        }
    }
}
$jobListLoaded = $jobById.Count -gt 0
$jobCsv = Join-Path $OutputFolder "Jobs_${safeServer}_$stamp.csv"
Export-InventoryCsv @($jobById.Values) $jobCsv @('JobId', 'JobName', 'JobType', 'Enabled', 'Source')
Write-Log ("Found {0} jobs ({1})." -f $jobById.Count, ($jobSources -join ', '))
if (-not $jobListLoaded) { Write-Log 'No jobs could be listed; JobLinkState will be Unknown.' 'WARNING' }
#endregion

#region Backups
$backups = @(Get-VBRBackup -WarningAction SilentlyContinue | Where-Object { $null -ne $_ })
if ($BackupName) {
    $backups = @($backups | Where-Object { $n = $_.Name; @($BackupName | Where-Object { $n -like $_ }).Count -gt 0 })
}
Write-Log "Found $($backups.Count) backups to process."
#endregion

#region Restore points
$seen = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
$rows = [System.Collections.Generic.List[object]]::new()
$probeSamples = @{}   # one sample per tier combination, dumped to the probe file
$i = 0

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
        if ($candidate -and $repoById.ContainsKey($candidate)) { $repoId = $candidate; $repoInfo = $repoById[$candidate]; break }
    }
    if ($repoInfo -and $repoInfo.Kind -ne 'SOBR' -and $repoInfo.SobrId) {
        $repoId   = $repoInfo.SobrId
        $repoInfo = $repoById[$repoId]
    }
    $isSobr = [bool]($repoInfo -and $repoInfo.Kind -eq 'SOBR')

    # Job link: NoJob = no JobId (imported, or detached from its job); JobNotFound = the
    # JobId names a job that no longer exists (deleted job, or a standalone agent's own job).
    $jobId   = Get-Safe { [string]$parent.JobId }
    $hasJob  = $jobId -and $jobId -ne [string][guid]::Empty
    $job     = if ($hasJob -and $jobById.ContainsKey($jobId)) { $jobById[$jobId] } else { $null }
    $linkState = if (-not $hasJob) { 'NoJob' }
                 elseif ($job) { 'Linked' }
                 elseif (-not $jobListLoaded) { 'Unknown' }
                 else { 'JobNotFound' }
    $jobType = Get-Safe { [string]$parent.JobType }
    $policyTag = Get-Safe { [string]$parent.BackupPolicyTag }
    if (-not $policyTag -or $policyTag -eq [string][guid]::Empty) { $policyTag = Get-Safe { [string]$Backup.BackupPolicyTag } }
    if ($policyTag -eq [string][guid]::Empty) { $policyTag = $null }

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
        JobId       = $jobId
        JobLinkState = $linkState
        JobExists   = if ($linkState -eq 'Unknown') { $null } else { [bool]$job }
        JobEnabled  = if ($job) { $job.Enabled } else { $null }
        # CBackup.IsImported (undocumented, lab-verified on VBR 13.1: True on an imported backup
        # with an all-zero JobId, False on a live per-machine child). Checked on the parent and
        # on the backup itself; blank only if neither exposes the property.
        # Job Id the backup was created under. Kept on an imported backup whose JobId is all
        # zeros (lab-verified for an agent policy), so it links imported sets to their origin job.
        BackupPolicyTag = $policyTag
        PolicyTagJobName = if ($policyTag -and $jobById.ContainsKey($policyTag)) { $jobById[$policyTag].JobName } else { $null }
        BackupIsImported = Get-Safe {
            $vals = @(foreach ($b in @($parent, $Backup)) { $v = Get-FirstProperty $b @('IsImported'); if ($null -ne $v) { [bool]$v } })
            if ($vals.Count -gt 0) { $vals -contains $true } else { $null }
        }
        Resolved    = [bool]$repoInfo
        RepoName    = if ($repoInfo) { $repoInfo.Name } else { 'Unknown (orphaned/imported?)' }
        IsSobr      = $isSobr
        CapExtents  = if ($isSobr) { @($capacityExtentsBySobr[$repoId]) } else { @() }
        ArchExtents = if ($isSobr) { @($archiveExtentsBySobr[$repoId]) } else { @() }
    }
}
$contextByBackupId = @{}
$backupSamples = @{}   # JobType|JobLinkState -> backup object, dumped to the probe file

foreach ($backup in $backups) {
    $i++
    Write-Progress -Activity 'Collecting restore points' -Status $backup.Name -PercentComplete (($i / [math]::Max($backups.Count, 1)) * 100)

    if (Get-Safe { [bool]$backup.IsTapeBackup }) { continue }

    $enumCtx = Resolve-BackupContext $backup

    $points = $null
    try {
        $points = @(Get-VBRRestorePoint -Backup $backup -WarningAction SilentlyContinue)
    } catch {
        Write-Log "Backup '$($backup.Name)' [$($backup.Id)] skipped, restore points could not be read: $($_.Exception.Message)" 'WARNING'
        continue
    }

    foreach ($rp in $points) {
        if ($null -eq $rp) { continue }
        $rpId = Get-Safe { [string]$rp.Id }
        if ($rpId -and -not $seen.Add($rpId)) { continue }   # parent backups can list children's points too

        # Label the point from the backup it belongs to, not the backup being enumerated:
        # Get-VBRRestorePoint -Backup can return other backups' points (seen on VBR 13.1.2,
        # where one orphaned parent returned thousands of points from many jobs).
        $pointBackupId = Get-Safe { [string]$rp.BackupId }
        $ctx = $enumCtx
        if ($pointBackupId -and $pointBackupId -ne [string]$backup.Id) {
            if (-not $contextByBackupId.ContainsKey($pointBackupId)) {
                $pb = Get-Safe { $rp.GetBackup() }
                $contextByBackupId[$pointBackupId] = if ($pb) { Resolve-BackupContext $pb } else { $null }
            }
            $pctx = $contextByBackupId[$pointBackupId]
            if ($pctx -and ($pctx.Resolved -or -not $enumCtx.Resolved)) { $ctx = $pctx }
        }
        $capExtents  = $ctx.CapExtents
        $archExtents = $ctx.ArchExtents

        $storage = $null
        try { $storage = $rp.GetStorage() } catch {
            Write-Log "Restore point '$($rp.Name)' ($rpId) in backup '$($backup.Name)': storage could not be read: $($_.Exception.Message)" 'WARNING'
        }

        $onPerf     = Get-Safe { [bool]$storage.IsContentInternal }
        $isExternal = Get-Safe { [bool]$storage.IsContentExternal }
        $onArchive  = Get-Safe { [bool]$storage.IsContentFrozen }

        # Capacity tier: a copied/moved point has a shadow storage on the capacity extent.
        $onCapacity = $false
        $capName    = $null
        if ($storage -and $capExtents.Count -gt 0) {
            foreach ($ct in $capExtents) {
                $shadow = Get-Safe { [Veeam.Backup.Core.CStorage]::FindShadowStorageByOriginalStorageId($storage.Id, $ct.Id) }
                if ($shadow -and (Get-Safe { $shadow.IsContentExternal })) {
                    $onCapacity = $true
                    $capName    = $ct.Repository.Name
                    break
                }
            }
        }
        # Content held externally is on a capacity tier even when the backup's SOBR (or its
        # capacity extent) could not be resolved.
        if (-not $onCapacity -and $isExternal -and -not $onArchive) { $onCapacity = $true }

        $archName = $null
        if ($onArchive -and $archExtents.Count -gt 0) { $archName = ($archExtents | ForEach-Object { $_.Repository.Name }) -join '; ' }

        $row = [pscustomobject][ordered]@{
            VbrServer          = $serverName
            JobName            = $ctx.JobName
            JobType            = $ctx.JobType
            JobId              = $ctx.JobId
            # Linked | NoJob (imported or detached) | JobNotFound (job deleted) | Unknown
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
            # The backup being enumerated when the point was found; differs from BackupId
            # when Get-VBRRestorePoint -Backup returned another backup's point.
            EnumeratedBackup   = $backup.Name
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
            BackupSizeBytes    = Get-Safe { [int64]$storage.Stats.BackupSize }
            # Data read before compression/dedupe; DataSize / BackupSize = overall reduction.
            DataSizeBytes      = Get-Safe { [int64]$storage.Stats.DataSize }
            # Stored as percentages (lab-verified, VBR 13.1): ratio = 100 / value, so 33 = 3.0x
            # dedupe and 64 = 1.56x compression, matching DataSize / BackupSize.
            DedupRatio         = Get-Safe { [int]$storage.Stats.DedupRatio }
            CompressRatio      = Get-Safe { [int]$storage.Stats.CompressRatio }
            SourceSizeBytes    = Get-Safe { [int64]$rp.ApproxSize }
            StorageFile        = Get-Safe { [string]$storage.FilePath }
        }
        $rows.Add($row)

        # Keep one sample per tier combination for the probe dump.
        $probeKey = '{0}|{1}|{2}|{3}|{4}' -f $onPerf, $onCapacity, $onArchive, $ctx.JobType, $ctx.Resolved
        if (-not $probeSamples.ContainsKey($probeKey) -and $probeSamples.Count -lt 16) {
            $probeSamples[$probeKey] = @{ Rp = $rp; Storage = $storage; Backup = $backup.Name }
        }
    }
}
Write-Progress -Activity 'Collecting restore points' -Completed
Export-InventoryCsv $rows $rpCsv
Write-Log "Exported $($rows.Count) restore points to $rpCsv"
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
try {
    foreach ($p in @(Get-VBRSOBRObjectStorageRestorePoint -WarningAction SilentlyContinue)) {
        if ($null -eq $p) { continue }
        $tier  = if (Get-Safe { $p.IsArchive }) { 'Archive' } elseif (Get-Safe { $p.IsCapacity }) { 'Capacity' } else { 'Unknown' }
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
    Write-Log "Get-VBRSOBRObjectStorageRestorePoint failed (not available in this VBR version?): $($_.Exception.Message)" 'WARNING'
}
Export-InventoryCsv $osRows $osCsv @('VbrServer', 'Tier', 'JobName', 'JobId', 'RepositoryName', 'SobrName', 'MatchedRestorePointId', 'RepositoryId', 'BackupId', 'WorkloadName', 'ObjectId', 'Id', 'CreationTimeUtc', 'PointType', 'IsCorrupted')
Write-Log ("Exported {0} capacity/archive tier points ({1} archive) to {2}" -f $osRows.Count, @($osRows | Where-Object { $_.Tier -eq 'Archive' }).Count, $osCsv)
#endregion

#region Probe dump
# Raw property dumps of a few sample points, so the tier flags and timestamps can be
# checked by hand against this environment. Also lists what Veeam reports as stored
# on capacity/archive extents via the documented cmdlet, for cross-checking counts.
$probe = [System.Text.StringBuilder]::new()
[void]$probe.AppendLine("VBR build: $vbrVersion")
foreach ($key in $probeSamples.Keys) {
    $s = $probeSamples[$key]
    [void]$probe.AppendLine("==== Sample [Perf|Cap|Arch|JobType] = $key  (backup '$($s.Backup)')")
    [void]$probe.AppendLine('-- Restore point')
    [void]$probe.AppendLine(($s.Rp | Format-List * | Out-String -Width 250))
    [void]$probe.AppendLine('-- Storage')
    [void]$probe.AppendLine(($s.Storage | Format-List * | Out-String -Width 250))
}
foreach ($tier in 'CapacityTier', 'ArchiveTier') {
    $args2 = @{ $tier = $true; WarningAction = 'SilentlyContinue' }
    $objPoints = @(Get-Safe { Get-VBRSOBRObjectStorageRestorePoint @args2 })
    [void]$probe.AppendLine("==== Get-VBRSOBRObjectStorageRestorePoint -$tier : $($objPoints.Count) points")
    if ($objPoints.Count -gt 0) {
        [void]$probe.AppendLine(($objPoints | Select-Object -First 2 | Format-List * | Out-String -Width 250))
    }
}
# Raw backup objects, one per job type and link state: shows whether an explicit
# imported/orphaned flag exists on this build.
foreach ($key in $backupSamples.Keys) {
    [void]$probe.AppendLine("==== Backup sample [JobType|JobLinkState] = $key")
    [void]$probe.AppendLine(($backupSamples[$key] | Format-List * | Out-String -Width 250))
}
# One job per source, to confirm which property holds the enabled state.
foreach ($src in $jobSamples.Keys) {
    [void]$probe.AppendLine("==== Job sample from $src")
    [void]$probe.AppendLine(($jobSamples[$src] | Format-List * | Out-String -Width 250))
}
# Shows which property on these backups (if any) matches a point's BackupId.
$osBackups = @(Get-Safe { Get-VBRSOBRObjectStorageBackup -WarningAction SilentlyContinue })
[void]$probe.AppendLine("==== Get-VBRSOBRObjectStorageBackup : $($osBackups.Count) backups")
if ($osBackups.Count -gt 0) {
    [void]$probe.AppendLine(($osBackups | Select-Object -First 2 | Format-List * | Out-String -Width 250))
}
Set-Content -Path $probeTxt -Value $probe.ToString() -Encoding UTF8
#endregion

$summary = $rows | Group-Object RepositoryName | ForEach-Object {
    [pscustomobject]@{
        Repository   = $_.Name
        Points       = $_.Count
        OnPerf       = @($_.Group | Where-Object OnPerformanceTier).Count
        OnCapacity   = @($_.Group | Where-Object OnCapacityTier).Count
        OnArchive    = @($_.Group | Where-Object OnArchiveTier).Count
        Unavailable  = @($_.Group | Where-Object { $_.IsAvailable -eq $false }).Count
        Corrupted    = @($_.Group | Where-Object { $_.IsCorrupted -eq $true }).Count
        BackupSizeGB = [math]::Round((($_.Group | Measure-Object BackupSizeBytes -Sum).Sum) / 1GB, 1)
    }
}
$summary | Format-Table -AutoSize | Out-String | Write-Host
Write-Log ('Restore points by job link: ' + (($rows | Group-Object JobLinkState | ForEach-Object { "$($_.Name)=$($_.Count)" }) -join ', '))
Write-Log "Done. Send the contents of $OutputFolder back for analysis."

# Mock data: jobs (Jobs_*.csv). CBackupJob.GetAll() is the main source; typed cmdlets add the
# job types it misses. Property names follow the lab notes: CBackupJob uses JobType and
# IsScheduleEnabled; typed jobs use Type/ApplicationType and JobEnabled/ScheduleEnabled.

# CBackupJob option tree (docs/vbr-sdk-notes.md "Job Settings"): Options.BackupStorageOptions
# holds short-term and deleted-items retention, Options.GfsPolicy the GFS switch and periods.
# -Gfs is @{ On = policy switch; Weekly/Monthly/Yearly = @(period switch, count) }; leave it
# out for an option tree without a GfsPolicy (unreadable GFS).
# Move-blocking settings (#32): Options.BackupTargetOptions (Algorithm, TransformFullToSyntethic
# (sic)), Options.GenerationPolicy.EnableCompactFull, BackupStorageOptions.StorageEncryptionEnabled
# and EnableFullBackup (active full). -NoTargetOptions leaves BackupTargetOptions out (unreadable).
function New-MockOptionTree {
    param([string]$RetentionType = 'Days', [int]$Days = 14, [int]$Cycles = 7,
          [bool]$DeletedOn = $false, [int]$DeletedDays = 14, [hashtable]$Gfs,
          [bool]$Encrypted = $false, [string]$Algorithm = 'Increment', [bool]$SyntheticOn = $true,
          [bool]$ActiveFullOn = $false, [bool]$CompactOn = $false, [switch]$NoTargetOptions)
    $storage = [pscustomobject][ordered]@{
        RetentionType = $RetentionType; RetainCycles = $Cycles; RetainDaysToKeep = $Days
        RetainDays = $DeletedDays; EnableDeletedVmDataRetention = $DeletedOn; StorageEncryptionEnabled = $Encrypted
        EnableFullBackup = $ActiveFullOn
    }
    $o = [pscustomobject][ordered]@{
        BackupStorageOptions = $storage
        GenerationPolicy     = [pscustomobject][ordered]@{ EnableCompactFull = $CompactOn }
    }
    if (-not $NoTargetOptions) {
        $o | Add-Member -NotePropertyName BackupTargetOptions -NotePropertyValue ([pscustomobject][ordered]@{
            Algorithm = $Algorithm; TransformFullToSyntethic = $SyntheticOn; TransformToSyntheticFull = $SyntheticOn
        })
    }
    if ($Gfs) {
        $period = { param($p, $unit) [pscustomobject]@{ IsEnabled = [bool]$p[0]; ("KeepBackupsForNumberOf$unit") = [int]$p[1] } }
        $o | Add-Member -NotePropertyName GfsPolicy -NotePropertyValue ([pscustomobject][ordered]@{
            IsEnabled = [bool]$Gfs.On
            Weekly    = & $period $Gfs.Weekly 'Weeks'
            Monthly   = & $period $Gfs.Monthly 'Months'
            Yearly    = & $period $Gfs.Yearly 'Years'
        })
    }
    $o
}

function New-MockCBackupJob {
    param([string]$Id, [string]$Name, [string]$JobType, [bool]$Enabled = $true, [hashtable]$Extra, $Options)
    if (-not $Options) { $Options = New-MockOptionTree -Gfs @{ On = $false; Weekly = @($false, 1); Monthly = @($false, 1); Yearly = @($false, 1) } }
    $j = [pscustomobject][ordered]@{
        Id                   = [guid]$Id
        Name                 = $Name
        JobType              = $JobType
        TypeToString         = $JobType
        IsScheduleEnabled    = $Enabled
        Options              = $Options
        # The three option-tree paths hold identical values on a real server.
        BackupStorageOptions = $Options.BackupStorageOptions
    }
    if ($Extra) { foreach ($k in $Extra.Keys) { $j | Add-Member -NotePropertyName $k -NotePropertyValue $Extra[$k] -Force } }
    Add-MockMethod $j 'GetOptions' { [pscustomobject]@{ BackupStorageOptions = $this.BackupStorageOptions } }
    Add-MockMethod $j 'GetObjectsInJob' { @() }
    $j
}

# Copy and target settings (#32, #33): Info.TargetRepositoryId (the SOBR's Id for a SOBR target)
# and ScheduleOptions.OptionsContinuous.Enabled (continuous = Immediate), as in the lab dumps.
function New-MockJobInfo { param([string]$RepoId) [pscustomobject]@{ TargetRepositoryId = [guid]$RepoId } }
function New-MockSchedule { param([bool]$Continuous) [pscustomobject]@{ OptionsContinuous = [pscustomobject]@{ Enabled = $Continuous; IsContinuousLocally = $false } } }

# Job-VM-Daily is also listed by Get-VBRJob: the collector keeps the first source only.
# GFS policy on: weekly 4 and monthly 12 on, yearly switched off (count 3 is filler).
# Encrypted, incremental with synthetic fulls, compact full on.
# Targets SOBR-Main: TargetRepositoryId is the SOBR's Id.
$null = Add-MockJob (New-MockCBackupJob $ids.JobVm 'Job-VM-Daily' 'Backup' -Extra @{ TypeToString = 'VMware Backup'; Info = New-MockJobInfo $ids.Sobr } -Options (New-MockOptionTree -Encrypted $true -CompactOn $true -Days 14 -Cycles 7 -DeletedOn $true -DeletedDays 30 -Gfs @{ On = $true; Weekly = @($true, 4); Monthly = @($true, 12); Yearly = @($false, 3) })) -Typed 'Get-VBRJob'
# Restore-point retention (Cycles), and a weekly flag left on under a GFS policy switched off.
# Copy job: no backup method or synthetic full setting; compact full read from the tree.
# Sources: a live job and a deleted one; SOBR-Main and a repository that no longer exists.
# Its continuous flag says Immediate, but Get-VBRBackupCopyJob's Mode (Periodic) wins.
$null = Add-MockJob (New-MockCBackupJob $ids.JobCopy 'Job-Copy-01' 'SimpleBackupCopyPolicy' $false @{
    LinkedJobIds = @([guid]$ids.JobVm, [guid]$ids.JobDeleted); LinkedRepositoryIds = @([guid]$ids.Sobr, [guid]$ids.RepoMissing)
    Info = New-MockJobInfo $ids.RepoCopy; ScheduleOptions = New-MockSchedule $true } -Options (New-MockOptionTree -RetentionType 'Cycles' -Days 21 -Cycles 10 -Gfs @{ On = $false; Weekly = @($true, 8); Monthly = @($false, 2); Yearly = @($false, 1) }))
# Option tree without a GfsPolicy: GFS unreadable, short-term retention still read.
# No synthetic and no active full: forever forward incremental.
# Its target repository is gone: the Id is kept, the name is empty.
$null = Add-MockJob (New-MockCBackupJob $ids.JobAhv 'Job-AHV-01' 'VmbApiPolicyTempJob' $true @{ TypeToString = 'Nutanix AHV Backup'; Info = New-MockJobInfo $ids.RepoMissing } -Options (New-MockOptionTree -Days 9 -Cycles 7 -SyntheticOn $false))
# Proxmox hypervisor plug-in job: GetAll only, retention in the same option tree as a VM job.
$null = Add-MockJob (New-MockCBackupJob $ids.JobProxmox 'Job-Proxmox-01' 'VmbApiPolicyTempJob' $true @{ TypeToString = 'Proxmox Backup' } -Options (New-MockOptionTree -Days 21 -Cycles 7 -Gfs @{ On = $true; Weekly = @($false, 1); Monthly = @($true, 3); Yearly = @($false, 1) }))
# A job GetAll() doesn't return but CBackupJob::Get(Id) finds: the former job of a detached backup.
$null = Add-MockJob (New-MockCBackupJob $ids.JobFormer 'Job-VM-Former' 'Backup' -Options (New-MockOptionTree -Days 5 -Cycles 7 -Gfs @{ On = $true; Weekly = @($true, 2); Monthly = @($false, 6); Yearly = @($true, 1) })) -NotInGetAll
# Agent job listed by GetAll and by Get-VBRComputerBackupJob (separate objects, same Id).
# Its tree has no BackupTargetOptions (method unreadable) and says synthetic full on; the
# agent's own options say synthetic off and compact on, and those win.
$null = Add-MockJob (New-MockCBackupJob $ids.JobAgentManaged 'Job-Agent-Managed-01' 'EpAgentBackup' -Extra @{ Info = New-MockJobInfo $ids.RepoLocal } -Options (New-MockOptionTree -NoTargetOptions -SyntheticOn $true -Days 30 -Cycles 7 -Gfs @{ On = $true; Weekly = @($false, 2); Monthly = @($false, 6); Yearly = @($true, 5) }))
$null = Add-MockTypedJob 'Get-VBRComputerBackupJob' ([pscustomobject][ordered]@{ Id = [guid]$ids.JobAgentManaged; Name = 'Job-Agent-Managed-01'; Type = 'Windows'; JobEnabled = $true; Mode = 'ManagedByBackupServer'
    SyntheticFullOptions = [pscustomobject]@{ Enabled = $false }; CompactFullOptions = [pscustomobject]@{ Enabled = $true } })
# Replica: retention columns don't apply. Its TargetRepositoryId is the empty Guid.
$null = Add-MockJob (New-MockCBackupJob $ids.JobReplica 'Job-Replica-01' 'Replica' -Extra @{ Info = New-MockJobInfo ([guid]::Empty) } -Options (New-MockOptionTree -RetentionType 'Cycles' -Cycles 3))
# NAS job listed first by GetAll with the wrong option-tree value (7 days); the NAS cmdlet
# returns its own object with the real retention (28 days, long-term 3 years on).
# Its Info.TargetRepositoryId names no repository (seen on a NasBackup job, 13.2.0.193); the
# NAS cmdlet's ShortTermBackupRepository (a CBackupRepository) is the real target.
$null = Add-MockJob (New-MockCBackupJob $ids.JobNas 'Job-NAS-01' 'NasBackup' -Options (New-MockOptionTree -Days 7 -Cycles 7) `
    -Extra @{ Info = New-MockJobInfo 'a1000000-0000-0000-0000-0000000000fd' })
$null = Add-MockTypedJob 'Get-VBRUnstructuredBackupJob' ([pscustomobject][ordered]@{
    Id = [guid]$ids.JobNas; Name = 'Job-NAS-01'
    ShortTermBackupRepository = [pscustomobject]@{ Id = [guid]$ids.RepoLocal; Name = 'Repo-Local-01' }
    ShortTermRetentionType = 'Daily'; ShortTermRetentionPeriod = 28
    LongTermRetentionPeriodEnabled = $true; LongTermRetentionType = 'Yearly'; LongTermRetentionPeriod = 3
})
# NAS job only the NAS cmdlet lists, long-term off: its type and period are filler (Yearly, 3).
$null = Add-MockTypedJob 'Get-VBRUnstructuredBackupJob' (New-MockObject ([ordered]@{
    Id = [guid]$ids.JobNasOnly; Name = 'Job-NAS-03'
    ShortTermBackupRepository = [pscustomobject]@{ Id = [guid]$ids.RepoCopy; Name = 'Repo-Copy-01' }
    ShortTermRetentionType = 'Daily'; ShortTermRetentionPeriod = 60
    LongTermRetentionPeriodEnabled = $false; LongTermRetentionType = 'Yearly'; LongTermRetentionPeriod = 3
}))
# NAS job the NAS cmdlet doesn't return: its retention can't be read (the option tree is wrong).
$null = Add-MockJob (New-MockCBackupJob $ids.JobNasMissing 'Job-NAS-02' 'NasBackup' -Options (New-MockOptionTree -Days 7 -Cycles 7))

# Typed-only agent job: synthetic full on; CompactFullOptions blank (as on a lab agent-managed job).
# Managed by the agent (13.2.0.193 agents lab).
$null = Add-MockTypedJob 'Get-VBRComputerBackupJob' ([pscustomobject][ordered]@{ Id = [guid]$ids.JobAgent; Name = 'Job-Agent-01'; Type = 'Windows'; JobEnabled = $true; Mode = 'ManagedByAgent'
    SyntheticFullOptions = [pscustomobject]@{ Enabled = $true }; CompactFullOptions = $null })
# VBR-managed application policy, and the per-host plug-in job it creates (backups link to that one).
# GFSOptions: weekly 2 on; monthly switched off (count 6 is filler); yearly off.
$null = Add-MockTypedJob 'Get-VBRApplicationBackupJob' ([pscustomobject][ordered]@{
    Id = [guid]$ids.JobSqlPolicy; Name = 'Policy-SQL-01'; ApplicationType = 'MSSQL'; ScheduleEnabled = $true; RetentionPolicy = 14
    GFSOptions = [pscustomobject][ordered]@{
        WeeklyOptions  = [pscustomobject]@{ RetentionPeriod = 2 }
        MonthlyOptions = [pscustomobject]@{ RetentionPeriod = 6 }
        YearlyOptions  = [pscustomobject]@{ RetentionPeriod = 1 }
        WeeklyGFSEnabled = $true; MonthlyGFSEnabled = $false; YearlyGFSEnabled = $false
    }
})
$null = Add-MockTypedJob 'Get-VBRPluginJob' ([pscustomobject][ordered]@{ Id = [guid]$ids.JobSqlHost; Name = 'Policy-SQL-01\host-sql-01 db backup (Repo-Local-01)'; Type = 'MSSQLPluginBackup'; IsStandalone = $false; IsEnabled = $true })

# --- Backup copy jobs (#33) ---
# Job-Copy-01's VBRBackupCopyJob: Mode Periodic (wins over the continuous flag), target Repo-Copy-01.
$null = Add-MockTypedJob 'Get-VBRBackupCopyJob' (New-MockObject ([ordered]@{
    Id = [guid]$ids.JobCopy; Name = 'Job-Copy-01'; Type = 'SimpleBackupCopyPolicy'; JobEnabled = $false; Mode = 'Periodic'
    TargetRepository = [pscustomobject]@{ Id = [guid]$ids.RepoCopy; Name = 'Repo-Copy-01' }
    # The Jobs columns use it when a copy job has no option tree; this one has, so only the probe dumps it.
    StorageOptions = [pscustomobject]@{ EncryptionEnabled = $false }
}))
# Worker job only GetAll lists (Get-VBRBackupCopyJob never returns workers): mode from the
# continuous flag (Immediate). No LinkedRepositoryIds: the repository lists can't be read.
$null = Add-MockJob (New-MockCBackupJob $ids.JobCopyWorker 'Job-Copy-01\Worker' 'SimpleBackupCopyParentWorker' $true @{
    LinkedJobIds = @([guid]$ids.JobAgentManaged); Info = New-MockJobInfo $ids.RepoCopy; ScheduleOptions = New-MockSchedule $true })
# Legacy periodic copy job (BackupSync): sources from Get-VBRLegacyBackupCopySourceJob, not
# LinkedJobIds; LegacyPeriodic whatever the continuous flag says.
$null = Add-MockJob (New-MockCBackupJob $ids.JobCopyLegacy 'Job-Copy-Legacy-01' 'BackupSync' $true @{
    Info = New-MockJobInfo $ids.RepoCopy; ScheduleOptions = New-MockSchedule $true })
$global:MockVbr.LegacyCopySources[([string][guid]$ids.JobCopyLegacy)] = @(
    New-MockObject ([ordered]@{ Id = [guid]$ids.JobVm; Name = 'Job-VM-Daily'; JobType = 'Backup' }))
# Copy job with no typed object, schedule, Info or source lists: every copy and target cell
# is unreadable (empty) and the run completes.
$null = Add-MockJob (New-MockCBackupJob $ids.JobCopyBlank 'Job-Copy-02' 'SimpleBackupCopyPolicy' $true)

# --- Tape (spec #27: typed cmdlets cover tape jobs) ---
# A backup-to-tape job: CBackupJob.GetAll() doesn't return tape jobs (docs/vbr-sdk-notes.md,
# Listing jobs), so only Get-VBRTapeJob lists it. Type and Enabled as the VBRTapeJob docs name
# them (TBC: no lab run yet, #22). Retention, move and copy settings don't apply.
$null = Add-MockTypedJob 'Get-VBRTapeJob' ([pscustomobject][ordered]@{ Id = [guid]$ids.JobTape; Name = 'Tape-Weekly'; Type = 'BackupToTape'; Enabled = $true })

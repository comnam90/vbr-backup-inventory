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

# Job-VM-Daily is also listed by Get-VBRJob: the collector keeps the first source only.
# GFS policy on: weekly 4 and monthly 12 on, yearly switched off (count 3 is filler).
# Encrypted, incremental with synthetic fulls, compact full on.
$null = Add-MockJob (New-MockCBackupJob $ids.JobVm 'Job-VM-Daily' 'Backup' -Options (New-MockOptionTree -Encrypted $true -CompactOn $true -Days 14 -Cycles 7 -DeletedOn $true -DeletedDays 30 -Gfs @{ On = $true; Weekly = @($true, 4); Monthly = @($true, 12); Yearly = @($false, 3) })) -Typed 'Get-VBRJob'
# Restore-point retention (Cycles), and a weekly flag left on under a GFS policy switched off.
# Copy job: no backup method or synthetic full setting; compact full read from the tree.
$null = Add-MockJob (New-MockCBackupJob $ids.JobCopy 'Job-Copy-01' 'SimpleBackupCopyPolicy' $false @{ LinkedJobIds = @([guid]$ids.JobVm); LinkedRepositoryIds = @([guid]$ids.Sobr) } -Options (New-MockOptionTree -RetentionType 'Cycles' -Days 21 -Cycles 10 -Gfs @{ On = $false; Weekly = @($true, 8); Monthly = @($false, 2); Yearly = @($false, 1) }))
# Option tree without a GfsPolicy: GFS unreadable, short-term retention still read.
# No synthetic and no active full: forever forward incremental.
$null = Add-MockJob (New-MockCBackupJob $ids.JobAhv 'Job-AHV-01' 'VmbApiPolicyTempJob' $true @{ TypeToString = 'Nutanix AHV Backup' } -Options (New-MockOptionTree -Days 9 -Cycles 7 -SyntheticOn $false))
# Proxmox hypervisor plug-in job: GetAll only, retention in the same option tree as a VM job.
$null = Add-MockJob (New-MockCBackupJob $ids.JobProxmox 'Job-Proxmox-01' 'VmbApiPolicyTempJob' $true @{ TypeToString = 'Proxmox Backup' } -Options (New-MockOptionTree -Days 21 -Cycles 7 -Gfs @{ On = $true; Weekly = @($false, 1); Monthly = @($true, 3); Yearly = @($false, 1) }))
# A job GetAll() doesn't return but CBackupJob::Get(Id) finds: the former job of a detached backup.
$null = Add-MockJob (New-MockCBackupJob $ids.JobFormer 'Job-VM-Former' 'Backup' -Options (New-MockOptionTree -Days 5 -Cycles 7 -Gfs @{ On = $true; Weekly = @($true, 2); Monthly = @($false, 6); Yearly = @($true, 1) })) -NotInGetAll
# Agent job listed by GetAll and by Get-VBRComputerBackupJob (separate objects, same Id).
# Its tree has no BackupTargetOptions (method unreadable) and says synthetic full on; the
# agent's own options say synthetic off and compact on, and those win.
$null = Add-MockJob (New-MockCBackupJob $ids.JobAgentManaged 'Job-Agent-Managed-01' 'EpAgentBackup' -Options (New-MockOptionTree -NoTargetOptions -SyntheticOn $true -Days 30 -Cycles 7 -Gfs @{ On = $true; Weekly = @($false, 2); Monthly = @($false, 6); Yearly = @($true, 5) }))
$null = Add-MockTypedJob 'Get-VBRComputerBackupJob' ([pscustomobject][ordered]@{ Id = [guid]$ids.JobAgentManaged; Name = 'Job-Agent-Managed-01'; Type = 'Windows'; JobEnabled = $true; Mode = 'ManagedByBackupServer'
    SyntheticFullOptions = [pscustomobject]@{ Enabled = $false }; CompactFullOptions = [pscustomobject]@{ Enabled = $true } })
# Replica: retention columns don't apply.
$null = Add-MockJob (New-MockCBackupJob $ids.JobReplica 'Job-Replica-01' 'Replica' -Options (New-MockOptionTree -RetentionType 'Cycles' -Cycles 3))
# NAS job listed first by GetAll with the wrong option-tree value (7 days); the NAS cmdlet
# returns its own object with the real retention (28 days, long-term 3 years on).
$null = Add-MockJob (New-MockCBackupJob $ids.JobNas 'Job-NAS-01' 'NasBackup' -Options (New-MockOptionTree -Days 7 -Cycles 7))
$null = Add-MockTypedJob 'Get-VBRUnstructuredBackupJob' ([pscustomobject][ordered]@{
    Id = [guid]$ids.JobNas; Name = 'Job-NAS-01'
    ShortTermRetentionType = 'Daily'; ShortTermRetentionPeriod = 28
    LongTermRetentionPeriodEnabled = $true; LongTermRetentionType = 'Yearly'; LongTermRetentionPeriod = 3
})
# NAS job only the NAS cmdlet lists, long-term off: its type and period are filler (Yearly, 3).
$null = Add-MockTypedJob 'Get-VBRUnstructuredBackupJob' (New-MockObject ([ordered]@{
    Id = [guid]$ids.JobNasOnly; Name = 'Job-NAS-03'
    ShortTermRetentionType = 'Daily'; ShortTermRetentionPeriod = 60
    LongTermRetentionPeriodEnabled = $false; LongTermRetentionType = 'Yearly'; LongTermRetentionPeriod = 3
}))
# NAS job the NAS cmdlet doesn't return: its retention can't be read (the option tree is wrong).
$null = Add-MockJob (New-MockCBackupJob $ids.JobNasMissing 'Job-NAS-02' 'NasBackup' -Options (New-MockOptionTree -Days 7 -Cycles 7))

# Typed-only agent job: synthetic full on; CompactFullOptions blank (as on a lab agent-managed job).
$null = Add-MockTypedJob 'Get-VBRComputerBackupJob' ([pscustomobject][ordered]@{ Id = [guid]$ids.JobAgent; Name = 'Job-Agent-01'; Type = 'Windows'; JobEnabled = $true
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

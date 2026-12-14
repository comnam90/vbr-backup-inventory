# Mock data: jobs (Jobs_*.csv). CBackupJob.GetAll() is the main source; typed cmdlets add the
# job types it misses. Property names follow the lab notes: CBackupJob uses JobType and
# IsScheduleEnabled; typed jobs use Type/ApplicationType and JobEnabled/ScheduleEnabled.

function New-MockCBackupJob {
    param([string]$Id, [string]$Name, [string]$JobType, [bool]$Enabled = $true, [hashtable]$Extra)
    $j = [pscustomobject][ordered]@{
        Id                   = [guid]$Id
        Name                 = $Name
        JobType              = $JobType
        TypeToString         = $JobType
        IsScheduleEnabled    = $Enabled
        BackupStorageOptions = [pscustomobject]@{ RetentionType = 'Days'; RetainDaysToKeep = 14; RetainCycles = 7; StorageEncryptionEnabled = $false }
    }
    if ($Extra) { foreach ($k in $Extra.Keys) { $j | Add-Member -NotePropertyName $k -NotePropertyValue $Extra[$k] -Force } }
    Add-MockMethod $j 'GetOptions' { [pscustomobject]@{ BackupStorageOptions = $this.BackupStorageOptions } }
    Add-MockMethod $j 'GetObjectsInJob' { @() }
    $j
}

# Job-VM-Daily is also listed by Get-VBRJob: the collector keeps the first source only.
$null = Add-MockJob (New-MockCBackupJob $ids.JobVm 'Job-VM-Daily' 'Backup') -Typed 'Get-VBRJob'
$null = Add-MockJob (New-MockCBackupJob $ids.JobCopy 'Job-Copy-01' 'SimpleBackupCopyPolicy' $false @{ LinkedJobIds = @([guid]$ids.JobVm); LinkedRepositoryIds = @([guid]$ids.Sobr) })
$null = Add-MockJob (New-MockCBackupJob $ids.JobAhv 'Job-AHV-01' 'VmbApiPolicyTempJob' $true @{ TypeToString = 'Nutanix AHV Backup' })

$null = Add-MockTypedJob 'Get-VBRComputerBackupJob' ([pscustomobject][ordered]@{ Id = [guid]$ids.JobAgent; Name = 'Job-Agent-01'; Type = 'Windows'; JobEnabled = $true })
# VBR-managed application policy, and the per-host plug-in job it creates (backups link to that one).
$null = Add-MockTypedJob 'Get-VBRApplicationBackupJob' ([pscustomobject][ordered]@{ Id = [guid]$ids.JobSqlPolicy; Name = 'Policy-SQL-01'; ApplicationType = 'MSSQL'; ScheduleEnabled = $true; RetentionPolicy = 14 })
$null = Add-MockTypedJob 'Get-VBRPluginJob' ([pscustomobject][ordered]@{ Id = [guid]$ids.JobSqlHost; Name = 'Policy-SQL-01\host-sql-01 db backup (Repo-Local-01)'; Type = 'MSSQLPluginBackup'; IsStandalone = $false; IsEnabled = $true })

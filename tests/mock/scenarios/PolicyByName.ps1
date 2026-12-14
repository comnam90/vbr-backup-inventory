# Application policy matched by name (#42), on top of tests/mock/data: one plug-in job and one
# linked SQL backup per case. Policy-SQL-01 (data/Jobs.ps1) is the only application policy.
# Names follow the per-host job format seen on 13.2.0.193:
# '<policy name>\<host> <workload> backup (<repository>)'. Hosts and names are synthetic.
$pbCases = @(
    @{ Job = $ids.JobPlugStandalone; Backup = $ids.BackupPlugStandalone; Standalone = $true
       Name = 'Policy-SQL-01\host-sql-02 db backup (Repo-Local-01)' }   # standalone wins over a matching prefix
    @{ Job = $ids.JobPlugNoPolicy; Backup = $ids.BackupPlugNoPolicy; Standalone = $false
       Name = 'Policy-SQL-Gone\host-sql-03 db backup (Repo-Local-01)' }
    @{ Job = $ids.JobPlugCase; Backup = $ids.BackupPlugCase; Standalone = $false
       Name = 'policy-sql-01\host-sql-04 db backup (Repo-Local-01)' }
    @{ Job = $ids.JobPlugNoPrefix; Backup = $ids.BackupPlugNoPrefix; Standalone = $false
       Name = 'host-sql-05 db backup (Repo-Local-01)' }
    @{ Job = $ids.JobPlugUnread; Backup = $ids.BackupPlugUnread; Standalone = $null
       Name = 'Policy-SQL-01\host-sql-06 db backup (Repo-Local-01)' }
)
foreach ($c in $pbCases) {
    $j = [pscustomobject][ordered]@{ Id = [guid]$c.Job; Name = $c.Name; Type = 'MSSQLPluginBackup'; IsStandalone = $c.Standalone; IsEnabled = $true }
    if ($null -eq $c.Standalone) {
        # The getter throws, as an SDK property can.
        $j.PSObject.Properties.Remove('IsStandalone')
        $j | Add-Member -MemberType ScriptProperty -Name IsStandalone -Value { throw 'IsStandalone unavailable.' }
    }
    $null = Add-MockTypedJob 'Get-VBRPluginJob' $j
    $null = New-MockBackup -Listed -Id $c.Backup -Name $c.Name -JobType 'MSSQLPluginBackup' -JobId $c.Job `
        -RepositoryId $ids.RepoLocal -BackupPolicyTag $c.Job
}

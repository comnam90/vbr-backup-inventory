# Hypervisor plug-in chains and the Azure IaaS job link (spec #27), on top of tests/mock/data.
# All names and Ids synthetic. Lab facts behind them (13.1.2.57, 13.2.0.193): JobType
# VmbApiPolicyTempJob covers Proxmox, AHV, Morpheus and Azure IaaS; BackupPlatform.IsVmbAPIPlatform
# reads True on the first three (parent and children) and False on Azure IaaS. A backup copy of
# Proxmox backups reads False on its parent and True on its children, and its GetPerVmState()
# reads the same Legacy / SingleStorage text an agent backup gives.
$pcLegacyWorker = { [pscustomobject]@{ PerVmState = 'Legacy (JobLvl backup is true per vm, but worker backups is not)'; SplitState = 'SingleStorage (By worker backup)' } }

# Proxmox-like backup: a parent with one child per VM, every one reading True.
$null = New-MockBackup -Listed -Id $ids.BackupPxPlat -Name 'Job-Proxmox-02' -JobType 'VmbApiPolicyTempJob' -TypeToString 'Proxmox Backup' `
    -JobId $ids.JobProxmox -RepositoryId $ids.RepoLocal -VmbApiPlatform $true
# Each per-VM child backup carries its own per-VM job's Id (13.1.2.57): the first one here.
$null = Add-MockJob (New-MockCBackupJob $ids.JobPxVm1 'Job-Proxmox-02 VM 1' 'EndpointBackup' $true @{})
$null = Add-MockJob (New-MockCBackupJob $ids.JobPxCopyWorker 'Copy-Proxmox-01\Job-Proxmox-02' 'SimpleBackupCopyParentWorker' $true @{})
foreach ($kid in @($ids.BackupPxPlatVm1, $ids.BackupPxPlatVm2)) {
    $kidJob = if ($kid -eq $ids.BackupPxPlatVm1) { $ids.JobPxVm1 } else { $ids.JobProxmox }
    $null = New-MockBackup -Id $kid -Name "Job-Proxmox-02 - $kid" -JobType 'VmbApiPolicyTempJob' -JobId $kidJob `
        -RepositoryId $ids.RepoLocal -ParentBackupId $ids.BackupPxPlat -VmbApiPlatform $true
}

# Backup copy of plug-in backups: the parent reads False, both children True.
$pxCopy = New-MockBackup -Listed -Id $ids.BackupPxCopy -Name 'Copy-Proxmox-01' -JobType 'SimpleBackupCopyPolicy' `
    -RepositoryId $ids.RepoCopy -VmbApiPlatform $false
Add-MockMethod $pxCopy 'GetPerVmState' $pcLegacyWorker
# As on 13.1.2.57, neither child call reaches the workers: they are found only through their points.
Add-MockMethod $pxCopy 'FindChildBackups' { @() }
# Each child carries a hidden per-VM copy worker job's Id (13.1.2.57): GetAll leaves the worker
# out, CBackupJob::Get returns it with ParentJobId = the listed ParentWorker job. Get throws for
# the second child's worker.
$null = Add-MockJob -NotInGetAll (New-MockCBackupJob $ids.JobPxCopyVm1 'Copy-Proxmox-01\Job-Proxmox-02 VM 1' 'SimpleBackupCopyWorker' $true `
    @{ ParentJobId = [guid]$ids.JobPxCopyWorker; IsWorkerJob = $true; IsChildWorkerJob = $true })
[void][MockVbr.Store]::JobGetThrows.Add($ids.JobPxCopyVm2)
$n = 0
foreach ($kid in @($ids.BackupPxCopyVm1, $ids.BackupPxCopyVm2)) {
    $n++
    $kidJob = if ($n -eq 1) { $ids.JobPxCopyVm1 } else { $ids.JobPxCopyVm2 }
    $null = New-MockBackup -Id $kid -Name "Copy-Proxmox-01 - $kid" -JobType 'SimpleBackupCopyPolicy' -JobId $kidJob `
        -RepositoryId $ids.RepoCopy -ParentBackupId $ids.BackupPxCopy -VmbApiPlatform $true
    $sid = 'c1000000-0000-0000-0000-00000000081' + $n
    $null = New-MockStorage -Id $sid -BackupId $kid -CreationUtc '2026-11-05T04:00:00Z' -FilePath "px-copy-$n.vbk" -BackupSize (1 * $GB) -DataSize (2 * $GB)
    $null = New-MockPoint -Id ('d1000000-0000-0000-0000-00000000081' + $n) -BackupId $kid -StorageId $sid `
        -Name "px-vm-$n" -ObjectId ('e1000000-0000-0000-0000-00000000081' + $n) -CreationUtc '2026-11-05T04:00:00Z' -Type 'Full'
}

# Backup copy whose children don't all read True (one True, one with no BackupPlatform): the
# format comes from GetPerVmState() as before.
$mixCopy = New-MockBackup -Listed -Id $ids.BackupMixCopy -Name 'Copy-Mixed-01' -JobType 'SimpleBackupCopyPolicy' `
    -RepositoryId $ids.RepoCopy -VmbApiPlatform $false
Add-MockMethod $mixCopy 'GetPerVmState' $pcLegacyWorker
# Its first child's own job is unlisted and its ParentJobId names no listed job: no OwnParentJobId.
$null = Add-MockJob -NotInGetAll (New-MockCBackupJob $ids.JobHiddenOther 'Hidden-Other-01' 'EndpointBackup' $true `
    @{ ParentJobId = [guid]$ids.JobGone; IsWorkerJob = $false; IsChildWorkerJob = $false })
# Its second child's own job is a hidden per-machine agent job: IsChildWorkerJob False, ParentJobId
# the listed agent policy job (13.1.2.57), so OwnParentJobId is that job.
$null = Add-MockJob -NotInGetAll (New-MockCBackupJob $ids.JobHiddenAgent 'Hidden-Agent-01' 'EndpointBackup' $true `
    @{ ParentJobId = [guid]$ids.JobPxVm1; IsWorkerJob = $false; IsChildWorkerJob = $false })
$null = New-MockBackup -Id $ids.BackupMixCopyVm1 -Name 'Copy-Mixed-01 - 1' -JobType 'SimpleBackupCopyPolicy' -JobId $ids.JobHiddenOther `
    -RepositoryId $ids.RepoCopy -ParentBackupId $ids.BackupMixCopy -VmbApiPlatform $true
$null = New-MockBackup -Id $ids.BackupMixCopyVm2 -Name 'Copy-Mixed-01 - 2' -JobType 'SimpleBackupCopyPolicy' -JobId $ids.JobHiddenAgent `
    -RepositoryId $ids.RepoCopy -ParentBackupId $ids.BackupMixCopy

# VmbApiPolicyTempJob backup whose platform can't be read: no chain format.
$null = New-MockBackup -Listed -Id $ids.BackupVmbNoPlat -Name 'Job-Vmb-Unknown-01' -JobType 'VmbApiPolicyTempJob' `
    -JobId $ids.JobProxmox -RepositoryId $ids.RepoLocal

# External repositories (13.1.2.57): Get-VBRExternalRepository throws, CExternalRepository.GetAll
# lists the first, and only CExternalRepository.Get finds the second.
$global:MockVbr.ExternalRepositoriesThrow = $true
$extRepo = Add-MockExternalRepository $ids.RepoExternal 'External-Azure-01'
# Its container reads capacity = used and free 0 (13.1.2.57; 0 and 0 on 12.3.2.3617): no real capacity.
Add-MockContainer $extRepo (5 * $GB) 0
[MockVbr.Store]::BackupsSizeById[$ids.RepoExternal] = 5 * $GB
# Its object lock can't be read.
$null = Add-MockExternalRepository $ids.RepoExternalGet 'External-Azure-02' -NotInGetAll -NoObjectLock
# A Veeam Data Cloud Vault on AWS as an external repository (Type VeeamVaultAwsExternal, 13.1.2.57).
$null = Add-MockExternalRepository $ids.RepoExternalAws 'External-Aws-01' -Type 'VeeamVaultAwsExternal'

# Azure IaaS backup: imported, JobId all zeros, a policy tag that is no job's Id, platform False,
# its repository known only to Get-VBRExternalRepository. Its job (JobType VmbApiPolicyTempJob)
# carries the same BackupPolicyTag (13.1.2.57).
$null = Add-MockJob (New-MockCBackupJob $ids.JobAzure 'Azure-IaaS-01' 'VmbApiPolicyTempJob' $true @{ TypeToString = 'Azure IaaS Backup'; BackupPolicyTag = [guid]$ids.AzureJobTag } `
    -Options (New-MockOptionTree -Days 7 -Cycles 7 -Gfs @{ On = $false; Weekly = @($false, 1); Monthly = @($false, 1); Yearly = @($false, 1) }))
$null = New-MockBackup -Listed -Id $ids.BackupAzure -Name 'Azure-IaaS-01' -JobType 'VmbApiPolicyTempJob' -TypeToString 'Azure IaaS Backup' `
    -RepositoryId $ids.RepoExternal -BackupPolicyTag $ids.AzureJobTag -IsImported $true -VmbApiPlatform $false
$null = New-MockStorage -Id $ids.StorageAzure -BackupId $ids.BackupAzure -CreationUtc '2026-11-05T03:00:00Z' `
    -FilePath 'azure-vm-01.vbk' -BackupSize (2 * $GB) -DataSize (4 * $GB)
$null = New-MockPoint -Id $ids.PointAzure -BackupId $ids.BackupAzure -StorageId $ids.StorageAzure `
    -Name 'azure-vm-01' -ObjectId $ids.WlAzure -CreationUtc '2026-11-05T03:00:00Z' -Type 'Full'

# Two jobs share the second Azure backup's name: no link by name.
foreach ($jid in @($ids.JobAzureDup1, $ids.JobAzureDup2)) {
    $null = Add-MockJob (New-MockCBackupJob $jid 'Azure-IaaS-02' 'VmbApiPolicyTempJob' $true @{ TypeToString = 'Azure IaaS Backup' })
}
$null = New-MockBackup -Listed -Id $ids.BackupAzureDup -Name 'Azure-IaaS-02' -JobType 'VmbApiPolicyTempJob' -TypeToString 'Azure IaaS Backup' `
    -RepositoryId $ids.RepoExternalGet -BackupPolicyTag $ids.AzurePolicyTag -IsImported $true -VmbApiPlatform $false

# A job with no BackupPolicyTag: its backup still links by name, the one job of that name and JobType.
$null = Add-MockJob (New-MockCBackupJob $ids.JobAzureName 'Azure-IaaS-03' 'VmbApiPolicyTempJob' $true @{ TypeToString = 'Azure IaaS Backup' } `
    -Options (New-MockOptionTree -Days 5 -Cycles 5 -Gfs @{ On = $false; Weekly = @($false, 1); Monthly = @($false, 1); Yearly = @($false, 1) }))
$null = New-MockBackup -Listed -Id $ids.BackupAzureName -Name 'Azure-IaaS-03' -JobType 'VmbApiPolicyTempJob' -TypeToString 'Azure IaaS Backup' `
    -RepositoryId $ids.RepoExternal -BackupPolicyTag $ids.AzurePolicyTag -IsImported $true -VmbApiPlatform $false

# Two jobs carry the fourth Azure backup's policy tag, and one of them has its name: conflicting
# evidence, so no link (the name isn't tried once the tag matched more than one job).
$null = Add-MockJob (New-MockCBackupJob $ids.JobAzureAmb1 'Azure-IaaS-04' 'VmbApiPolicyTempJob' $true @{ TypeToString = 'Azure IaaS Backup'; BackupPolicyTag = [guid]$ids.AzureAmbTag })
$null = Add-MockJob (New-MockCBackupJob $ids.JobAzureAmb2 'Azure-IaaS-04-other' 'VmbApiPolicyTempJob' $true @{ TypeToString = 'Azure IaaS Backup'; BackupPolicyTag = [guid]$ids.AzureAmbTag })
$null = New-MockBackup -Listed -Id $ids.BackupAzureAmbTag -Name 'Azure-IaaS-04' -JobType 'VmbApiPolicyTempJob' -TypeToString 'Azure IaaS Backup' `
    -RepositoryId $ids.RepoExternal -BackupPolicyTag $ids.AzureAmbTag -IsImported $true -VmbApiPlatform $false

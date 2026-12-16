# Hypervisor plug-in chain format, the Azure IaaS link by name and external repositories
# (spec #27), scenario tests/mock/scenarios/PluginChains.ps1.
# Runs inside tests/Test-Collector.ps1 with $run (Get-MockRun) and $ids (MockIds.ps1).
$mockLegacy = 'Legacy (JobLvl backup is not TruePerVm container); SingleStorage (SplitState by actual backup)'
$workerLegacy = 'Legacy (JobLvl backup is true per vm, but worker backups is not); SingleStorage (By worker backup)'

# ---- Chain format by structure.
# Plug-in parent reading IsVmbAPIPlatform True: PerMachine on it and its children, whatever
# GetPerVmState() reads (its text still kept).
foreach ($b in @($ids.BackupPxPlat, $ids.BackupPxPlatVm1, $ids.BackupPxPlatVm2)) {
    Assert-Row (Find-Row $run.Backups 'BackupId' $b) ([ordered]@{ ChainFormat = 'PerMachine'; PerVmStateRaw = $mockLegacy }) "plug-in chain format $b"
}
# A copy whose children all read True: PerMachine, not the SingleFile GetPerVmState() suggests.
foreach ($b in @($ids.BackupPxCopy, $ids.BackupPxCopyVm1, $ids.BackupPxCopyVm2)) {
    Assert-Row (Find-Row $run.Backups 'BackupId' $b) ([ordered]@{ ChainFormat = 'PerMachine'; PerVmStateRaw = $workerLegacy }) "copy of plug-in backups $b"
}
# Not every child reads True: GetPerVmState() decides, as for any copy.
Assert-Row (Find-Row $run.Backups 'BackupId' $ids.BackupMixCopy) ([ordered]@{ ChainFormat = 'SingleFile'; PerVmStateRaw = $workerLegacy }) 'copy with a child not read as plug-in'
# Platform unreadable, and Azure IaaS (platform False): empty.
foreach ($b in @($ids.BackupVmbNoPlat, $ids.BackupAzure, $ids.BackupAzureDup)) {
    Assert-Row (Find-Row $run.Backups 'BackupId' $b) ([ordered]@{ ChainFormat = $null; PerVmStateRaw = $null }) "no chain format on $b"
}

# ---- Azure IaaS backup linked to its job by the job's own BackupPolicyTag.
$zero = [string][guid]::Empty
Assert-Row (Find-Row $run.Backups 'BackupId' $ids.BackupAzure) ([ordered]@{
    JobName = 'Azure-IaaS-01'; JobId = $zero; JobLinkState = 'LinkedByPolicyTag'; JobExists = 'True'; JobEnabled = 'True'
    BackupIsImported = 'True'; BackupPolicyTag = $ids.AzureJobTag; PolicyTagJobName = 'Azure-IaaS-01'
    RetentionSource = 'Job'; RetentionType = 'Days'; RetentionValue = '7'; GfsWeekly = '0'; GfsMonthly = '0'; GfsYearly = '0'
    RepositoryName = 'External-Azure-01'; RepositoryIsSobr = 'False'
}) 'Azure IaaS backup linked by policy tag'
Assert-Row (Find-Row $run.Rp 'RestorePointId' $ids.PointAzure) ([ordered]@{
    JobLinkState = 'LinkedByPolicyTag'; JobExists = 'True'; JobId = $zero; RepositoryName = 'External-Azure-01'; PolicyTagJobName = 'Azure-IaaS-01'
}) 'Azure IaaS point'
# Its job carries no BackupPolicyTag: linked by name, the tag names no job.
Assert-Row (Find-Row $run.Backups 'BackupId' $ids.BackupAzureName) ([ordered]@{
    JobName = 'Azure-IaaS-03'; JobId = $zero; JobLinkState = 'LinkedByName'; JobExists = 'True'; JobEnabled = 'True'
    BackupIsImported = 'True'; PolicyTagJobName = $null
    RetentionSource = 'Job'; RetentionType = 'Days'; RetentionValue = '5'
}) 'Azure IaaS backup linked by name'
# Two jobs of that name: no link, imported retention.
Assert-Row (Find-Row $run.Backups 'BackupId' $ids.BackupAzureDup) ([ordered]@{
    JobLinkState = 'NoJob'; JobExists = 'False'; JobEnabled = $null; RetentionSource = 'None'
}) 'Azure IaaS backup with an ambiguous name'

# ---- External repositories: listed by CExternalRepository.GetAll while Get-VBRExternalRepository
# would throw (13.1.2.57), or found by CExternalRepository.Get; a Repositories row each, and
# backups on them resolve to them.
Assert-Row (Find-Row $run.Repo 'Id' $ids.RepoExternal) ([ordered]@{
    Kind = 'ExternalRepository'; Name = 'External-Azure-01'; Type = 'VeeamVaultAzureExternal'; Sobr = $null; IsVault = 'True' }) 'external repository row'
Assert-Equal 1 @($run.Repo | Where-Object { $_.Id -eq $ids.RepoExternal }).Count 'external repository listed once'
# No capacity or free space on an external repository (its container echoes used and 0); used space
# from GetRepositoryBackupsSize; object lock read as immutability.
Assert-Row (Find-Row $run.Repo 'Id' $ids.RepoExternal) ([ordered]@{
    CapacityBytes = $null; FreeBytes = $null; UsedBytes = [string](5 * 1GB); ImmutabilityEnabled = 'True' }) 'external repository space and object lock'
Assert-Equal 0 @($run.Calls | Where-Object { $_ -eq 'Get-VBRExternalRepository' }).Count 'cmdlet not called when the class lists them'
Assert-Row (Find-Row $run.Repo 'Id' $ids.RepoExternalGet) ([ordered]@{
    Kind = 'ExternalRepository'; Name = 'External-Azure-02'; Type = 'VeeamVaultAzureExternal'; Sobr = $null; IsVault = 'True' }) 'external repository found by Get'
Assert-Row (Find-Row $run.Backups 'BackupId' $ids.BackupAzureDup) ([ordered]@{ RepositoryName = 'External-Azure-02'; RepositoryIsSobr = 'False' }) 'backup on an external repository found by Get'

# ---- Probe section.
Assert-True ($run.Probe -match '==== External repositories: CExternalRepository.GetAll returned 2') 'probe dumps the external repositories and their source'
Assert-True ($run.Probe -match "==== LinkedByPolicyTag: 'Azure-IaaS-01'") 'probe dumps the job a backup is linked to by policy tag'
Assert-True ($run.Probe -match "==== LinkedByName: 'Azure-IaaS-03'") 'probe dumps the job a backup is linked to by name'
Assert-True ($run.Probe -notmatch "Probe section '[^']+' failed") 'no probe section failed'

# ---- OwnJobId: the row's own backup's job, where JobId describes the top-level backup's job.
# A per-VM child backup and a copy worker carry their own job's Id; a child without one of its
# own repeats the parent's; a parent's is its job; all zeros reads empty.
Assert-Row (Find-Row $run.Backups 'BackupId' $ids.BackupPxPlatVm1) ([ordered]@{ JobId = $ids.JobProxmox; OwnJobId = $ids.JobPxVm1 }) 'per-VM child: own job Id'
Assert-Row (Find-Row $run.Backups 'BackupId' $ids.BackupPxPlatVm2) ([ordered]@{ JobId = $ids.JobProxmox; OwnJobId = $ids.JobProxmox }) 'child sharing the parent job'
Assert-Row (Find-Row $run.Backups 'BackupId' $ids.BackupPxPlat) ([ordered]@{ OwnJobId = $ids.JobProxmox }) 'parent: its own job'
Assert-Row (Find-Row $run.Backups 'BackupId' $ids.BackupPxCopyVm1) ([ordered]@{ OwnJobId = $ids.JobPxCopyVm1 }) 'copy worker: own job Id'
Assert-Row (Find-Row $run.Backups 'BackupId' $ids.BackupPxCopyVm2) ([ordered]@{ OwnJobId = $ids.JobPxCopyVm2 }) 'copy worker whose job Get throws: own job Id'

# ---- OwnParentJobId: the parent job of a hidden worker job (OwnJobId not in Jobs), read with
# CBackupJob::Get. Empty when OwnJobId is a listed job, is empty, or Get throws.
Assert-Row (Find-Row $run.Backups 'BackupId' $ids.BackupPxCopyVm1) ([ordered]@{ OwnParentJobId = $ids.JobPxCopyWorker }) 'hidden copy worker: its listed parent worker job'
Assert-Row (Find-Row $run.Backups 'BackupId' $ids.BackupPxCopyVm2) ([ordered]@{ OwnParentJobId = $null }) 'hidden worker Get throws: empty'
Assert-Row (Find-Row $run.Backups 'BackupId' $ids.BackupPxPlatVm1) ([ordered]@{ OwnParentJobId = $null }) 'own job listed: empty'
Assert-Row (Find-Row $run.Backups 'BackupId' $ids.BackupPxCopy) ([ordered]@{ OwnJobId = $null; OwnParentJobId = $null }) 'no own job: empty'
Assert-Equal 1 @($run.Jobs | Where-Object { $_.JobId -eq $ids.JobPxCopyWorker }).Count 'parent worker job is in Jobs'
Assert-Equal 0 @($run.Jobs | Where-Object { $_.JobId -eq $ids.JobPxCopyVm1 }).Count 'hidden worker job is not in Jobs'
Assert-Row (Find-Row $run.Backups 'BackupId' $ids.BackupAzure) ([ordered]@{ JobId = $zero; OwnJobId = $null }) 'all-zero job Id: OwnJobId empty'

# ---- OwnParentJobId only when the hidden job's ParentJobId is a listed job; a hidden agent job
# (IsChildWorkerJob False) whose parent is listed fills it.
Assert-Row (Find-Row $run.Backups 'BackupId' $ids.BackupMixCopyVm1) ([ordered]@{ OwnJobId = $ids.JobHiddenOther; OwnParentJobId = $null }) 'hidden job whose parent is not listed: empty'
Assert-Row (Find-Row $run.Backups 'BackupId' $ids.BackupMixCopyVm2) ([ordered]@{ OwnJobId = $ids.JobHiddenAgent; OwnParentJobId = $ids.JobPxVm1 }) 'hidden agent job: its listed policy job'

# ---- A policy tag on two jobs: no link, even though one job has the backup's name.
Assert-Row (Find-Row $run.Backups 'BackupId' $ids.BackupAzureAmbTag) ([ordered]@{
    JobLinkState = 'NoJob'; JobExists = 'False'; RetentionSource = 'None'; LinkedJobId = $null }) 'Azure IaaS backup with an ambiguous policy tag'

# ---- LinkedJobId: the job a LinkedByPolicyTag or LinkedByName backup was matched to, so its job
# joins to Jobs; empty on every other row.
Assert-Row (Find-Row $run.Backups 'BackupId' $ids.BackupAzure) ([ordered]@{ LinkedJobId = $ids.JobAzure }) 'LinkedJobId by policy tag'
Assert-Row (Find-Row $run.Backups 'BackupId' $ids.BackupAzureName) ([ordered]@{ LinkedJobId = $ids.JobAzureName }) 'LinkedJobId by name'
foreach ($b in @($ids.BackupAzureDup, $ids.BackupPxPlat, $ids.BackupPxCopyVm1)) {
    Assert-Row (Find-Row $run.Backups 'BackupId' $b) ([ordered]@{ LinkedJobId = $null }) "no LinkedJobId on $b"
}

# ---- Object lock unreadable on an external repository: immutability empty, not the generic read.
Assert-Row (Find-Row $run.Repo 'Id' $ids.RepoExternalGet) ([ordered]@{ ImmutabilityEnabled = $null }) 'external repository with no object lock flag'
Assert-Row (Find-Row $run.Repo 'Id' $ids.RepoExternalAws) ([ordered]@{ Kind = 'ExternalRepository'; Type = 'VeeamVaultAwsExternal'; IsVault = 'True' }) 'Vault on AWS external repository'

# ---- Probe: every hidden job (an OwnJobId Jobs_*.csv doesn't list) dumped from CBackupJob::Get, so
# the next unknown job arrives in the zip. Five: the four here and a deleted job of the default world.
Assert-True ($run.Probe -match '==== Hidden jobs \(OwnJobId not in Jobs\): 5') 'probe counts the hidden jobs'
Assert-True ($run.Probe -match "-- CBackupJob\.Get\($($ids.JobPxCopyVm1)\)  \(OwnParentJobId $($ids.JobPxCopyWorker), ") 'probe dumps a hidden copy worker with its parent'
# Get finds nothing for the copy worker whose Get throws and for the default world's deleted job.
Assert-True ($run.Probe -match '-- CBackupJob.Get returned nothing for 2 hidden jobs') 'probe counts the hidden jobs Get finds nothing for'
Assert-True ($run.Probe -match 'IsChildWorkerJob') 'probe dumps the hidden job object'
# One hidden job per JobType is dumped, so many workers of one kind don't fill the file: the two
# EndpointBackup jobs give one dump (the first by Id), and the count above still counts both.
Assert-True ($run.Probe -match "-- CBackupJob\.Get\($($ids.JobHiddenOther)\)  \(OwnParentJobId ") 'probe dumps the first hidden job of a JobType'
Assert-True ($run.Probe -notmatch "-- CBackupJob\.Get\($($ids.JobHiddenAgent)\)") 'probe skips a second hidden job of the same JobType'
Assert-True ($run.Probe -match '-- JobType EndpointBackup: 2 hidden jobs') 'probe counts the hidden jobs of a JobType'
Assert-True ($run.Probe -match '(?m)^-- JobType SimpleBackupCopyWorker: 1 hidden job\r?$') 'probe counts a lone hidden job of a JobType in the singular'
# The section reuses the job the OwnParentJobId fill fetched: each hidden job is read once by Id.
# (The default world's deleted job is left out: other probe sections read its Id too.)
foreach ($hiddenId in @($ids.JobPxCopyVm1, $ids.JobPxCopyVm2, $ids.JobHiddenOther, $ids.JobHiddenAgent)) {
    $gets = @($run.Calls | Where-Object { $_ -eq "CBackupJob::Get $($hiddenId.ToLowerInvariant())" }).Count
    Assert-Equal 1 $gets "hidden job $hiddenId is read by CBackupJob.Get once"
}

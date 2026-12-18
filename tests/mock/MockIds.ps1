# Names and IDs of the mock VBR world, shared by the mock data (tests/mock/data, loaded in the
# child process) and the assertions (tests/mock/asserts, run by tests/Test-Collector.ps1).
# All synthetic. IDs follow a readable pattern: the first block names the kind of object.
#   a1...  repositories and extents     b1...  backups      c1...  jobs
#   d1...  restore points               e1...  storages     f1...  workloads (ObjectId)
#   ab...  host records (Get-VBRServer)
$ids = @{
    Server          = 'vbr-mock-01'
    Build           = '13.2.0.193'

    # Repositories
    RepoLocal       = 'a1000000-0000-0000-0000-000000000001'   # Repo-Local-01, simple repository
    RepoCopy        = 'a1000000-0000-0000-0000-000000000002'   # Repo-Copy-01, backup copy target
    Sobr            = 'a1000000-0000-0000-0000-000000000010'   # SOBR-Main
    PerfExtent      = 'a1000000-0000-0000-0000-000000000011'   # performance extent entry
    PerfExtentRepo  = 'a1000000-0000-0000-0000-000000000012'   # Extent-Perf-01, its repository
    CapExtent       = 'a1000000-0000-0000-0000-000000000013'   # Cap-Object-01 (extent Id = repository Id)
    ArchExtent      = 'a1000000-0000-0000-0000-000000000014'   # Arch-Glacier-01 (extent Id = repository Id)
    SobrVault       = 'a1000000-0000-0000-0000-000000000020'   # SOBR-Vault: capacity tier off, archive tier off
    VaultPerfExtent = 'a1000000-0000-0000-0000-000000000021'   # its performance extent entry
    VaultPerfRepo   = 'a1000000-0000-0000-0000-000000000022'   # Vault-Perf-01 (Type VeeamVault)
    VaultAwsRepo    = 'a1000000-0000-0000-0000-000000000099'   # Vault-Aws-01 (Type VeeamVaultAws)
    VaultCapExtent  = 'a1000000-0000-0000-0000-000000000023'   # Vault-Cap-01 (Type DataCloudVault; extent Id = repository Id)
    RepoMissing     = 'a1000000-0000-0000-0000-0000000000fe'   # named by jobs; no such repository

    # Jobs
    JobVm           = 'c1000000-0000-0000-0000-000000000001'   # Job-VM-Daily (CBackupJob, also Get-VBRJob)
    JobCopy         = 'c1000000-0000-0000-0000-000000000002'   # Job-Copy-01, disabled
    JobAhv          = 'c1000000-0000-0000-0000-000000000003'   # Job-AHV-01, hypervisor plug-in
    JobAgent        = 'c1000000-0000-0000-0000-000000000004'   # Job-Agent-01 (Get-VBRComputerBackupJob)
    JobSqlPolicy    = 'c1000000-0000-0000-0000-000000000005'   # Policy-SQL-01 (Get-VBRApplicationBackupJob)
    JobSqlHost      = 'c1000000-0000-0000-0000-000000000006'   # per-host plug-in job of Policy-SQL-01
    JobNas          = 'c1000000-0000-0000-0000-000000000007'   # Job-NAS-01: GetAll (wrong 7-day option tree) + Get-VBRUnstructuredBackupJob
    JobAgentManaged = 'c1000000-0000-0000-0000-000000000008'   # Job-Agent-Managed-01: GetAll + Get-VBRComputerBackupJob
    JobReplica      = 'c1000000-0000-0000-0000-000000000009'   # Job-Replica-01 (retention doesn't apply)
    JobNasMissing   = 'c1000000-0000-0000-0000-00000000000a'   # Job-NAS-02: GetAll only, NAS cmdlet doesn't return it
    JobNasOnly      = 'c1000000-0000-0000-0000-00000000000b'   # Job-NAS-03: only Get-VBRUnstructuredBackupJob, long-term off
    JobCopyWorker   = 'c1000000-0000-0000-0000-000000000010'   # Job-Copy-01\Worker: GetAll-only SimpleBackupCopyParentWorker
    JobCopyLegacy   = 'c1000000-0000-0000-0000-000000000011'   # Job-Copy-Legacy-01: BackupSync (legacy periodic)
    JobCopyBlank    = 'c1000000-0000-0000-0000-000000000012'   # Job-Copy-02: copy settings unreadable
    JobDeleted      = 'c1000000-0000-0000-0000-0000000000ff'   # named by the orphaned backup; no such job
    JobProxmox      = 'c1000000-0000-0000-0000-00000000000c'   # Job-Proxmox-01, hypervisor plug-in (GetAll)
    JobFormer       = 'c1000000-0000-0000-0000-00000000000d'   # Job-VM-Former: GetAll doesn't list it, CBackupJob::Get finds it

    # Backups
    BackupVm        = 'b1000000-0000-0000-0000-000000000001'   # Job-VM-Daily, per-machine parent on SOBR-Main
    BackupVmApp     = 'b1000000-0000-0000-0000-000000000002'   # its child for vm-app-01
    BackupVmDb      = 'b1000000-0000-0000-0000-000000000003'   # its child for vm-db-01
    BackupCopy      = 'b1000000-0000-0000-0000-000000000004'   # Job-Copy-01 on Repo-Copy-01
    BackupImported  = 'b1000000-0000-0000-0000-000000000005'   # imported agent backup
    BackupOrphan    = 'b1000000-0000-0000-0000-000000000006'   # orphaned, its job deleted
    BackupSql       = 'b1000000-0000-0000-0000-000000000007'   # SQL plug-in backup, points refused
    BackupTape      = 'b1000000-0000-0000-0000-000000000008'   # tape backup, skipped
    BackupObjStore  = 'b1000000-0000-0000-0000-000000000009'   # Get-VBRSOBRObjectStorageBackup entry
    BackupAgent     = 'b1000000-0000-0000-0000-00000000000a'   # Job-Agent-01, EpAgentBackup parent
    BackupAgentHost = 'b1000000-0000-0000-0000-00000000000b'   # its EpAgentManagement child, listed, IsChildBackup False
    BackupBroken    = 'b1000000-0000-0000-0000-00000000000c'   # points and storage files both unreadable
    BackupDetached  = 'b1000000-0000-0000-0000-00000000000d'   # detached from Job-Copy-01 (listed job)
    BackupDetachedGet = 'b1000000-0000-0000-0000-00000000000e' # detached from Job-VM-Former (found only by CBackupJob::Get)
    BackupProxmox   = 'b1000000-0000-0000-0000-00000000000f'   # Job-Proxmox-01, linked hypervisor plug-in backup
    BackupAhvNoJob  = 'b1000000-0000-0000-0000-000000000010'   # AHV backup with no JobId; its policy tag names a live job
    BackupPluginCopy = 'b1000000-0000-0000-0000-000000000011'  # plug-in backup copy, job not found; tag names a live job

    # Workloads (ObjectId)
    WlApp           = 'f1000000-0000-0000-0000-000000000001'   # vm-app-01
    WlDb            = 'f1000000-0000-0000-0000-000000000002'   # vm-db-01
    WlAgent         = 'f1000000-0000-0000-0000-000000000003'   # host-agent-01
    WlOld           = 'f1000000-0000-0000-0000-000000000004'   # vm-old-01

    # Restore points
    PointAppYearly  = 'd1000000-0000-0000-0000-000000000001'   # vm-app-01 yearly full, archive tier only
    PointAppFull    = 'd1000000-0000-0000-0000-000000000002'   # vm-app-01 full, performance + capacity
    PointAppInc1    = 'd1000000-0000-0000-0000-000000000003'
    PointAppInc2    = 'd1000000-0000-0000-0000-000000000004'
    PointDbFull     = 'd1000000-0000-0000-0000-000000000005'
    PointDbInc1     = 'd1000000-0000-0000-0000-000000000006'
    PointCopyFull   = 'd1000000-0000-0000-0000-000000000007'   # copy of PointAppFull on Repo-Copy-01
    PointCopyMonth  = 'd1000000-0000-0000-0000-000000000008'   # monthly GFS copy, no source point
    PointImported   = 'd1000000-0000-0000-0000-000000000009'
    PointOrphan     = 'd1000000-0000-0000-0000-00000000000a'   # immutable until 2099
    OsPointCap      = 'd1000000-0000-0000-0000-0000000000c1'   # object storage copy of PointAppFull
    OsPointArch     = 'd1000000-0000-0000-0000-0000000000a1'   # object storage copy of PointAppYearly
    OsPointBackup   = 'b1000000-0000-0000-0000-0000000000c9'   # the BackupId those points carry: no listed backup has it

    # Storages (one per restore point, same suffix), plus the shadow copy and SQL files
    StorageShadow   = 'e1000000-0000-0000-0000-0000000000c2'   # capacity-tier shadow of the app full
    StorageSqlFull  = 'e1000000-0000-0000-0000-000000000101'
    StorageSqlLog   = 'e1000000-0000-0000-0000-000000000102'
    StorageAgentFull = 'e1000000-0000-0000-0000-000000000201'  # host-agent-01 files in the agent child
    StorageAgentInc  = 'e1000000-0000-0000-0000-000000000202'

    # Host records (Get-VBRServer). The backup server's fixed host Id is VBR's own, not synthetic.
    HostBackupServer = '6745a759-2205-4cd2-b172-8ec8f7e60ef8'   # the backup server's fixed host Id
    HostOther        = 'ab000000-0000-0000-0000-000000000001'   # a backup server host with another Id
    HostProxy        = 'ab000000-0000-0000-0000-000000000002'   # a Linux proxy, listed first
    # Hypervisor plug-in backup (ticket #40): Get-VBRRestorePoint refuses the parent; its
    # points are read through one child backup per VM.
    BackupAhv       = 'b1000000-0000-0000-0000-000000000040'   # Job-AHV-01 parent, refused directly
    BackupAhvVm1    = 'b1000000-0000-0000-0000-000000000041'   # child for ahv-vm-01, readable
    BackupAhvVm2    = 'b1000000-0000-0000-0000-000000000042'   # child for ahv-vm-02, its read fails
    WlAhv1          = 'f1000000-0000-0000-0000-000000000040'   # ahv-vm-01
    PointAhvFull    = 'd1000000-0000-0000-0000-000000000041'   # ahv-vm-01 full
    PointAhvInc     = 'd1000000-0000-0000-0000-000000000042'   # ahv-vm-01 increment
    # Refused plug-in backups and their storage files (ticket #41)
    WlSqlDb          = 'f1000000-0000-0000-0000-000000000141'   # ObjectId on the SQL full file
    BackupPlugCopy   = 'b1000000-0000-0000-0000-000000000141'   # plug-in backup copy parent, refused, no job
    BackupPlugCopyWk = 'b1000000-0000-0000-0000-000000000142'   # its Oracle RMAN copy worker child, refused
    StoragePcFull    = 'e1000000-0000-0000-0000-000000000301'   # copy worker files: full on the performance tier
    StoragePcCap     = 'e1000000-0000-0000-0000-000000000302'   # on the capacity tier
    StoragePcArch    = 'e1000000-0000-0000-0000-000000000303'   # on the archive tier, monthly GFS, encrypted
    StoragePcBad     = 'e1000000-0000-0000-0000-000000000304'   # its size can't be read
    StoragePcShadow  = 'e1000000-0000-0000-0000-000000000305'   # capacity-tier shadow of the copy worker's full
    # Application policy matched by name (ticket #42; scenario PolicyByName only)
    JobPlugStandalone = 'c1000000-0000-0000-0000-000000000421'  # standalone plug-in job (IsStandalone True)
    JobPlugNoPolicy   = 'c1000000-0000-0000-0000-000000000422'  # per-host job whose prefix names no policy
    JobPlugCase       = 'c1000000-0000-0000-0000-000000000423'  # per-host job, prefix differs from a policy only in case
    JobPlugNoPrefix   = 'c1000000-0000-0000-0000-000000000424'  # per-host job whose name has no backslash
    JobPlugUnread     = 'c1000000-0000-0000-0000-000000000425'  # plug-in job whose IsStandalone can't be read
    BackupPlugStandalone = 'b1000000-0000-0000-0000-000000000421'
    BackupPlugNoPolicy   = 'b1000000-0000-0000-0000-000000000422'
    BackupPlugCase       = 'b1000000-0000-0000-0000-000000000423'
    BackupPlugNoPrefix   = 'b1000000-0000-0000-0000-000000000424'
    BackupPlugUnread     = 'b1000000-0000-0000-0000-000000000425'
    # Review fixes (spec #27; scenario BackupChildren only)
    BackupAhvEmpty    = 'b1000000-0000-0000-0000-000000000501'  # AHV parent, refused, no children
    BackupAhvAllBad   = 'b1000000-0000-0000-0000-000000000502'  # AHV parent, refused, every child's read fails
    BackupAhvBadVm1   = 'b1000000-0000-0000-0000-000000000503'  # its first child, read fails
    BackupAhvBadVm2   = 'b1000000-0000-0000-0000-000000000504'  # its second child, read fails
    BackupHiddenKid   = 'b1000000-0000-0000-0000-000000000505'  # per-VM child only GetAllChildBackupsIncludingThis returns
    BackupCopyWorker  = 'b1000000-0000-0000-0000-000000000506'  # top-level backup, JobType SimpleBackupCopyWorker
    BackupCopySync    = 'b1000000-0000-0000-0000-000000000507'  # top-level backup, JobType BackupSync
    JobTape           = 'c1000000-0000-0000-0000-000000000501'  # Tape-Weekly job (Get-VBRTapeJob only)
    # Lab findings (spec #27, PR #45; scenario LabFindings only)
    BackupForeignHost = 'b1000000-0000-0000-0000-000000000601'  # listed backup whose read returns other backups' points
    BackupStrayOrphan = 'b1000000-0000-0000-0000-000000000602'  # orphaned backup Get-VBRBackup doesn't list (NoJob)
    BackupStrayRepl   = 'b1000000-0000-0000-0000-000000000603'  # replica parent Get-VBRBackup doesn't list (JobNotFound)
    BackupStrayReplVm = 'b1000000-0000-0000-0000-000000000604'  # its per-VM child
    BackupLinkCopy    = 'b1000000-0000-0000-0000-000000000605'  # listed copy parent whose child calls miss its worker
    BackupLinkCopyWk  = 'b1000000-0000-0000-0000-000000000606'  # that worker, reached only through its points
    BackupQuirkVm     = 'b1000000-0000-0000-0000-000000000607'  # linked VM parent (Job retention)
    BackupQuirkSelf   = 'b1000000-0000-0000-0000-000000000608'  # child whose GetParentOrThis() returns itself
    BackupQuirkImp    = 'b1000000-0000-0000-0000-000000000609'  # child that reads IsImported True
    PointStrayOrphan  = 'd1000000-0000-0000-0000-000000000602'
    PointStrayReplVm  = 'd1000000-0000-0000-0000-000000000604'
    PointLinkCopyWk   = 'd1000000-0000-0000-0000-000000000606'
    WlStray           = 'f1000000-0000-0000-0000-000000000601'
    BackupLocked1     = 'b1000000-0000-0000-0000-000000000611'  # locked imported backup (Get-VBREncryptedBackup)
    BackupLocked2     = 'b1000000-0000-0000-0000-000000000612'  # another, with an empty Path
    # Restore point sweep (spec #27 fix; scenarios Sweep*, EmptyBackupFallback only)
    BackupVaultEmpty  = 'b1000000-0000-0000-0000-000000000701'  # listed backup copy with no points (Get-VBRRestorePoint -Backup returns every point)
    BackupTapeVm      = 'b1000000-0000-0000-0000-000000000702'  # tape-held parent: IsTapeBackup False, JobId = the tape job
    BackupTapeVmKid   = 'b1000000-0000-0000-0000-000000000703'  # its per-VM child, empty JobId
    BackupTapePx      = 'b1000000-0000-0000-0000-000000000704'  # tape-held parent known only by Get-VBRTapeBackup's Id
    BackupTapePxKid   = 'b1000000-0000-0000-0000-000000000705'  # its per-VM child
    BackupNoRepo      = 'b1000000-0000-0000-0000-000000000706'  # unlisted backup whose repository doesn't resolve
    PointTapeVm       = 'd1000000-0000-0000-0000-000000000703'
    PointTapePx       = 'd1000000-0000-0000-0000-000000000705'
    PointNoRepo       = 'd1000000-0000-0000-0000-000000000706'
    StorageTapeVmOwn  = 'e1000000-0000-0000-0000-000000000702'  # a file of the tape-held parent itself
    WlTape            = 'f1000000-0000-0000-0000-000000000701'
    # Hypervisor plug-in chains and Azure IaaS job link (spec #27; scenarios PluginChains, ExternalRepository-Unreadable)
    BackupPxPlat      = 'b1000000-0000-0000-0000-000000000801'  # Proxmox-like parent, BackupPlatform.IsVmbAPIPlatform True
    BackupPxPlatVm1   = 'b1000000-0000-0000-0000-000000000802'  # its per-VM children
    BackupPxPlatVm2   = 'b1000000-0000-0000-0000-000000000803'
    BackupPxCopy      = 'b1000000-0000-0000-0000-000000000804'  # copy of plug-in backups: parent reads False, children True
    BackupPxCopyVm1   = 'b1000000-0000-0000-0000-000000000805'
    BackupPxCopyVm2   = 'b1000000-0000-0000-0000-000000000806'
    BackupMixCopy     = 'b1000000-0000-0000-0000-000000000807'  # copy whose children read True and False
    BackupMixCopyVm1  = 'b1000000-0000-0000-0000-000000000808'
    BackupMixCopyVm2  = 'b1000000-0000-0000-0000-000000000809'
    BackupVmbNoPlat   = 'b1000000-0000-0000-0000-00000000080a'  # VmbApiPolicyTempJob, no BackupPlatform property
    BackupAzure       = 'b1000000-0000-0000-0000-00000000080b'  # Azure-IaaS-01: imported, zero JobId, platform False
    BackupAzureDup    = 'b1000000-0000-0000-0000-00000000080c'  # Azure-IaaS-02: two jobs share its name
    JobAzure          = 'c1000000-0000-0000-0000-000000000801'  # Azure-IaaS-01 job (GetAll), 7 days
    JobPxVm1          = 'c1000000-0000-0000-0000-000000000811'  # per-VM child job of Job-Proxmox-02's first VM (EndpointBackup)
    JobPxCopyWorker   = 'c1000000-0000-0000-0000-000000000812'  # copy worker job of Copy-Proxmox-01 (SimpleBackupCopyParentWorker)
    JobPxCopyVm1      = 'c1000000-0000-0000-0000-000000000813'  # hidden per-VM copy worker (SimpleBackupCopyWorker), GetAll leaves it out; ParentJobId JobPxCopyWorker
    JobPxCopyVm2      = 'c1000000-0000-0000-0000-000000000814'  # hidden per-VM copy worker whose CBackupJob::Get throws
    JobAzureDup1      = 'c1000000-0000-0000-0000-000000000802'  # Azure-IaaS-02 job
    JobAzureDup2      = 'c1000000-0000-0000-0000-000000000803'  # another Azure-IaaS-02 job
    AzurePolicyTag    = 'c1000000-0000-0000-0000-0000000008ff'  # Azure-IaaS-02/-03 backups' policy tag: names no job, no job carries it
    AzureJobTag       = 'c1000000-0000-0000-0000-0000000008fe'  # Azure-IaaS-01's tag: its job's own BackupPolicyTag too
    BackupAzureName   = 'b1000000-0000-0000-0000-00000000080d'  # Azure-IaaS-03: its job carries no BackupPolicyTag, linked by name
    JobAzureName      = 'c1000000-0000-0000-0000-000000000804'  # Azure-IaaS-03 job (no BackupPolicyTag)
    RepoExternal      = 'a1000000-0000-0000-0000-000000000801'  # External-Azure-01 (CExternalRepository.GetAll)
    RepoExternalGet   = 'a1000000-0000-0000-0000-000000000802'  # External-Azure-02: only CExternalRepository.Get finds it
    PointAzure        = 'd1000000-0000-0000-0000-00000000080b'
    StorageAzure      = 'e1000000-0000-0000-0000-00000000080b'
    WlAzure           = 'f1000000-0000-0000-0000-000000000801'
    BackupAzureAmbTag = 'b1000000-0000-0000-0000-000000000820'  # Azure-IaaS-04: its tag on two jobs, its name on one
    JobAzureAmb1      = 'c1000000-0000-0000-0000-000000000820'  # Azure-IaaS-04 job, carries AzureAmbTag
    JobAzureAmb2      = 'c1000000-0000-0000-0000-000000000821'  # another job carrying AzureAmbTag
    AzureAmbTag       = 'c1000000-0000-0000-0000-0000000008fd'  # policy tag two jobs carry
    JobHiddenOther    = 'c1000000-0000-0000-0000-000000000822'  # unlisted job whose ParentJobId names no listed job
    JobHiddenAgent    = 'c1000000-0000-0000-0000-000000000823'  # unlisted per-machine agent job, IsChildWorkerJob False
    JobGone           = 'c1000000-0000-0000-0000-000000000824'  # a job Id no listing holds
    RepoExternalAws   = 'a1000000-0000-0000-0000-000000000803'  # External-Aws-01: Veeam Vault on AWS, external
    BackupShared      = 'b1000000-0000-0000-0000-000000000901'  # Job-VM-Shared: no per-machine files, points share a file (#19)
    PointSharedA      = 'd1000000-0000-0000-0000-000000000901'  # vm-app-01 in the shared file
    PointSharedB      = 'd1000000-0000-0000-0000-000000000902'  # vm-db-01 in the same file
    PointNoIdA        = 'd1000000-0000-0000-0000-000000000903'  # its file's Id can't be read
    PointNoIdB        = 'd1000000-0000-0000-0000-000000000904'  # another such point, another file
    PointNoIdA2       = 'd1000000-0000-0000-0000-000000000905'  # a second point in PointNoIdA's file
    StorageShared     = 'e1000000-0000-0000-0000-000000000901'  # the file both shared points live in
    StorageNoIdA      = 'e1000000-0000-0000-0000-000000000903'  # reading its Id throws
    StorageNoIdB      = 'e1000000-0000-0000-0000-000000000904'  # reading its Id throws

    # Object storage points on two SOBRs (#100; scenario ObjectStorageCrossSite)
    BackupCrossCopy   = 'b1000000-0000-0000-0000-000000000a01'  # Job-Copy-Cross on SOBR-Vault: copies vm-app-01
    BackupObjStoreVault = 'b1000000-0000-0000-0000-000000000a02' # Get-VBRSOBRObjectStorageBackup entry on SOBR-Vault
    PointCrossCopy    = 'd1000000-0000-0000-0000-000000000a01'  # copy of PointAppFull on SOBR-Vault, offloaded too
    StorageCrossShadow = 'e1000000-0000-0000-0000-000000000a11' # its shadow on Vault-Cap-01
    OsPointCross      = 'd1000000-0000-0000-0000-000000000ac1'  # object storage copy of PointCrossCopy
    OsPointOnly       = 'd1000000-0000-0000-0000-000000000ac2'  # object storage point with no RestorePoints row
    BackupObjStoreAll = 'b1000000-0000-0000-0000-000000000a03'  # object storage backup on SOBR-Main whose -Backup read returns other backups' points
    OsPointVaultOnly  = 'd1000000-0000-0000-0000-000000000ac3'  # object storage point on SOBR-Vault with no RestorePoints row
}

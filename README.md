# vbr-backup-inventory

PowerShell tools that list every backup and restore point on a Veeam Backup & Replication (VBR) server, then analyse the export offline. They answer questions such as:

- What restore points exist, on which repository, and on which tier (performance, capacity or archive)?
- Which backups still belong to a job, and which are imported or orphaned?
- Which restore points on one repository also exist on another, for example before retiring a repository whose archive tier can't be migrated?
- What source size, daily change rate, data reduction and retention should go into a storage calculator, for example when sizing Veeam Data Cloud Vault?

There are three scripts:

| Script | Runs on | What it does |
|---|---|---|
| [`Get-VBRBackupInventory.ps1`](scripts/Get-VBRBackupInventory.ps1) | A Windows machine with the VBR console | Collects. Read-only; writes CSV files. |
| [`Compare-VBRBackupInventory.ps1`](scripts/Compare-VBRBackupInventory.ps1) | Anywhere with PowerShell | Compares restore points on two repositories. |
| [`Measure-VBRSizingInput.ps1`](scripts/Measure-VBRSizingInput.ps1) | Anywhere with PowerShell | Works out storage calculator inputs per job. |

Only the collector needs VBR. The other two work on its CSV files.

## Collecting

The collector doesn't have to run on the VBR server. It runs in any PowerShell session that is connected to the VBR server you want to inventory, so it can run on:
- the VBR server itself, for a Windows-based VBR server
- any Windows machine with the VBR console installed and network access to the VBR server

**If VBR runs on the Veeam Software Appliance, you must use the second option.** The appliance can't run the script itself, so run it from a Windows machine with the VBR console installed.

**Requirements:**
- The VBR console, which installs the `Veeam.Backup.PowerShell` module. Use the console version that matches the VBR server.
- The PowerShell version that VBR version's module needs:
  - VBR 13: PowerShell 7
  - VBR 12: Windows PowerShell 5.1
- An account with the Backup Administrator role on the VBR server. Veeam requires this role for its PowerShell cmdlets ([Running Veeam Backup PowerShell](https://helpcenter.veeam.com/docs/vbr/powershell/running_ps_sessions_windows.html)).

**To collect:**

1. Copy `Get-VBRBackupInventory.ps1` to the machine you'll run it from.
2. Open PowerShell **from the VBR console**: in the main menu, choose **Console > PowerShell**.

   That session is already connected and signed in to the VBR server the console is connected to, so the script uses that connection, whether the server is local or remote.
3. In that window, go to the folder holding the script and run it:

   ```powershell
   .\Get-VBRBackupInventory.ps1
   ```

   It writes to `C:\temp\VbrBackupInventory` unless you choose another folder:

   ```powershell
   # A different output folder, and only backups whose name matches
   .\Get-VBRBackupInventory.ps1 -OutputFolder D:\export -BackupName "SQL*","File*"
   ```

   You can also run it from an ordinary PowerShell window, which isn't connected to anything. If you do, tell it which server to connect to:

   ```powershell
   .\Get-VBRBackupInventory.ps1 -Server vbr01 -Credential (Get-Credential)
   ```

   With no `-Server`, it connects to `localhost`, which only works on a Windows-based VBR server.
4. Zip the output folder and send it back.

**How long it takes:** a few minutes on a small server. It took about 15 minutes for about 16,000 restore points in one real environment.

**What it changes:** nothing on the server. No credentials are written to any output.

**What it writes**, with `<server>` and `<timestamp>` in each file name:

| File | Contents |
|---|---|
| `RestorePoints_*.csv` | One row per restore point: job, workload, repository, tier placement, GFS flags, immutability, encryption, health, sizes, dedupe and compression ratios, and the backup's job link (linked, imported or orphaned). `BackupId` is the top-level backup and `PointBackupId` the backup holding the point (a per-VM child for per-machine chains). AHV, Proxmox and HPE Morpheus VME backups are read through their per-VM child backups, so they have rows like VMware and Hyper-V backups. Application plug-in backups (SQL Server, SAP HANA, Oracle RMAN) and plug-in backup copies have no rows; their files are in `StorageFiles_*.csv`. Backups held on tape are left out of every file. |
| `Repositories_*.csv` | Repositories, scale-out repositories and their extents. |
| `Jobs_*.csv` | Every job, whether it's enabled, its retention settings, and the settings that block a Move to object storage (encryption, backup method, synthetic and compact full). |
| `Backups_*.csv` | One row per backup object, parents and children: job link, parent, whether its restore points could be read, and a summary of its storage files, including how many are encrypted. NAS backups have a row each, and one per share or bucket, with their size. Columns below. |
| `StorageFiles_*.csv` | One row per storage file of each backup whose restore points weren't read (`PointsRead` isn't `Yes`), mainly application plug-in backups and plug-in backup copies: when it was written, full or not, GFS period, tier, encryption, immutability and size. Columns below. Header only when there are none. |
| `NasStorage_*.csv` | One row per NAS share or bucket and each repository it uses: its target, the job's long-term repository, the metadata cache, and the bytes it holds on each. This is where NAS sizes per repository come from. Columns below. Header only when there are no NAS backups. |
| `ObjectStorageRestorePoints_*.csv` | Capacity and archive tier copies, as VBR reports them separately. |
| `BackupServer_*.csv` | One row: the VBR server's build and whether it runs on Windows or the Veeam Software Appliance. |
| `Probe_*.txt` | Diagnostic samples: raw dumps of a few objects behind each output file's rows (sample restore points and storages, one backup, child backup and job per type with the job's option tree, one repository per type, a few SOBRs with their extents, NAS backups, refused and locked backups, hidden jobs, external repositories and the backup server's host), so rows that look wrong can be checked by hand without a second run. It also holds one open investigation, the Application Backup Repository (ABR) dump ([#75](https://github.com/comnam90/vbr-backup-inventory/issues/75)). |
| `Log_*.txt` | Progress and warnings, including any backup or hypervisor plug-in child backup that couldn't be read. |

> The output contains server, job, workload and repository names. Treat it as customer data.

### Columns

An empty cell means the value doesn't apply or couldn't be read. For how the files join and how to total sizes, see [docs/reading-the-export.md](docs/reading-the-export.md).

**`Repositories_*.csv`** has one row per repository, scale-out repository (SOBR) and SOBR extent (performance, capacity and archive). Every row has every column; a setting that is off reads `False`.

| Column | Rows | Values |
|---|---|---|
| `Kind` | All | `Repository`, `SOBR`, `PerformanceExtent`, `CapacityExtent`, `ArchiveExtent`, `ArchiveRepository`. `ArchiveRepository` is an archive repository that a job backs up to directly, such as a Veeam Data Cloud Vault Archive repository a NAS job targets. No cmdlet lists it, so the collector looks it up by the job's or backup's repository ID. `ExternalRepository`: an external repository (Azure, AWS or Google storage that public cloud backups write to, such as a Veeam Data Cloud Vault on Azure that Azure IaaS backups live in, Type `VeeamVaultAzureExternal`). Listed by the SDK's external repository list, else `Get-VBRExternalRepository` (which can fail on VBR 13.1), and looked up by a backup's repository ID when no list holds it. `Name`, `Id` and `Type` are filled. `CapacityBytes` and `FreeBytes` are always empty (VBR has no capacity for them), `UsedBytes` is filled, and `ImmutabilityEnabled` is the object lock flag; other cells stay empty when VBR doesn't give them. |
| `Name`, `Id` | All | The repository's name and ID. A capacity or archive extent has the same ID as its repository. |
| `Type` | All | As VBR reports it. `ScaleOut` on SOBR rows; the archive type on archive extent rows. |
| `Sobr` | SOBR and extents | The SOBR's name. |
| `CapacityTierEnabled` | SOBR | `True` when the capacity tier is on. |
| `CapacityTierCopy`, `CapacityTierMove` | SOBR | Whether the capacity tier copies or moves backups, as it takes effect: `False` whenever the capacity tier is off, even though VBR keeps the setting. |
| `OperationalRestoreDays` | SOBR | Days a backup stays on the performance tier before it is moved. |
| `CapacityOverrideEnabled`, `CapacityOverrideThresholdPct` | SOBR | Whether older backups are moved early once the performance tier is this percentage full. |
| `ArchiveTierEnabled` | SOBR | `True` when the archive tier is on. |
| `ArchiveTierCopy`, `ArchiveTierMove` | SOBR | As for the capacity tier: `False` whenever the archive tier is off. Empty on VBR 12, which doesn't report them. |
| `ArchiveOlderThanDays` | SOBR | GFS backups older than this many days go to the archive tier. Empty when the archive tier is off. |
| `CostOptimizedArchive`, `ArchiveFullBackupMode` | SOBR | The archive tier's cost-optimised storage and full-backup-only settings. |
| `CapacityTierEncryptionEnabled`, `ArchiveTierEncryptionEnabled` | SOBR | Each tier's own encryption setting. A restore point's `IsEncrypted` is its job's encryption, not this. |
| `ImmutabilityEnabled` | Repositories and extents | `True` when backups are locked. Object storage repositories with an immutability flag use that flag, even when a period is set. A Vault capacity extent has no flag and reads `True` when it has a period. Others use the repository's immutability settings. Empty on SOBR rows and when the setting couldn't be read. An external repository reads its object lock flag (`ObjectLockEnabled`). |
| `ImmutabilityDays` | Repositories and extents | Days backups are locked. Only filled when `ImmutabilityEnabled` is `True`. |
| `ImmutabilityMode` | Repositories and extents | As VBR reports it, for example `ByRepositorySettings` or `ByRetentionSettings` on block repositories and `RepositoryRetention` or `BackupRetention` on object storage. Filled even when immutability is off. Empty on VBR 12, which doesn't report it. |
| `ExtentStatus` | Extents | As VBR reports it, for example `Normal` or `Maintenance`. `Sealed` is expected but not yet seen. Empty on other rows. |
| `SizeLimitGB` | Capacity extents | The capacity tier's size limit in GiB. Empty when no limit is set, and on other rows. |
| `IsVault` | All | `True` for a Veeam Data Cloud Vault. VBR reports one Vault as `VeeamVault` (repository or performance extent) and as `DataCloudVault` (capacity extent); both read `True`. A Vault Archive repository reads `VeeamVaultAzureArchive`, a Vault on AWS `VeeamVaultAws`, and a Vault on Azure listed as an external repository (where Azure IaaS backups live) `VeeamVaultAzureExternal`, and a Vault on AWS listed as an external repository `VeeamVaultAwsExternal`; all `True`. `False` on SOBR rows; empty when the type couldn't be read. |
| `StandaloneEncryptionEnabled` | Repositories and SOBRs | `True` when the repository encrypts standalone agent and plug-in backups stored in it (the repository's access permissions). On a SOBR row, the value VBR reports for the scale-out repository. Empty on extent rows, and when it couldn't be read. Who has access is not collected. |
| `CapacityBytes` | Repositories and extents | The repository's capacity in bytes, as VBR last cached it. Empty on SOBR rows, on an object repository with no size limit (the console shows N/A; VBR reports -1), on external repositories (VBR reports used space as capacity there, or 0), and when it couldn't be read. |
| `FreeBytes` | Repositories and extents | Free space in bytes, as VBR last cached it. Empty in the same cases as `CapacityBytes`. Capacity minus free is the space used on disk, including any other data on a shared device. |
| `UsedBytes` | Repositories and extents | The size of the backups stored on the repository, in bytes, before any deduplication on the device: VBR's figure behind the console's Used Space. On a dedupe appliance it can be several times capacity minus free. Read even when there's no size limit. On an object storage repository with a size limit, the console's Used Space is capacity minus free instead, which can be larger. The console's figure can also lag until a rescan; this one is read live. Empty on SOBR rows, on capacity and archive extents (VBR reads 0 there although they hold data), and when it couldn't be read. |

**`Jobs_*.csv`** has one row per job. A setting that's off reads `0` or `False`; a value can also be empty when a property is missing on an older VBR build.

| Column | Values |
|---|---|
| `JobId`, `JobName`, `JobType` | The job's Id, name and VBR job type (`ApplicationType` for application policies). |
| `JobTypeName` | The job type as the console names it, such as `VMware Backup` or `Backup Copy` (the job object's `TypeToString`). Empty when the object that listed the job has no `TypeToString`. Last column; older exports don't have it. |
| `Enabled` | `True` or `False`: whether the job's schedule is on. |
| `Source` | The query that listed the job first. Backup-to-tape jobs come only from `Get-VBRTapeJob`; their retention, Move-blocking and copy columns are empty. |
| `RetentionType` | `Days` or `RestorePoints`. Empty on replicas, NAS backup copies, tape jobs, and standalone and per-host plug-in jobs, whose retention is set on the plug-in side. |
| `RetentionValue` | The number of days or restore points `RetentionType` names. NAS jobs: the short-term retention. Application policies: their retention in days. |
| `GfsWeekly`, `GfsMonthly`, `GfsYearly` | How many weekly, monthly and yearly GFS backups are kept. `0` when off: a period counts only when both the job's GFS switch and the period's switch are on. Empty on NAS jobs and where retention is empty. |
| `DeletedItemsRetentionEnabled` | `True` or `False`: whether data of workloads removed from the job is deleted after `DeletedItemsRetentionDays`. Empty on NAS jobs and application policies. |
| `DeletedItemsRetentionDays` | Days kept after a workload is removed from the job. |
| `LongTermRetentionType` | NAS jobs only: the long-term retention unit as VBR names it (for example `Yearly`). |
| `LongTermRetentionValue` | NAS jobs only: how many of that unit are kept. `0` when long-term retention is off. |
| `EncryptionEnabled` | `True` or `False`: whether the job's next restore points will be encrypted. Empty on replicas, NAS jobs, application policies and plug-in jobs, and on agent jobs listed only by `Get-VBRComputerBackupJob`. |
| `BackupMethod` | `Incremental` (synthetic fulls on) or `ForeverIncremental` (no synthetic or active full). `ReverseIncremental` is a planned value: until a lab shows how VBR reports it, a reverse incremental job reads empty, as does one with active fulls but no synthetic fulls. Empty on backup copy jobs, replicas, NAS jobs, application policies and plug-in jobs. |
| `SyntheticFullEnabled` | `True` or `False`: whether the job creates synthetic fulls. Agent jobs: read from the agent job's own settings. Empty on backup copy jobs, replicas, NAS jobs, application policies and plug-in jobs. |
| `CompactFullEnabled` | `True` or `False`: whether the job compacts its full backup file. Agent jobs: read from the agent job's own settings. Empty on replicas, NAS jobs, application policies and plug-in jobs. |
| `CopyMode` | Backup copy jobs: `Immediate`, `Periodic` or `LegacyPeriodic` (a copy job created on v11a or earlier, whose backups can't be moved; this value is provisional, as no lab has had one). Empty on other jobs, on NAS backup copy jobs whose mode doesn't read, and when it couldn't be read. |
| `CopySourceJobNames`, `CopySourceJobIds` | Backup copy jobs: the source jobs, as semicolon-separated lists in the same order. An Id with no matching job reads `(not found)` in the names list. Empty on other jobs, on copy jobs whose source is a repository, and when the list couldn't be read. |
| `CopySourceRepositoryNames`, `CopySourceRepositoryIds` | Backup copy jobs whose source is a repository: the source repositories, as above. The Ids join to `Repositories` `Id`; an Id with no matching repository reads `(not found)`. Empty on other jobs, on copy jobs whose source is a job, and when the list couldn't be read. |
| `TargetRepositoryName`, `TargetRepositoryId` | Every job the target can be read for: the repository it writes to. For a scale-out target, the SOBR's name and Id, which joins to `Repositories` `Id`. The name is empty when the Id names no repository in the export. Both are empty when the target couldn't be read, including jobs listed only by a typed cmdlet (application policies, plug-in jobs, some agent jobs) and jobs with no target repository. NAS jobs read the target from `Get-VBRUnstructuredBackupJob` first. |
| `AgentJobMode` | Agent jobs: `ManagedByBackupServer` or `ManagedByAgent`. Agent-managed policies can't be copied or moved to another job. Empty on other jobs, and on agent jobs `Get-VBRComputerBackupJob` didn't return. |

**`BackupServer_*.csv`** describes the VBR server, never the machine the collector runs on.

| Column | Values | Empty when |
|---|---|---|
| `VbrServer` | The VBR server's name, as in the file names. When VBR reports its name as `localhost` (the collector ran on the server itself), the name of that machine. | Never. |
| `Build` | The VBR build, such as `13.2.0.193`. | The build couldn't be read. |
| `PatchLevel` | The patch level, as VBR reports it. | The server is unpatched, or it couldn't be read. |
| `Platform` | `Windows` or `Appliance` (the Veeam Software Appliance). | The server's host record wasn't found or couldn't be read, on VBR 13 or later. |
| `OsName` | Windows: the OS as VBR names it, such as `WinServer2025_24H2`. Appliance: the Linux distribution, such as `Rocky`. | `Platform` came from the build, or the OS couldn't be read. |
| `OsVersion` | Appliance: the distribution version, such as `9.6.0.0`. | Always on Windows (VBR reports the version only in `OsName`), or it couldn't be read. |
| `PlatformSource` | How `Platform` was decided: `HostRecord` (read from the server's host record) or `BuildFallback` (VBR 12 or earlier, which runs only on Windows). | `Platform` is empty. |

**`Backups_*.csv`** has one row per backup the restore point collection covers (the `-BackupName` filter applies; backups held on tape are left out, including the `<job> on Tape` backups VBR doesn't flag as tape), plus each one's child backups, plus every backup a `RestorePoints` row names (VBR can return another backup's points while reading one, and that backup may be neither listed nor found as a child), each backup once, plus one row per imported encrypted backup still locked without its password (`PointsRead` `Locked`; `-BackupName` filters these on their name too), plus one row per NAS (file share and object storage) backup and one per share or bucket it protects (see **NAS backups** below; `-BackupName` filters these on the backup's name). An empty cell means the value doesn't apply or couldn't be read; the log names any backup that couldn't be read.

| Column | Meaning |
|---|---|
| `VbrServer`, `JobName`, `JobType`, `JobTypeName`, `JobId`, `JobLinkState`, `JobExists`, `JobEnabled`, `BackupIsImported`, `BackupPolicyTag`, `PolicyTagJobName`, `RepositoryName`, `RepositoryIsSobr` | As in `RestorePoints_*.csv`. The job columns describe the top-level backup's job, so a child reads its parent's job. |
| `JobLinkState` | Same values in both files. `Linked`: the backup's job Id names a job that exists. `LinkedByPolicyTag`: a public cloud backup (Azure IaaS) that VBR flags as imported and that carries no job Id, matched to its job because exactly one listed job of the same job type (`VmbApiPolicyTempJob`) carries the backup's `BackupPolicyTag` on itself; `JobExists` is `True`, `JobEnabled` is that job's, and `JobId` stays as VBR reports it (all zeros). `LinkedByName`: the same kind of backup when no job carries its tag, matched because exactly one listed job has the same name and job type; otherwise as `LinkedByPolicyTag`. The name is a weaker link than the tag; two jobs of that name, or two jobs carrying the tag, leave it `NoJob`. `LinkedJobId` holds the matched job's Id. `NoJob`: no job Id (imported, or detached from its job). `JobNotFound`: the job Id names a job that no longer exists. `Unknown`: the job list couldn't be read. |
| `BackupName`, `BackupId` | The row's own backup. Restore points join on `RestorePoints.PointBackupId` = `BackupId` (`RestorePoints.BackupId` is the top-level backup, which has a row too). |
| `ParentBackupId` | The parent backup's Id. Empty on a top-level backup. Levels come from this, not from VBR's child flag, which can read False on a real child. |
| `ParentJobName`, `ParentJobId` | The parent backup's job name and Id. Empty on a top-level backup. |
| `PointsRead` | `Yes`: restore points read (there may be none). When every point was read in one call (see `EnumeratedBackup` in `RestorePoints_*.csv`), a backup that call returned no points for is read on its own if it or a child backup holds files, and gets its value from that read; one with no files reads `Yes`. `RefusedPlugin`: VBR won't list the restore points of an application plug-in backup (SQL Server, SAP HANA, Oracle RMAN) or a plug-in backup copy; its files are in `StorageFiles_*.csv`. `Error`: reading them failed for another reason; the log says why. A hypervisor plug-in backup (AHV, Proxmox, HPE Morpheus VME) is refused too but read through its children: it reads `Yes` when at least one child was read and `Error` when none could be (no children, or every child failed), and each of its children has its own value. A backup whose points came back while VBR read another backup reads `Yes`, and so does its parent. Any other child takes its parent's value. `Locked`: an imported encrypted backup still locked without its password, which VBR lists only through `Get-VBREncryptedBackup`. A `Locked` row has only `VbrServer`, `BackupName`, `BackupId`, `BackupIsImported` (`True`), `PointsRead` and `RetentionSource` (`None`); every other cell is empty (not known, not 0 or `False`), and it has no `StorageFiles` rows. Its `BackupId` matches no other row. Empty: neither the backup nor any parent of it was read. |
| `RetentionType`, `RetentionValue`, `GfsWeekly`, `GfsMonthly`, `GfsYearly`, `DeletedItemsRetentionEnabled`, `DeletedItemsRetentionDays`, `LongTermRetentionType`, `LongTermRetentionValue` | The retention that applies to the backup, with the same values as in `Jobs_*.csv`: its job's (`RetentionSource` `Job`), its former job's (`FormerJob`) or its application policy's (`PolicyByName`). A child takes its parent's values. Empty under `None`, `PluginSide` and `Unknown`, and where the job's own value is empty in `Jobs_*.csv`. |
| `RetentionSource` | Where the retention came from. `Job`: the backup's job. Includes hypervisor plug-in backups (AHV, Proxmox, HPE Morpheus VME) whose job was found, and `LinkedByPolicyTag` and `LinkedByName` backups, although VBR flags those as imported. `FormerJob`: a detached backup whose job still exists, found through `BackupPolicyTag`; the job's current settings, which may have changed since the backup was detached. `None`: an imported backup, which background retention never removes, including a `Locked` one. `Unknown`: an orphaned backup (its job was deleted), a backup with no job Id and no policy tag, a hypervisor plug-in backup with no job Id (seen on AHV), or a plug-in backup copy whose job wasn't found. `PolicyByName`: a managed application plug-in backup (SQL, SAP HANA, Oracle RMAN). Its job is a per-host plug-in job named `<policy name>\<host> <workload> backup (<repository>)`, and the text before the first `\` equals one application policy's name exactly (case included); the backup takes that policy's retention (days) and GFS. No ID links the two, so this is a name match, weaker than `Job`. `PluginSide`: a standalone plug-in job, or a plug-in job whose name carries no policy prefix; retention is set in the database tool (ask the DBA). A prefix that matches no policy, or more than one, reads `Unknown`: a failed match never guesses. A child takes its parent's value. Empty: the job list, the imported flag, the plug-in job's standalone flag or name, or the application policy list couldn't be read. |
| `PolicyName`, `PolicyId` | The application policy matched by name, and its Id (joins to `Jobs_*.csv` `JobId`). Filled only when `RetentionSource` is `PolicyByName`; empty otherwise. |
| `StorageFileCount` | Storage files under this backup: its own and its children's, each file once. Empty if any of them couldn't be listed. |
| `BackupSizeBytes` | Total size of those files on disk. NAS backups: see **NAS backups** below. |
| `FullFileCount` | How many of those files are fulls. Plug-in files (`.vab`) read as not full, so plug-in backups can show 0. |
| `OldestFileTime`, `NewestFileTime` | Creation time (UTC) of the oldest and newest of those files. |
| `EncryptionRollup` | Whether the job encrypted those files, from each file's own flag: `None`, `Partial` or `All`. `Partial` under a job that encrypts now means encryption was switched on partway, so the older files aren't encrypted. Empty when there are no files, or when any file or its flag couldn't be read. |
| `EncryptedFileCount` | How many of those files are encrypted. `0` when there are no files; empty when any file or its flag couldn't be read. |
| `ChainFormat` | How the backup's files are laid out, which decides whether it can be moved to object storage. `PerMachine`: per-machine, separate metadata files. `PerMachineSingleMetadata`: per-machine, one metadata file (provisional until a lab confirms it). `SingleFile`: one file for all machines. `Mixed`: VBR reports a mix of per-machine and single-file. Read on the top-level backup; children take its value. Hypervisor plug-in backups (AHV, Proxmox, HPE Morpheus VME) read `PerMachine` from their structure, a parent with one child backup per VM: a backup VBR flags as a hypervisor plug-in backup, and a backup copy whose child backups all are (VBR's per-VM state reads single-file there, wrongly). Empty for anything else other than VM backup and backup copy jobs (agent, application plug-in, public cloud such as Azure IaaS, NAS, replica), and when the format can't be read or isn't recognised, including a split state of `Undefined`, which VBR reports on an empty backup with no files (see `PerVmStateRaw`). |
| `PerVmStateRaw` | VBR's own per-VM state text, `<PerVmState>; <SplitState>`, such as `Legacy (JobLvl backup is not TruePerVm container); SingleStorage (SplitState by actual backup)`. For diagnosis, not for sizing. Kept on hypervisor plug-in backups too, though `ChainFormat` doesn't follow it there. Empty where `ChainFormat` doesn't apply, or the state couldn't be read. |
| `WorkloadCount` | How many workloads the backup holds. Empty on backups whose restore points weren't read (`PointsRead` isn't `Yes`). Not collected yet on other backups either: empty on every row until its source is confirmed. |
| `OwnJobId` | The Id of the row's own backup's job, as VBR reports it; empty when it's all zeros. `JobId` describes the top-level backup's job, so on a child this can differ: a per-VM child backup of a plug-in or agent policy, and a backup copy worker, carry their own job's Id, which is a `Jobs_*.csv` row (for example JobType `EndpointBackup` or `SimpleBackupCopyParentWorker`). Join `Jobs.JobId` to it to find every backup of a job. Empty on locked backups. |
| `OwnParentJobId` | The parent job of a hidden worker job. A backup copy's per-VM child backup carries the Id of a per-VM worker job (JobType `SimpleBackupCopyWorker`) that is not in `Jobs_*.csv`; this column is that worker's `ParentJobId`, the `SimpleBackupCopyParentWorker` job that is. Join `Jobs.JobId` to `OwnJobId` or to this to find every backup of a job. A per-machine agent backup's hidden job has its agent policy job as parent the same way. Filled only when that parent is a `Jobs_*.csv` row. Empty when `OwnJobId` is empty or already a `Jobs_*.csv` row, when the hidden job can't be read, when its parent isn't listed, and on locked backups. |
| `LinkedJobId` | The listed job a public cloud backup (Azure IaaS) was matched to, when `JobLinkState` is `LinkedByPolicyTag` or `LinkedByName`. Such a backup carries no job Id (`JobId` all zeros, `OwnJobId` empty), so join `Jobs.JobId` to this to find its job. Empty on every other row and on locked backups. |

**NAS backups** (file share and object storage, from `Get-VBRUnstructuredBackup`) have a parent row per backup and a child row per share or bucket:

- **Parent:** `BackupId` and `BackupName` are the backup's. The job columns are looked up as for other backups (`JobLinkState` `NoJob` on a copy whose job is gone and whose job Id is all zeros); retention is the job's, and `Unknown` with no job. `PointsRead` is `Yes` (`Error` when VBR's NAS restore point list couldn't be read).
- **Child:** `BackupId` is the share's NAS backup Id inside VBR, `BackupName` the share or bucket, `ParentBackupId` the parent's `BackupId`; job and retention columns repeat the parent's. A share whose details couldn't be read still has a row: its `BackupId` is then the share's Id and its size is empty, and the log names it.
- **`RepositoryName`:** the job's target repository. Without one, the repository that holds the backup's data: the repository one of its extents names where VBR reports bytes for it (inferred: seen on orphaned copies); without that, empty. A repository no cmdlet lists, such as a Vault Archive repository, still gets its `Repositories_*.csv` row.
- **`BackupSizeBytes`:** on a child, the share's size on that repository, the console's Backup Size (verified for a backup straight to Vault Archive). On the parent, the sum over its shares, empty when any share's is. Empty with no repository. Bytes a job keeps on its long-term repository or a metadata cache repository aren't included.
- **Empty:** `StorageFileCount`, `FullFileCount`, `OldestFileTime`, `NewestFileTime`, `EncryptionRollup`, `EncryptedFileCount`, `ChainFormat`, `PerVmStateRaw` and `WorkloadCount` (NAS backups have no storage files), and `BackupIsImported`, `BackupPolicyTag` and `PolicyTagJobName`. Their restore points are in `RestorePoints_*.csv` (see **NAS restore points** below).

> **To total sizes, filter to rows with an empty `ParentBackupId`.** A parent's storage summary already includes its children's files, so adding child rows counts them twice.

**`RestorePoints_*.csv`** columns added since the first release (the file table above describes the rest):

| Column | Values |
|---|---|
| `IsEncrypted` | `True` when the job encrypted this point's own backup file, else `False`. Empty when the file or its flag couldn't be read. |
| `JobTypeName` | The job type as the console names it, such as `VMware Backup`, `Nutanix AHV Backup`, `Backup Copy` or `Microsoft SQL Server Backup`: the top-level backup's `TypeToString`, else its job's. Empty when neither can be read. Last column; older exports don't have it. |

**`EnumeratedBackup`** depends on how the points were read. The collector first asks VBR for every restore point in one call; points from that call have an empty `EnumeratedBackup`. The call can leave out a backup's points without failing (application plug-in backups, on 13.2), so a backup it returned nothing for is then read on its own if it or a child backup holds files. If the call fails, the collector reads backup by backup. Either way, a point from a per-backup read has `EnumeratedBackup` = the backup being read when it came back. VBR can return other backups' points that way (an empty backup returns every point on the server), so the row's job, backup and repository always come from the point's own backup, never from `EnumeratedBackup`. The log and the probe file say which way ran. With `-BackupName`, a point is kept only when its own backup's or its top-level backup's name matches.

**NAS restore points** (file share and object storage) have a row each, from VBR's NAS restore point list. `-BackupName` filters them on their backup's name.

- **Identity:** `BackupId` and `BackupName` are the NAS backup's parent row, `PointBackupId` the share's child row in `Backups_*.csv`, and `WorkloadName` and `ObjectId` the share or bucket. The job, repository and `JobTypeName` columns repeat the parent row's. `IsEncrypted` is the backup's.
- **Times:** `CreationTimeLocal` is the point's time on the VBR server's clock. `CreationTimeUtc` is VBR's own UTC time for the point. A NAS copy's points keep their source's times, so `ObjectId` + `CreationTimeUtc` matches them as it does other copies.
- **From VBR's point details:** `CreationTimeUtc`, `GfsPeriod`, `ImmutableTillUtc`, `IsImmutable`, `IsConsistent`, and `SourceSizeBytes`, the source size at that point (the console's Original Size). They are empty when VBR's details for the point couldn't be read, including every point of a share whose `Backups` row is keyed on its share Id.
- **Empty:** `StorageId`, `BackupSizeBytes`, `DataSizeBytes`, the ratios, `StorageFile`, `StorageCreationUtc`, the tier columns and `OriginalOibId`. A NAS point has no file and no size of its own: NAS sizes are in `Backups_*.csv` and `NasStorage_*.csv`.

> **Don't add up `RestorePoints.BackupSizeBytes` per row.** It is the size of the whole backup file, so points that share a file repeat it (for example several workloads in one file, or several agent points on one file). Count each `StorageId` once when totalling, or use the rows in `Backups_*.csv` that have no `ParentBackupId`. See [#19](https://github.com/comnam90/vbr-backup-inventory/issues/19).

> **Read `IsEncrypted` together with the capacity tier's encryption.** A point copied or moved to the capacity tier keeps the job's value: an unencrypted backup offloaded to an encrypted capacity tier reads `False`. Check `CapacityTierEncryptionEnabled` on the SOBR row in `Repositories_*.csv`.

**`StorageFiles_*.csv`** has one row per storage file of each backup whose `PointsRead` isn't `Yes`: the restore point level for backups that have no `RestorePoints` rows. Each file appears once, under the backup that holds it (a plug-in backup copy's files are under its child), so `BackupId` + `StorageId` is the key and `BackupId` joins to `Backups.BackupId`. A backup whose files couldn't be listed has no rows; the log names it. `Locked` backups have no rows: there's no known way to list their files yet. Columns named as in `RestorePoints_*.csv` mean the same there.

| Column | Meaning | Empty when |
|---|---|---|
| `VbrServer` | The VBR server's name, as in the file names. | Never. |
| `BackupId` | The backup holding the file. | Never. |
| `StorageId` | The file's Id. | It couldn't be read. |
| `StorageCreationUtc` | When the file was written (UTC). | It couldn't be read. |
| `IsFull` | `True` for a full backup file. Application plug-in files (`.vab`) read `False`. | It couldn't be read. |
| `GfsPeriod` | The file's GFS flag as VBR names it (`None`, `Weekly`, `Monthly`, `Yearly`). | It couldn't be read. |
| `OnPerformanceTier`, `OnCapacityTier`, `OnArchiveTier` | Where the file's content is: `True` or `False` for each tier. A file copied to the capacity tier reads `True` on both the performance and capacity tiers. A point that `ObjectStorageRestorePoints` matches to an archive tier point reads archive `True`, and capacity `False` unless a capacity tier point or a capacity shadow copy places it there too (#99). | Performance and archive: it couldn't be read. |
| `IsEncrypted` | `True` when the file is encrypted (the job's encryption, not the capacity tier's). | It couldn't be read. |
| `IsImmutable` | `True` when the file's lock date (`ImmutableTillUtc`) is in the future, `False` when it has passed. | The file has no lock date. VBR leaves a file's own lock date empty on many locked files (their restore points carry it instead), so empty means "can't tell", not "not immutable". |
| `ImmutableTillUtc` | The file's lock date (UTC). | VBR reports none for the file, or it couldn't be read. |
| `BackupSizeBytes` | Size of the file on disk. | It couldn't be read. |
| `DataSizeBytes` | Data read before compression and dedupe. | It couldn't be read. |
| `ObjectId` | The workload the file holds. | VBR reports none (all zeros, as it does on application plug-in files and on many others), or it couldn't be read. |

**`NasStorage_*.csv`** has one row per NAS share (or bucket) and repository. `Backups_*.csv` sizes a NAS backup on its own repository only; this file also has the bytes it keeps elsewhere, such as a long-term repository that holds data while the backup has no long-term part, or the metadata of a backup straight to Vault Archive on its cache repository. Each repository has one row per share whatever its roles, so summing `Bytes` never counts the same bytes twice. The job's target and long-term repositories always have a row, even at 0 bytes; the cache and any other repository only when they hold data. A share VBR couldn't look up (its `Backups` row is keyed on its share Id, with no size) has no rows.

| Column | Meaning | Empty when |
|---|---|---|
| `VbrServer` | The VBR server's name, as in the file names. | Never. |
| `BackupId` | The NAS backup: its parent row's `BackupId` in `Backups_*.csv`. | Never. |
| `ShareBackupId` | The share's child row `BackupId` in `Backups_*.csv`. | Never. |
| `ShareName` | The share or bucket. | It couldn't be read. |
| `RepositoryName` | The repository's own name: for an Id that names a scale-out extent, the extent's, not its SOBR's. No lab has had a NAS backup on a scale-out repository yet. | No repository has that Id. |
| `RepositoryId` | The repository; joins to `Repositories_*.csv` `Id`. | Never. |
| `Role` | Every role the repository has for this share, in this order and joined with `;`: `Target` (the repository the backup's `Backups` row names), `LongTerm` (the job's long-term repository), `Cache` (the metadata cache), `Extent` (named by the backup's storage extents). Example: `Target;Cache;Extent`. | Never. |
| `Bytes` | The share's bytes on this repository, as VBR reports them per repository. On the backup's repository this is the console's Backup Size. | It couldn't be read (the log says so). A cache or other repository whose size couldn't be read has no row. |
| `ExtentDataSizeBytes` | The data size VBR records on the storage extent that names this repository. It is not the bytes stored there: an extent reads either 0 or the whole short-term data size, and with a long-term repository both extents read the same figure. Use `Bytes` for sizing. | No extent names the repository. |

## Comparing two repositories

```powershell
.\Compare-VBRBackupInventory.ps1 -InventoryPath .\export `
    -SourceRepository "SOBR-Cloud*" -TargetRepository "SOBR-OnPrem*"
```

Each source restore point is given a coverage value:
- **Exact:** the same point is on the target.
- **SameGfsPeriod:** a GFS point of the same period is on the target.
- **SameMonthNonGfs:** only a non-GFS point from the same month is on the target. This doesn't count as covered.
- **None:** nothing on the target.

The script writes detail and summary CSV files, broken down by tier, by workload and by job link. GFS periods are compared in the VBR server's local time. Run `Get-Help .\Compare-VBRBackupInventory.ps1 -Full` for the details.

## Working out calculator inputs

```powershell
.\Measure-VBRSizingInput.ps1 -InventoryPath .\export -Repository "SOBR-Primary*"
```

For each job, the script gives:
- source size
- data read by the newest full
- daily change %
- data reduction %
- compression and dedupe factors
- the daily, weekly, monthly and yearly restore points kept per workload

Measure change rate on the primary backup jobs, not on backup copy targets, which keep only a short chain. Point counts are what's on disk today, not the jobs' retention settings.

NAS restore points are left out, and the script says how many. They have no file or size of their own: their sizes are per share and repository in `NasStorage_*.csv`. A point counts as NAS when its `JobType` matches `Nas*` (`NasBackup`, `NasBackupCopy`). An orphaned NAS copy has an empty `JobType`, so its points stay in under a job with no name: they add their source size but no backup or data size. If only NAS points are on the repository, the script stops with "No restore points" and says how many NAS points it left out.

## Notes

- [docs/reading-the-export.md](docs/reading-the-export.md) explains how the files join, what parent and child backup rows look like for each kind of backup, which file to total sizes from, and what the export leaves out.
- The terms these scripts and their issues use (parent and child backups, job links, retention source and so on) are defined in [GLOSSARY.md](GLOSSARY.md).
- Behaviour of the VBR PowerShell objects that these scripts rely on, verified against real servers, is recorded in [docs/vbr-sdk-notes.md](docs/vbr-sdk-notes.md).
- Not affiliated with or supported by Veeam Software. Use at your own risk.

## License

[MIT](LICENSE)

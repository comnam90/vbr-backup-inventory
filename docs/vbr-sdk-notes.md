# VBR PowerShell and SDK Notes

How the VBR PowerShell objects behave, as these scripts depend on it. Each fact was checked on a real server unless it's marked (inferred) or (TBC). Builds checked: VBR 12.3.2.3617, 13.1.0.411, 13.1.2.57 and 13.2.0.193.

Several of these contradict the obvious reading, or go beyond what the documentation says. Read this before changing how points are matched or sized.

## Restore Points and Copies

- **A backup copy point keeps its source point's `CreationTimeUtc` exactly.** So `ObjectId` + `CreationTimeUtc` matches a copy to its source across repositories.
- **`OriginalOibId` on a copy is the source point's `Id`,** but only treat it as a hint. On points moved to the capacity tier it can name an Id that no longer exists.
- **Copy jobs build their own chains.** A source increment can be a full on the copy side, so never match on Full/Increment.
- **Copy jobs choose their own GFS days.** A copy's yearly can be days, or up to about eight weeks, away from the source's yearly, across a year boundary. Exact matching misses archived GFS points, so match on the same GFS period, with a tolerance for yearlies.
- **GFS weeks, months and years are bucketed in the VBR server's local time,** not UTC. The collector writes `CreationTimeLocal` for this reason.
- **Workloads get renamed, so match them on `ObjectId`, never on name.** One environment had 171 workloads with more than one name over their history.

## Which Backup a Point Belongs To

- **`Get-VBRRestorePoint -Backup X` can return other backups' points.** One orphaned parent backup returned thousands of points from many jobs. Label each point from its own `$rp.BackupId` / `$rp.GetBackup()`, not from the backup being enumerated.
- **An empty backup returns every point on the server.** `Get-VBRRestorePoint -Backup <backup with no restore points>` returned all restore points, not none (13.1.2.57). Labelling a point from the enumerated backup's context then puts other backups' points on the empty backup's repository, so a point's context always comes from its own backup, even when that backup's repository can't be resolved.
- **The collector reads every point with one unscoped `Get-VBRRestorePoint` first,** as vHC does. It succeeded on 12.3.2.3617, 13.1.2.57 and 13.2.0.193, and returned AHV, Proxmox and Morpheus child points (13.2.0.193). vHC saw it fail as a whole when a backup can't be read; the collector then reads backup by backup. The log and the probe file say which path ran.
- **The unscoped call leaves out application plug-in backups' points without failing.** With Microsoft SQL, Oracle RMAN and SAP HANA plug-in backups present it succeeded and returned none of their points (13.2.0.193). So a listed backup that no returned point names (itself or a child), and that or one of its child backups holds files, is read on its own with `-Backup`. A plug-in backup copy's parent holds no files of its own; its child, which `Get-VBRBackup` doesn't list, holds them (13.2.0.193, a copy to a Vault): a refused one reads `RefusedPlugin` and its files go to `StorageFiles`. A backup with no files isn't read on its own, because of the empty-backup quirk above.
- **A parent backup can list its children's points,** so de-duplicate points by `Id`.
- **Tape-held backups look like disk backups.** The backups holding a job's points on tape (named `<job> on Tape`, parents and per-VM children) read `IsTapeBackup` False, carry the source job's `JobType` (e.g. `PerVmParentBackup`, `VmbApiPolicyTempJob`) and have no resolvable repository. `Get-VBRBackup` doesn't list them: they are reached only through their points. Their `JobId` is the Id of a `Get-VBRTapeJob` job (type `BackupToTape`). (13.1.2.57) `Get-VBRTapeBackup` lists the tape-held parents but warns that it is obsolete and no longer supported on 13.1, so the collector treats it as optional. A backup counts as tape-held when it or its `GetParentOrThis()` reads `IsTapeBackup` True, has a `Get-VBRTapeBackup` Id, or has a tape job's `JobId`; such backups are left out of every CSV.
- **A point's own backup may be reachable only through the point.** An orphaned `Backup` (`NoJob`) and a `Replica` (`JobNotFound`) returned while enumerating another backup were not listed by `Get-VBRBackup` at all (13.1.2.57; a linked `Replica` the same way on 12.3.2.3617). The workers of a linked `SimpleBackupCopyPolicy` backup were reached by neither `GetAllChildBackupsIncludingThis()` nor `FindChildBackups()`, though their points came back with the parent's (13.1.2.57). So the collector also gives `Backups_*.csv` a row for each point's `GetBackup()` and its `GetParentOrThis()`, which keeps the `RestorePoints` join whole and lets the copy parent's storage summary cover its workers.
- **Plug-in backups make `Get-VBRRestorePoint` throw,** with "encrypted or created by an enterprise application plug-in". This covers AHV, Proxmox and Morpheus. The collector logs application plug-in backups and skips them, and reads hypervisor plug-in backups through their children (below).
- **Their child backups can be read.** `Get-VBRRestorePoint -Backup <child>` returns ordinary points, with `BackupId` = the child. The child storages' `BackupSize` sum matches the points' sum, de-duplicated on `StorageId`. (Proxmox on 13.1.2.57, Morpheus on 13.2.0.193; AHV with data TBC) The collector takes children from both `FindChildBackups()` and `GetAllChildBackupsIncludingThis()`, de-duplicated by `Id`, and reads each in its own try, so one unreadable child is logged and the rest are still read. Its rows have `BackupId` = the parent and `PointBackupId` = the child.
- **Application plug-in backups are refused the same way, but have no children.** The VBR-managed Microsoft SQL, SAP HANA and Oracle RMAN plug-ins have JobTypes `MSSQLPluginBackup`, `SapHanaBackintBackup` and `OracleRMANBackup`, and `PluginBackupCopyPolicy` for a backup copy of them. A plug-in backup copy does have a child per source (`OracleRMANBackupCopyWorker` seen), but `Get-VBRRestorePoint` refuses the child too. `GetAllStorages()` on the backup itself returns its files, with size and tier flags. `GetLastOibs()` returns nothing, and `GetJob()` throws "Unable to get job for backup" unless the job exists. So they can be inventoried per backup, but not per restore point. MongoDB backups (`EpMongoDbParentBackup`) are readable with `Get-VBRRestorePoint`. (13.2.0.193)
- **How to identify them:** `JobType` `VmbApiPolicyTempJob`, and `TypeToString` "Nutanix AHV Backup", "Proxmox Backup" or "HPE Morpheus VME Backup". `IsPluginBackup` is False on them. (13.1.2.57, 13.2.0.193)
- **`CBackup.TypeToString` is the console's job type label,** e.g. 'VMware Backup', 'Nutanix AHV Backup', 'Backup Copy', 'Microsoft SQL Server Backup' (13.1.2.57). The collector writes it as `JobTypeName` (top-level backup's value, else the job's `TypeToString`).
- **`$rp.GetSourceJob()` names a per-machine child or worker job.** vHC resolves a point's job with it, then `.GetParentJob()` to walk a child up to its policy job, and keeps the result only if its Id is a `Get-VBRJob` job; otherwise it falls back to `GetBackup().GetParentOrThis()`, matched by name (vHC ADR 0021). Sampled raw, without `GetParentJob()`, against the job the collector takes from the point's top-level backup (12.3.2.3617, 13.1.2.57, 13.2.0.193):
  - It matched on `Backup`, `PerVmParentBackup` and `Replica` points.
  - Elsewhere it named a hidden child of the row's job: `EpAgentBackup` -> `EpAgentManagement`, `EpAgentPolicy` -> `EndpointBackup`, `SimpleBackupCopyPolicy` -> `SimpleBackupCopyWorker`, `VmbApiPolicyTempJob` -> `EndpointBackup`, `EpMongoDbParentBackup` -> `EpMongoDbBackup`. vHC records that `GetParentJob()` walks the agent and plug-in children up to the policy job, but never reaches a backup copy job from its worker. It never named a copy's source job.
  - It threw "Unable to get job for backup" on `NoJob` and `JobNotFound` points, and also on some linked copy and Morpheus points the collector resolves (13.2.0.193).
  - In that sample it never found a job where the collector found none. The collector's route is vHC's fallback, matched by `JobId` (by the job's `BackupPolicyTag` for `LinkedByPolicyTag` and by name for `LinkedByName`, below), so it doesn't call `GetSourceJob()`, which cost 6-25 ms per point. The probe section that sampled it was removed once this was settled. The sample took 5 points per `JobType`, and public cloud (Azure IaaS) backups share `VmbApiPolicyTempJob` with Proxmox, so it may not have reached one. vHC links those by name (vHC ADR 0021, Tier 2), but their job carries their `BackupPolicyTag`: see Job Links below. The collector links them by that tag (`LinkedByPolicyTag`), else by name (`LinkedByName`).
- **A restore point's `AuxDataRaw` can hold hypervisor node names, MAC addresses and a TLS fingerprint.** Keep it out of any output. (13.2.0.193)

## Tier Placement

| Storage property | Meaning |
|---|---|
| `IsContentInternal` | On the performance tier |
| `IsContentExternal` | On the capacity tier |
| `IsContentFrozen` | On the archive tier |

- The capacity-tier shadow copy is found with `[Veeam.Backup.Core.CStorage]::FindShadowStorageByOriginalStorageId(storageId, capacityExtentId)`.
- **`Get-VBRSOBRObjectStorageRestorePoint`** exposes more than the documentation lists: `Id`, `CreationTime`, `Type` and `Name`. But its `BackupId` doesn't resolve through `Get-VBRSOBRObjectStorageBackup`, whose `JobId` is all zeros. Match those points back on `ObjectId` + `CreationTimeUtc`.
- **`storage.IsImmutable` is unreliable.** It read False on a point that had a future lock date, so derive immutability from `$rp.ImmutableTillUtc`.
- **`CStorage.ImmutableTillUtc` is unreliable too.** It was set on a locked application plug-in file (with `IsImmutable` True, 13.2.0.193) but empty on agent, VM and Vault files whose restore points had a future lock date (13.1.2.57, 13.2.0.193). So an empty file lock date doesn't mean the file isn't locked; `StorageFiles` leaves `IsImmutable` empty then.
- **`CStorage.ObjectId` often reads all zeros:** on application plug-in (`.vab`), agent, MongoDB and backup copy files; a per-VM Hyper-V file had its workload's `ObjectId` (13.2.0.193). `StorageFiles` leaves an all-zero value empty.

## Sizes

- **`Stats.BackupSize` is the size of the whole backup *file*.** In jobs without per-machine files, many VMs share one file, so every one of their points reports the same size. Count each file once, on `StorageId`. In one environment, adding it up per point gave about 20 times the real total.
- **`Stats.DataSize` is the data read before compression and dedupe.** VBR skips free and zeroed blocks, so this is usually well below `ApproxSize`:
  - `DataSize / BackupSize` gives the overall data reduction.
  - Increment `DataSize` / full `DataSize` gives the change rate.
- **`Stats.DedupRatio` and `Stats.CompressRatio` are percentages:** the factor is 100 ÷ value. 33 means 3.0× dedupe and 64 means 1.56× compression. Their product (4.7×) matches `DataSize / BackupSize` (4.65×).
- **`ApproxSize` on a restore point** is VBR's approximate size of the source workload, not of the backup.
- **`CStorage.IsFull` marks a full backup file:** True on `.vbk`, False on `.vib` (13.1.2.57), True on `.vbk` on 12.3.2.3617 and 13.2.0.193. Application plug-in files (`.vab`) read False, with `IsIncrementalFast` True (13.2.0.193).

## Job Links: Imported vs Orphaned

- **`CBackup.IsImported` exists but isn't documented.** It's True on an imported backup, and False on an orphaned backup and on a normal per-machine child. Check both the backup and its parent.
- **An all-zero `JobId` covers two cases,** imported (Disk (Imported)) and orphaned (Disk (Orphaned)). Only `IsImported` tells them apart.
- **`CBackup.BackupPolicyTag` is the Id of the job the backup was created under.** It's still set after the backup is imported. It also links a backup to its job after the job is renamed, because a backup's `JobName` keeps the old name.
- **Listing jobs:** `[Veeam.Backup.Core.CBackupJob]::GetAll()` returns most job types, including agent, copy and `SimpleBackupCopyParentWorker` jobs. It does **not** return `SimpleBackupCopyWorker`, `EpAgentManagement` or backup-to-tape jobs; a child backup's `GetJob()` resolves those (13.1.2.57, 13.2.0.193). Its enabled flag is `IsScheduleEnabled`. `Get-VBRComputerBackupJob` and `Get-VBRBackupCopyJob` use `JobEnabled`.
- **Tape jobs come from `Get-VBRTapeJob`:** the collector lists them there because `GetAll()` doesn't return them. `Type` reads `BackupToTape` or `FileToTape`, and `Enabled` reads True. (13.1.2.57, 13.2.0.193)
- **`CBackupJob.GetAll()` returns hypervisor plug-in jobs** (`VmbApiPolicyTempJob`: AHV, Proxmox, HPE Morpheus VME), with retention in the same option tree as a VMware job. Proxmox and Morpheus backups' `JobId` matched them, and their restore points read `Linked` (13.1.2.57, 13.2.0.193). None of the typed job cmdlets the collector queries returns them.
- **Azure IaaS backups carry no job Id; their job carries their `BackupPolicyTag`.** The backup reads `JobType` `VmbApiPolicyTempJob`, `TypeToString` 'Azure IaaS Backup', an all-zero `JobId`, `IsImported` True, a `BackupPolicyTag` that is no job's Id, and `BackupPlatform.IsVmbAPIPlatform` False; `CBackupJob.GetAll()` lists exactly one job of the same name and `JobType` (13.1.2.57). The Azure IaaS job (JobType `VmbApiPolicyTempJob`, from `CBackupJob.GetAll()`) has a `BackupPolicyTag` property equal to its backups' `BackupPolicyTag` (13.1.2.57). Without a link the backup would read `NoJob` with retention `None`. When the job list loaded, the `JobId` is empty, the backup is imported, the `JobType` is `VmbApiPolicyTempJob` and `IsVmbAPIPlatform` isn't True, the collector reads `LinkedByPolicyTag` if exactly one listed job (any source's object) carries the backup's non-zero `BackupPolicyTag` and has the same `JobType`, else, when no listed job carries the tag, `LinkedByName` if exactly one listed job has the same name (case-sensitive) and `JobType`. Two jobs carrying the tag leave it `NoJob` (mock-tested only). The matched job's Id is written as `LinkedJobId`. Either way its retention is that job's (`Job`), and `PolicyTagJobName` names the one job that carries the tag. `JobId` is kept as VBR reports it. The name rule is mock-tested only.
- **Reported outside our labs: on 12.3.x, `Get-VBRJob` and `Get-VBRPluginJob` can return no Nutanix AHV jobs at all,** while the jobs keep producing restore points. Seen on one 12.3.2.4465 environment; on 13.1, `Get-VBRJob` did return them. vHC fell back to `CBackupJob.GetAll()` for this ([VeeamHub/veeam-healthcheck#222](https://github.com/VeeamHub/veeam-healthcheck/issues/222)). Not reproduced here: our 12.3.2.3617 lab had no AHV jobs. It's why the collector keeps `GetAll()` as its main job source on every version.

What VBR does with each kind of backup (VBR v13 User Guide):

| | Background retention | Can go to the archive tier |
|---|---|---|
| Orphaned | Yes, using the deleted job's last known settings | Yes, if it has GFS flags |
| Imported | No | No |

## Backup Nesting

- **A child backup can carry its own job's Id, not its parent's.** A Proxmox policy's per-VM child backups carry the Id of their per-VM job (JobType `EndpointBackup`), and a backup copy's worker backups the Id of the worker job (`SimpleBackupCopyParentWorker`); both jobs are listed by `CBackupJob.GetAll()` (13.1.2.57). The collector writes it as `OwnJobId`, beside the top-level backup's `JobId`.
- **A backup copy's per-VM child carries a hidden worker job's Id.** Its `JobId` names a per-VM worker job that `CBackupJob.GetAll()` doesn't list. `[Veeam.Backup.Core.CBackupJob]::Get([guid]<id>)` returns it with JobType `SimpleBackupCopyWorker`, `IsWorkerJob` True, `IsChildWorkerJob` True, and `ParentJobId` = the Id of a `SimpleBackupCopyParentWorker` job that `GetAll()` does list (13.1.2.57). The collector writes that `ParentJobId` as `OwnParentJobId` when `OwnJobId` isn't a listed job, so the ParentWorker job joins to its backups. A per-machine agent backup's hidden job is JobType `EpAgentManagement` ('Linux Agent Backup'), reads `IsWorkerJob` and `IsChildWorkerJob` False, and has the listed agent policy job as `ParentJobId` (13.1.2.57), so the collector doesn't check `IsChildWorkerJob`; it writes the `ParentJobId` only when it names a listed job. A `SimpleBackupCopyWorker` can also read `IsChildWorkerJob` False with an empty `ParentJobId` ('Backup Copy', 13.1.2.57): its backups' `OwnParentJobId` stays empty. `CBackupJob.Get` returns nothing for some hidden job Ids (13.1.2.57). The probe section "Hidden jobs (OwnJobId not in Jobs)" dumps each one.
- **`Get-VBRBackup` mostly returns top-level backups.** Children come from `FindChildBackups()` (or `GetAllChildBackupsIncludingThis()` filtered on `IsChildBackup`). A child's `ParentBackupId` is its parent's `Id`. (13.1.2.57, 13.2.0.193)
- **But `Get-VBRBackup` can also list a backup that has a parent.** On one server it listed an `EpAgentManagement` backup and a `Backup` backup whose `ParentBackupId` was set while `IsChildBackup` read False, and the parent was listed too. Use `ParentBackupId` rather than `IsChildBackup` to tell levels apart, and de-duplicate by `Id` when combining listed backups with `FindChildBackups()`. (13.2.0.193) The collector finds children the same way for restore points and for `Backups_*.csv` rows: both calls, minus the backup itself, de-duplicated by `Id`.
- **Child levels by parent JobType** (13.1.2.57, 13.2.0.193):

  | Parent JobType | Child JobType |
  |---|---|
  | `PerVmParentBackup` (a VM backup job's parent; not `Backup`) | `Backup`, one per VM |
  | `SimpleBackupCopyPolicy` | `SimpleBackupCopyWorker`, one per source, named `Copy\Source - machine` |
  | `EpAgentBackup` | `EpAgentManagement` |
  | `EpAgentPolicy` | `EndpointBackup` |
  | `VmbApiPolicyTempJob` (AHV, Proxmox, Morpheus) | one per VM |

- **`BackupPolicyTag` is the durable job link.** On VM, copy and agent children it holds the top-level job's Id, even when the child's `JobId` is all zeros. Not on plug-in children. A copy child's `JobName` keeps the copy job's old name after a rename. (13.1.2.57, 13.2.0.193)
- **On a child backup, `AnyParentId` equals `ParentBackupId`,** and `HasTwoParents` is False. (12.3.2.3617)
- **A per-machine parent has no metadata file of its own** (`IsMetaExist` False, `MetaVersion` -1). Each child has one. Read metadata members on the child. (13.1.2.57, 13.2.0.193)
- **`CBackup.VmCount`** is the backup's workload count, and 0 on an empty backup. (13.1.2.57, 13.2.0.193)
- **A child's own job link can disagree with its parent's.** A `VmbApiPolicyTempJob` child read retention source `None` under an `Unknown` parent, and an `EpAgentManagement` child `FormerJob` under a `Job` parent (13.2.0.193). So `Backups_*.csv` copies retention, its source and the policy columns from the top-level ancestor (walking `ParentBackupId`), not from the child's own context.

## NAS Backups

NAS (file share and object storage) backups have no rows yet (#46); these facts come from the probe section `NAS backups (#46)`.

- **`Get-VBRBackup` lists no NAS backup,** and the restore point sweep returns none of their points. `Get-VBRUnstructuredBackup` lists them (`VBRNASBackup` for file shares, `VBRUnstructuredBackup` for object storage), and `Get-VBRUnstructuredBackupRestorePoint` with no parameter returned every point that `-Backup` returned backup by backup. (13.1.2.57, 13.2.0.193)
- **A point (`VBRNASBackupRestorePoint`) carries `Id`, `BackupId` (the `Get-VBRUnstructuredBackup` Id), `ServerName` and `ServerId` (the share or bucket), `CreationTime`, `Type` and `IsComplete`.** No size and no repository. (13.1.2.57, 13.2.0.193)
- **Each share or bucket has its own `CNasBackup`,** found with `[Veeam.Backup.Core.CNasBackup]::GetByNasPointId(point Id)`; its `Info.BackupId` is the `Get-VBRUnstructuredBackup` Id. An object storage backup of two buckets had two. (13.1.2.57, 13.2.0.193)
- **Short-term size is per `CNasBackup`, not per point.** `GetNasBackupShortTerm().Info.DataSize` and `.MetaSize` read the same from the newest and the oldest point of every share with more than one point. So sum them once per distinct `CNasBackup`, never across points. `[Veeam.Backup.Core.CNasBackupPoint]::Get(point Id).Info.ProtectedSize` varies by point: it's the source size at that point. (13.1.2.57, 13.2.0.193)
- **That size doesn't match the console yet (TBC).** For one backup it read about 2% under the console's figure, by about its own `MetaSize`. The short-term part's `GetNasBackupTermExtentInfo()` returned two items on that backup and one or none on others, and `CNasBackup.GetSizeByRepository(Guid)` exists; the probe now reads both. (13.2.0.193)
- **No part carries a repository Id:** `RepositoryId` is empty on `CNasBackup`, its `Info` and its short-term part. `CNasBackup.FindCacheRepositoryId()` returned one repository for every backup on a server, the one to Vault Archive included, so it names the metadata cache, not the target. A NAS job's target is its `Get-VBRUnstructuredBackupJob` `ShortTermBackupRepository`; a NAS copy job's is `CBackupJob.TargetRepositoryId`. (13.2.0.193)
- **A NAS backup copy is its own backup,** with `JobType` `NasBackupCopy` on its job. A copy whose job is gone has `JobId` `Guid.Empty`. (13.2.0.193)
- **A backup straight to a Vault Archive repository has a short-term part, stored on the archive repository;** it has no long-term part. (13.2.0.193)
- **Long-term parts are untested (TBC).** `GetNasBackupLongTerm()` throws "Nas backup long term with nas backup id ... is not found" where there is none; `FindNasBackupLongTerm()` returns null. `HasAnyLongPoint()` was False on every backup, including those whose job has a long-term repository set. (13.1.2.57, 13.2.0.193)

## Job Settings

- **Retention on the `CBackupJob` option tree:** `Options.BackupStorageOptions`, `BackupStorageOptions` and `GetOptions().BackupStorageOptions` hold identical values for every job type (13.1.2.57, 13.2.0.193):
  - `RetentionType` is `Days` (`Cycles` on replicas).
  - `RetainDaysToKeep` and `RetainCycles` are both always filled; read the one `RetentionType` names.
  - Deleted items: `EnableDeletedVmDataRetention` and `RetainDays`.
- **Unstructured (NAS) jobs are the exception:** their `BackupStorageOptions` don't hold the job's retention (7 against a real 28 days). Use `Get-VBRUnstructuredBackupJob` (`ShortTermRetention*`, `LongTerm*`). (13.1.2.57, 13.2.0.193)
  - Its properties are `ShortTermRetentionType` (`Daily` in every lab) and `ShortTermRetentionPeriod`, `LongTermRetentionPeriodEnabled`, `LongTermRetentionType` (`Yearly`) and `LongTermRetentionPeriod`. The long-term type and period are filled (`Yearly`, 3) even when `LongTermRetentionPeriodEnabled` is False. (12.3.2.3617, 13.1.2.57, 13.2.0.193)
  - Its target is `ShortTermBackupRepository` (a `CBackupRepository`). One `NasBackup` job's `CBackupJob.Info.TargetRepositoryId` named no repository, so the collector reads the NAS object first. (13.2.0.193)
  - A NAS backup copy job (`NasBackupCopy`, from `CBackupJob.GetAll()` and `Get-VBRNASBackupCopyJob`) reads 7 days in its option tree, like the NAS job whose real value is 28; whether that is its real retention is not known yet (TBC). (13.2.0.193)
- **GFS is on only when `Options.GfsPolicy.IsEnabled` and the period's `.IsEnabled` are both True.** They can disagree. Counts are in `.KeepBackupsForNumberOf*`. (13.2.0.193)
- **Application backup policies (VBR-managed plug-ins) aren't returned by `CBackupJob.GetAll()`.** Only `Get-VBRApplicationBackupJob` lists them, so the collector queries it. Each managed policy also creates one `Get-VBRPluginJob` job per protected host (`IsStandalone = False`), named `<policy name>\<host> <workload> backup (<repository>)`, and the backup's `JobId` points to that per-host job, not to the policy. No ID was found that links the per-host job to its policy (`ParentJobId` empty, `FindParentJob()` empty), so the only link is the name prefix before the `\`. Standalone plug-in jobs (`IsStandalone = True`) have no policy. `VBRApplicationBackupJob` has no `JobType` or `IsScheduleEnabled`: its type is `ApplicationType` (`MSSQL`, `SAPHANA`, `OracleRMAN`, `MongoDB`) and its enabled flag `ScheduleEnabled`. (13.2.0.193) Its `VBRApplicationBackupJob` has `RetentionPolicy` (Int32, in **days**: the console's Storage step labels it "days", with no restore-point option, on SQL and SAP HANA policies; the docs' "restore points or days" wording doesn't apply to these policies) and `GFSOptions` (`VBRComputerGFSOptions`, with `Weekly`/`Monthly`/`YearlyGFSEnabled` and `*Options.RetentionPeriod`). Unmanaged plug-in jobs from `Get-VBRPluginJob` (`VBRPluginBackupJob`) expose no retention; it's set on the plug-in side. (13.2.0.193)
- **Typed equivalents** (13.1.2.57, 13.2.0.193):
  - Agent jobs: `DeletedComputerRetentionEnabled`/`DeletedComputerRetentionPolicy`, `GFSRetentionEnabled`, `GFSOptions.*GFSEnabled`.
  - Backup copy jobs: `RetentionType`/`RetentionNumber`, `GFSOptions`. `VBRBackupCopyJob.GFSRetentionEnabled` exists on 13.2.0.193 only.
- **`GetOptions().GenerationPolicy` is default filler.** Don't read retention from it. (13.1.2.57, 13.2.0.193)
- **The storage-level retention getters return nothing useful:** `CStorage.FindStorageGfsDates()` returned an empty object (`IsEmpty` True) and `FindRetentionHold()` null on GFS storages. `CBackup.FindVeeamZipRetention()` doesn't exist on 12.3. (12.3.2.3617)
- **An orphaned backup has no last-known retention.** `BackupPolicyTag` survives the job's deletion, but `CBackupJob::Get(tag)` then returns null, and GFS storages carry no expiry. For a detached or imported backup whose job still exists, `Get(tag)` returns that job. (13.1.2.57, 13.2.0.193)
- **Backup copy jobs (`Get-VBRBackupCopyJob`)** (13.1.2.57, 13.2.0.193):
  - Properties: `Mode` (Immediate), `BackupJob`, `SourceRepository`, `Backup` and `TargetRepository`.
  - `TargetRepository.Id` equals `CBackupJob.Info.TargetRepositoryId`, and is the SOBR's Id when the target is a SOBR.
  - The cmdlet never returns worker jobs, and `GetObjectsInJob()` returns nothing.
  - `PeriodicModeScheduleEnabled` reads True on Immediate jobs, so it isn't a mode signal.
  - `CBackupJob.LinkedJobIds` names a copy job's source jobs, and `LinkedRepositoryIds` its source repositories. Both are filled on `SimpleBackupCopyPolicy` and `SimpleBackupCopyParentWorker` jobs, including a disabled one. (12.3.2.3617)
- **Settings that block a Move to object storage are on `CBackupJob.Options`** (13.1.2.57, 13.2.0.193):
  - `BackupTargetOptions.Algorithm`. Every job read `Increment` on all four lab servers (12.3.2.3617, 13.1.2.57, 13.2.0.193 twice); no other value seen yet.
  - `TransformFullToSyntethic` (sic), `TransformToSyntheticFull`, `TransformIncrementsToSyntethic` and `TransformToRollbacks`.
  - `GenerationPolicy.EnableCompactFull`.
  - Agent jobs use `SyntheticFullOptions.Enabled` and `CompactFullOptions.Enabled` instead.

## Encryption

- **`CStorage.IsEncrypted` is the per-file flag** (also on `.Info`). `CBackup.EncryptionState` reads `Unencrypted` or `Decrypted` (inferred: encrypted, key held by VBR). `COib` has no encryption property. (13.1.2.57, 13.2.0.193)
- **A capacity-tier shadow storage's `IsEncrypted` follows the job's encryption, not the capacity tier's.** An unencrypted backup offloaded to an encrypted capacity tier reads False. (13.1.2.57)
- **Per-file crypto key IDs differ for every file,** so they can't show a password change. The job's key is `CBackupJob.Info.PwdKeyId`. (13.1.2.57, 13.2.0.193)
- **`Get-VBREncryptedBackup` returns only imported backups still locked without their password,** and those are absent from `Get-VBRBackup`. (13.1.2.57, 13.2.0.193)
- **Its objects are `Veeam.Backup.PowerShell.Infos.VBRImportedEncryptedBackup`,** with `Id` (a Guid), `Name`, `Path`, `IsMetaV2` and `SupportMasterKey`. The Ids appear in no other `Backups` or `RestorePoints` row. The collector fills `BackupId` and `BackupName` from them; `Path` isn't mapped. (13.1.2.57, 13.2.0.193)
- **A `Partial` encryption rollup was seen in a lab** (12.3.2.3617).
- **A partly encrypted backup reads `EncryptionState` `Decrypted`,** the same as a fully encrypted one: its oldest file read `IsEncrypted` False and its newest True. So `Decrypted` means "any file encrypted". Roll None / Partial / All up from each storage's `IsEncrypted`. (12.3.2.3617)
- **`CBackup.IsExistsNonEncryptedObject()` is True on encrypted and unencrypted backups alike,** and `GetUnencryptedObjects()` returned one object on every backup. Neither shows partial encryption. (12.3.2.3617)
- **Standalone encryption is read from `Get-VBREPPermission -Repository <repo>` `.IsEncryptionEnabled`** ("Encrypt standalone application backups stored in this repository"). On a SOBR the cmdlet works too: it returned `IsEncryptionEnabled` False with no error (13.1.2.57, 13.2.0.193), so SOBR rows are filled; extents aren't read. A True value hasn't been seen in a lab yet (provisional, #22).

## Chain Format

- **`CBackup.IsTruePerVmContainer` is True only on the parent of `PerVmParentBackup` and `SimpleBackupCopyPolicy` chains,** and False on every child. Read it on `GetParentOrThis()`. (13.1.2.57, 13.2.0.193)
- **False doesn't mean a legacy format.** The flag is also False on agent, plug-in, `EndpointBackup`, `Replica`, `ABRRescan` and standalone VMware backups. (13.1.2.57, 13.2.0.193)
- **Repository flags carry no information on repositories created on v13.** `SplitStoragesPerVm` is always True, and `Options.OneBackupFilePerVm` is null on object storage. `CStorage.IsSingleStorage` isn't a chain-format signal. (13.1.2.57, 13.2.0.193)
- **`CBackup.GetPerVmState()` states the chain format directly.** Its `PerVmState` reads `TruePerVm (JobLvl backup and all child is TruePerVm)` or `Legacy (JobLvl backup is not TruePerVm container)`. A legacy chain also has `SplitState`, e.g. `SingleStorage (SplitState by actual backup)`, or `SingleStorage (By worker backup)` on agent backups. (12.3.2.3617)
- **A single-file chain (format 3) looks like this:** a `Backup` job's top-level backup with no children, `IsTruePerVmContainer` False, `GetPerVmState` `Legacy` / `SingleStorage`, and every storage file holding several `ObjectId`s. `IsMixedSplitVmSingleStorageBackup()` read False. (12.3.2.3617)
- **Not yet seen:** a per-machine chain with a single metadata file (format 2) (TBC).
- **`GetPerVmState()` reads the same way on 13.2.0.193** as on 12.3.2.3617, and `IsMixedSplitVmSingleStorageBackup()` read False on every backup sampled there.
- **Hypervisor plug-in backups are per-machine by structure, not by `GetPerVmState()`.** `CBackup.BackupPlatform` (an object with `Platform`, `PlatformId`, `IsVmbAPIPlatform` and more) reads `IsVmbAPIPlatform` True on Proxmox, AHV and Morpheus `VmbApiPolicyTempJob` backups and their children (13.1.2.57, 13.2.0.193), and False on an Azure IaaS backup, which shares that `JobType` (13.1.2.57). Each is a parent with one child backup per VM, each child its own `.vbm` and one `ObjectId`; VBR 13 documents Move Backup for Proxmox. A `SimpleBackupCopyPolicy` copy of Proxmox backups reads False on its parent and True on its children, and its `GetPerVmState()` reads `Legacy (JobLvl backup is true per vm, but worker backups is not)` / `SingleStorage (By worker backup)`, the same text an agent backup gives: a false single-file reading (13.1.2.57). So the collector writes `PerMachine` for a `VmbApiPolicyTempJob` top-level backup reading True, and for a backup copy whose children are at least one and all read True, ignoring `GetPerVmState()` there (its text still goes to `PerVmStateRaw`). Public cloud backups (False, or unreadable) stay empty.
- **`IsTruePerVmContainer` doesn't decide the format; a readable state does.** A `PluginBackupCopyPolicy` parent reads `IsTruePerVmContainer` True with `PerVmState` `Legacy (JobLvl backup is true per vm, but worker backups is not)`, as does one `SimpleBackupCopyPolicy` parent. Other `SimpleBackupCopyPolicy` parents read `Legacy (JobLvl backup is true per vm, but worker backups is not)` with `SplitState` `Undefined (SplitState by actual backup)` (13.2.0.193). Those parents and their children were empty, jobless backup objects (0 files, `JobLinkState` `NoJob`) that `Get-VBRBackup` still returns but the console doesn't show; with no files, VBR can't tell the split state. So the collector leaves `ChainFormat` empty for `SplitState` `Undefined`. A top-level `Backup` with the flag False reads `TruePerVm` on one server and `Legacy` / `SingleStorage` on another. (12.3.2.3617, 13.2.0.193) So the collector uses the flag only when `GetPerVmState()` can't be read, and only on VM backup and backup copy jobs.

## Repository Space

- **Capacity and free space come from `GetContainer()`** (13.1.2.57, 13.2.0.193): `CachedTotalSpace` and `CachedFreeSpace`, each a size with `InBytes` (also `InGigabytes` and others). This is what vHC reads. They match the console's Capacity and Free columns for Data Domain, HPE StoreOnce, Linux, Windows, hardened, S3 and Vault repositories with a size limit.
- **`GetContainer()` is on the core repository object**: `Get-VBRBackupRepository` returns one (`CBackupRepository`, or an adapter such as `CAzureRepositoryAdapter` for object storage), and so does a performance extent's `.Repository`. `Get-VBRCapacityExtent` and `Get-VBRArchiveExtent` return PowerShell info objects (`VBRDataCloudVaultRepository`, `VBRAzureArchiveRepository`) with no `GetContainer()`; the collector reads `CBackupRepository.Get(<Id>)` for those (not yet verified).
- **No size limit reads -1**: an unlimited Vault, a Vault Archive repository and an ABR's `AbrVirtual` repository cache -1 for both. The console shows N/A there; the collector leaves both empty.
- **A Vault on AWS reads Type `VeeamVaultAws`** (13.1.2.57).
- **A Vault on Azure listed as an external repository reads Type `VeeamVaultAzureExternal`** (13.1.2.57): see the next note.
- **An external repository has no capacity.** Its container reads capacity equal to the backups' size and 0 free (13.1.2.57), or 0 and 0 for an empty Azure blob external repository (12.3.2.3617), so the collector leaves `CapacityBytes` and `FreeBytes` empty there. `GetRepositoryBackupsSize` does read its used space: 12.2 GB for 11.4 GiB of backups. It doesn't expose the immutability properties; `ObjectLockEnabled` reads True on a Vault container, and the collector writes that as `ImmutabilityEnabled`.
- **An Azure IaaS backup's repository is in no listing.** Its `RepositoryId` isn't returned by any repository cmdlet and `CBackupRepository.Get(<Id>)` returns nothing, though its files live in a Vault blob container (13.1.2.57). It is an external repository (13.1.2.57): `Get-VBRExternalRepository` threw on that server ("The specified external repository type is invalid"), but the static `[Veeam.Backup.ExternalRepository.CExternalRepository]::GetAll()` returned the server's two external repositories, both Type `VeeamVaultAzureExternal`, and `CExternalRepository.Get([guid]<Id>)` (also `Find(Guid)`) returned one with `Id`, `Name`, `Description`, `Type`, `Group` `ExternalRepository`, `Path`/`FriendlyPath` (`azureBlob://...`), `ObjectLockEnabled` True, `IsReadOnly` True, `Options`/`AzureOptions` and `Info` (`CExternalRepositoryInfo`). The Azure IaaS backups' `RepositoryId` is one of those Ids. The collector lists them with `GetAll()` (the cmdlet only when that fails or returns nothing), gives each a Repositories row of Kind `ExternalRepository` (`IsVault` True for `VeeamVaultAzureExternal`), tries `CExternalRepository.Get` for an Id `CBackupRepository.Get` misses, and resolves backups on those Ids to them. Their space columns follow the note on external repositories under Repository Space: no capacity or free space, used space from `GetRepositoryBackupsSize`, object lock as immutability. The probe section "External repositories and unresolved repository Ids" says which source listed them.
- **The console's Used Space is `[Veeam.Backup.Core.CBackupRepository]::GetRepositoryBackupsSize(<repository Id>)`**, a static method returning bytes (13.2.0.193). It returned 315.7 GiB for a Data Domain and 1498 GiB for an HPE StoreOnce, matching the console's 315.7 GB and 1.5 TB, where capacity minus free was about 44 GiB and 390 GiB. Called on a repository object instead of the class, it fails ("does not contain a method"): `GetMethods()` lists static methods without saying so. On object storage it also returns a figure, with or without a size limit. It equals the sum of the files of the backups the collector lists on that repository (13.2.0.193: 102.4, 236.3, 315.7 and 837 GB). The console doesn't always show it: on an S3 repository with a size limit the console's Used Space was capacity minus free (114.9 GB for 102.4 GB of backups), and on an unlimited Vault it showed 139.6 GB for 236.3 GB of backups, a cached figure until a rescan. It matched the console on a 64 GB and a 4.9 GB Vault and on a 4.8 GB Vault Archive repository, and on Object First within 10 GB (839.5 vs 849.1 GB). **On capacity and archive extents it returns 0** although they hold data (95-156 GB on four capacity extents, 12.3.2.3617 and 13.1.2.57): it doesn't count offloaded data under the extent, so the collector leaves `UsedBytes` empty on those rows. `GetAllocatedSpace(CBackupRepository)` on a Cloud Connect repository returns a `DataSize`, not used. `UpdateUsedSpace` and `UpdateSpaceInfo` change state: never call them.

## Scale-Out Tiers

- **`VBRScaleOutBackupRepository` has undocumented tier properties** (13.1.2.57, 13.2.0.193):
  - Capacity tier: `EnableCapacityTier`, `CapacityExtents` (plural; also `CapacityExtent`), `CapacityTierCopyPolicyEnabled`, `CapacityTierMovePolicyEnabled`, `OperationalRestorePeriod`.
  - Archive tier: `ArchiveTierEnabled`, `ArchiveExtent`, `ArchiveTierCopyPolicyEnabled`, `ArchiveTierMovePolicyEnabled`, `ArchivePeriod`, `CostOptimizedArchiveEnabled`, `ArchiveFullBackupModeEnabled`.
  - Encryption: `EncryptionEnabled`, `ArchiveTierEncryptionEnabled`.
- **The copy/move flags stay True when their tier is disabled.** Read them together with `EnableCapacityTier` / `ArchiveTierEnabled`. (13.1.2.57, 13.2.0.193)
- **`ArchivePeriod` is the archive tier's "archive GFS backups older than N days"** (user-confirmed against the console, #22). It read 90 on every SOBR, including ones with the archive tier off, so it means nothing while the tier is off.
- **Performance-tier immutability:** `$extent.Repository.GetImmutabilitySettings()` gives `IsEnabled`, `IntervalDays` and `ImmutabilityMode`. `IntervalDays` is set even when `IsEnabled` is False. (13.1.2.57, 13.2.0.193)
- **Object-storage tiers:**
  - A DataCloudVault capacity repository has no `BackupImmutabilityEnabled`, only `ImmutabilityPeriod` and `ImmutabilityMode` (`BackupRetention` / `RepositoryRetention`). (13.1.2.57, 13.2.0.193)
  - On an AzureArchive repository, `BackupImmutabilityEnabled` can be False while a period is set. (13.1.2.57)
- **`ImmutabilityMode` values seen:** `ByRepositorySettings`, `ByRetentionSettings`, `BackupRetention` and `RepositoryRetention` (13.1.2.57, 13.2.0.193). It reads empty on 12.3.2.3617.
- **Extent `Status` `Maintenance` was seen** on a performance extent (12.3.2.3617).
- **The same Vault reports two types:** `Type` VeeamVault as a performance extent or repository, and DataCloudVault as a capacity extent. (13.1.2.57, 13.2.0.193)
- **A capacity or archive extent's `Id` equals its repository's `Id`.** (13.1.2.57, 13.2.0.193)
- **An Application Backup Repository (ABR) shows as a backup and a virtual repository.** (13.2.0.193)
  - `Get-VBRBackup` doesn't list its backup; the unscoped `Get-VBRRestorePoint` reaches it. The backup is named after the ABR, with JobType `ABRRescan` and no job (`Get-VBRApplicationBackupJob` returned nothing).
  - Its restore points are the ABR's ZFS snapshots, one per `Get-VBRApplicationBackupSnapshot` entry, and read `BackupSize` and `DataSize` 0.
  - The backup's repository has `Type` AbrVirtual. No cmdlet lists it; `CBackupRepository.Get(<Id>)` returns it.
  - `Get-VBRApplicationBackupRepository` returns the ABR itself (server, ZFS pool, mount path, `RetentionDays`) with a different `Id`, which the snapshots' `RepositoryId` matches. The probe file dumps both cmdlets and the ABR backup to work out how to link them.
- **No cmdlet lists a Veeam Data Cloud Vault Archive repository that a NAS job backs up to directly.** `Get-VBRBackupRepository`, `Get-VBRObjectStorageRepository` and `Get-VBRArchiveObjectStorageRepository` all leave it out. `[Veeam.Backup.Core.CBackupRepository]::Get(<Id>)` returns it, as does the NAS job's `ShortTermBackupRepository`: `Type` VeeamVaultAzureArchive, `Group` ArchiveRepository, `ObjectLockEnabled` True, `IsObjectStorageRepository` False. The job's `Info.TargetRepositoryId` is that repository's `Id`. (13.2.0.193)
- **On VBR 12.3:**
  - These are absent: `ArchiveTierCopyPolicyEnabled` and `ArchiveTierMovePolicyEnabled` on the SOBR, and `ImmutabilityMode` on capacity and archive repositories.
  - These are present: the capacity-tier properties, `ArchivePeriod` (90 again) and `GetImmutabilitySettings()` on performance extents.

  (12.3.2.3617)

## Backup Server

- **`Get-VBRServer` lists the backup server as `Type` `Local`,** with `TypeDescription` "Microsoft Windows server". (12.3.2.3617) On 13.1.2.57 and 13.2.0.193, `Get-VBRServer -Type Local` returned nothing (TBC whether the unfiltered list has it there).
- **On the Veeam Software Appliance the backup server's host is `Type` `Linux`,** described "Backup server". Its `Id` is the fixed `6745a759-2205-4cd2-b172-8ec8f7e60ef8`, and the Id lookup, a name match against `Get-VBRBackupServerInfo.Name` and `Get-VBRLocalhost` all return that same host. The name differs in case from `Get-VBRBackupServerInfo.Name`, so match case-insensitively. `Get-VBRServer -Type BackupServer` returns nothing. (13.2.0.193)
- **`GetPhysicalHost()` gives the OS:** `CPhysicalHost` with `OsType` (`EHostOsType`, `Linux` here), `OsPlatform` (`X64`), `OsWindowsVersion` (an object, unread on Linux) and `UnixBasedOsInfo` with `Type` `Rocky` and `DistribVersion` `9.6.0.0`. (13.2.0.193)
- **`Get-VBRBackupServerInfo.PatchLevel` was empty** on an unpatched 13.2.0.193.
- **On a 13.2 Windows backup server the host is `Type` `Windows`,** not `Local` as on 12.3, described "Backup server". The fixed host Id and `Get-VBRLocalhost` both return it. The name match failed: run on the server itself, `Get-VBRBackupServerInfo.Name` is `localhost`, not the host's name. `GetPhysicalHost()` gives `OsType` `WinServer2025_24H2`, `OsPlatform` `X64`, `UnixBasedOsInfo.Type` `Unknown` (version `0.0`), and an `OsWindowsVersion` object with no readable properties. So on Windows the version lives only in the `OsType` name. (13.2.0.193)

- **The host-record lookup worked on every lab server:** `PlatformSource` read `HostRecord`, with `Platform` `Windows` on 12.3.2.3617 (Windows Server 2025) and `Appliance` on 13.1.2.57 and 13.2.0.193 (two servers), from the console each run used.

## Running the Collector

- **`Export-Csv` with no rows writes an empty file,** which looks like a failure. The collector writes a header-only file instead.
- **`$script:` scope doesn't exist when the collector is pasted in and run as a function,** so its state is kept in a hashtable changed in place.
- **In tests, `pwsh -File` passes a comma-separated array argument as one string.** Use `pwsh -Command` to pass arrays.

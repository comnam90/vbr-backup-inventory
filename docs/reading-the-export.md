# Reading the Export

How the files `Get-VBRBackupInventory.ps1` writes fit together, what the backup rows look like for each kind of backup, and how to answer common sizing questions from them. The column-by-column reference is in the [README](../README.md#columns); terms are defined in [GLOSSARY.md](../GLOSSARY.md).

An empty cell always means "doesn't apply" or "couldn't be read", never `0` or `False`. Where something is switched off, the cell reads `0` or `False`.

## How the Files Join

```mermaid
erDiagram
    Repositories ||--o{ Backups : "Name = RepositoryName"
    Repositories ||--o{ Jobs : "Id = TargetRepositoryId"
    Jobs ||--o{ Backups : "JobId"
    Backups ||--o{ Backups : "BackupId = ParentBackupId"
    Backups ||--o{ RestorePoints : "BackupId = PointBackupId"
    Backups ||--o{ StorageFiles : "BackupId"
    Backups ||--o{ NasStorage : "BackupId = ShareBackupId"
    Repositories ||--o{ NasStorage : "Id = RepositoryId"
    RestorePoints ||--o{ ObjectStorageRestorePoints : "RestorePointId = MatchedRestorePointId"
```

| From | To | Join on | Notes |
|---|---|---|---|
| `RestorePoints` | `Backups` | `PointBackupId` = `BackupId` | The backup that holds the point: a per-machine child for per-machine chains. Every point joins. |
| `RestorePoints` | `Backups` | `BackupId` = `BackupId` | The point's top-level backup. Use this to roll points up to one backup chain. |
| `Backups` | `Backups` | `ParentBackupId` = `BackupId` | Child to parent. Empty `ParentBackupId` means a top-level backup. |
| `StorageFiles` | `Backups` | `BackupId` = `BackupId` | The backup that holds the file. Every file joins. |
| `NasStorage` | `Backups` | `ShareBackupId` = `BackupId`, `BackupId` = `BackupId` | The share's child row and the NAS backup's parent row. |
| `NasStorage` | `Repositories` | `RepositoryId` = `Id` | The repository that holds the bytes. Unlike `Backups`, this is the repository's own row, not its SOBR's. |
| `Backups`, `RestorePoints` | `Jobs` | `JobId` = `JobId` | The top-level backup's job. Empty or unmatched when the backup has no live job (see `JobLinkState`). |
| `Backups`, `RestorePoints` | `Repositories` | `RepositoryName` = `Name` | There's no repository ID on these rows. For a scale-out repository it's the SOBR's name, so the row to read is the `SOBR` row and its extents (`Sobr` = that name). |
| `Jobs` | `Repositories` | `TargetRepositoryId` = `Id` | Also `CopySourceRepositoryIds`, a semicolon-separated list. |
| `Backups` | `Jobs` | `OwnJobId` = `JobId`, `OwnParentJobId` = `JobId` | The row's own backup's job: per-VM child jobs, and the copy worker jobs whose per-VM workers `Jobs` doesn't list. With `JobId`, every job with backups joins. |
| `Backups` | `Jobs` | `LinkedJobId` = `JobId` | Public cloud backups (Azure IaaS), which carry no job Id, matched to their job by policy tag or name (`JobLinkState` `LinkedByPolicyTag` or `LinkedByName`). |
| `Backups` | `Jobs` | `PolicyId` = `JobId` | Application plug-in backups matched to their application policy by name (`RetentionSource` `PolicyByName`). |
| `ObjectStorageRestorePoints` | `RestorePoints` | `MatchedRestorePointId` = `RestorePointId` | Matched on `ObjectId` + `CreationTimeUtc` among the rows on the point's SOBR (`SobrName`). A cross-check for capacity and archive tier placement. Empty for a point held only on object storage. `RepositoryName` is the capacity or archive extent, or the SOBR when it has more than one extent on that tier. The log counts the unmatched rows by reason. |
| `RestorePoints` | `RestorePoints` | `ObjectId` + `CreationTimeUtc` | The same point in time of the same workload, on different repositories: a backup copy keeps its source point's `CreationTimeUtc`. |

`BackupServer_*.csv` has one row and joins to nothing; `VbrServer` on every other file names the same server.

## Parent and Child Backups

VBR stores many backups as a tree: a parent backup that the job writes to, and child backups below it, one per machine or host. `Backups_*.csv` has a row for every level, so:

- **The job, retention and chain format belong to the top-level backup.** A child row repeats its parent's job columns, retention and `ChainFormat`.
- **The size summary rolls up.** A parent's `StorageFileCount` and `BackupSizeBytes` include its children's files, each file once.
- **To total sizes, use only rows with an empty `ParentBackupId`.** Adding child rows counts their files twice.

The shapes below use synthetic names. `PointsRead` says whether the backup's restore points are in `RestorePoints_*.csv` (`Yes`) or only its files are in `StorageFiles_*.csv`.

**Per-machine VM backup** (VMware, Hyper-V): one child per VM; the points belong to the children.

```text
Job-VM-Daily                       JobType PerVmParentBackup   PointsRead Yes
|-- Job-VM-Daily - vm-app-01       ParentBackupId = parent     PointsRead Yes   <- restore points
`-- Job-VM-Daily - vm-db-01        ParentBackupId = parent     PointsRead Yes   <- restore points
```

A single-file (older format) VM backup has no children: the points belong to the top-level backup.

**Backup copy**: the copy's top-level backup, with a worker child per source machine.

```text
Copy-to-Vault                      JobType SimpleBackupCopyPolicy   PointsRead Yes
`-- Copy-to-Vault - vm-app-01      ParentBackupId = parent          PointsRead Yes   <- restore points
```

**Agent backup**: a child per protected host. VBR's own child flag can read `False` on these children, so levels come from `ParentBackupId` only.

**Hypervisor plug-in backup** (Nutanix AHV, Proxmox, HPE Morpheus VME, JobType `VmbApiPolicyTempJob`): VBR won't list the parent's points, but each per-VM child reads normally.

```text
Job-AHV-01                         JobType VmbApiPolicyTempJob   PointsRead Yes (at least one child read)
`-- Job-AHV-01 - ahv-vm-01         ParentBackupId = parent       PointsRead Yes   <- restore points
```

**Application plug-in backup** (Microsoft SQL Server, SAP HANA, Oracle RMAN): VBR won't list their restore points at all, so they have no `RestorePoints` rows. Their files are in `StorageFiles_*.csv`.

```text
Policy-SQL\sql-01 Microsoft SQL backup (Repo-01)   JobType MSSQLPluginBackup   PointsRead RefusedPlugin
    files -> StorageFiles_*.csv
```

The name before the first `\` is the application policy's name, which is how `RetentionSource` `PolicyByName` finds the retention.

**Plug-in backup copy** (an application plug-in backup copied, for example to a Vault): the parent holds no files of its own. Its child does, and `Get-VBRBackup` doesn't list that child, but the export still gives it a row.

```text
Copy-RMAN-to-Vault                         JobType PluginBackupCopyPolicy   PointsRead RefusedPlugin   BackupSizeBytes = child's
`-- Copy-RMAN-to-Vault\Policy-RMAN\ora-01  ParentBackupId = parent          PointsRead RefusedPlugin
        files -> StorageFiles_*.csv (under the child's BackupId)
```

**Backups with no job**: the same shapes, with `JobLinkState` saying why there's no job. `NoJob`: imported, detached, or never had one (an Application Backup Repository's snapshots read `JobType` `ABRRescan`). `JobNotFound`: the job was deleted (orphaned). Retention for these is in `RetentionSource`: `None` (imported, never removed by background retention), `FormerJob` (detached, its job still exists) or `Unknown`.

**NAS backup** (file share or object storage, JobType `NasBackup` or `NasBackupCopy`): a parent per backup and a child per share or bucket. NAS backups have no storage files, so `StorageFileCount` and the other file columns are empty; `BackupSizeBytes` is the console's Backup Size on the backup's repository, per share, and the parent's is the sum.

```text
Job-NAS-01                         JobType NasBackup     PointsRead Yes   BackupSizeBytes = sum of shares
|-- \\nas-01\share-a                ParentBackupId = parent             BackupSizeBytes = share-a's
`-- \\nas-01\share-b                ParentBackupId = parent             BackupSizeBytes = share-b's
```

- **The repository** is the job's target. A copy whose job is gone reads the repository that holds its data, as far as VBR names one; with neither, `RepositoryName` and the sizes are empty.
- **A share that couldn't be read** keeps its row, keyed on the share's Id rather than its backup's, with an empty size; the parent's size is then empty too, and the log names the share.
- **A copy protects the same share as its source**, so the same share name appears under both backups, each with its own `BackupId`.
- **Its restore points** are in `RestorePoints_*.csv`, one row per point: `PointBackupId` is the share's child row and `BackupId` the parent. They have no `StorageId` and no sizes; the sizes are in `Backups_*.csv` and `NasStorage_*.csv`.
- **The size is on the backup's repository only.** Data a NAS job keeps on its long-term (archive) repository, and the metadata a backup straight to Vault Archive keeps on its cache repository, aren't in it. `NasStorage_*.csv` has those: one row per share and repository, with the repository's roles for that share (`Target`, `LongTerm`, `Cache`, `Extent`) and its `Bytes` there.

**Locked backup**: an imported encrypted backup still locked without its password. One thin row, `PointsRead` `Locked`, with only its name, ID and `RetentionSource` `None`. Its size isn't known and it has no files in `StorageFiles_*.csv`.

## Which File Has the Sizes

Restore points and storage files overlap, so pick one view and stay in it.

| Question | Use | How |
|---|---|---|
| Total size of each backup chain | `Backups_*.csv` | Rows with an empty `ParentBackupId`; sum `BackupSizeBytes`. |
| Size per restore point, tier or GFS period | `RestorePoints_*.csv` plus `StorageFiles_*.csv` | Count each `StorageId` once: several points can share one file, and each repeats the file's size. `StorageFiles` covers the backups whose points aren't listed, so add it to get everything. |
| NAS bytes per repository, long-term and metadata cache included | `NasStorage_*.csv` | One row per share and repository; sum `Bytes`. Each repository appears once per share, whatever its roles. |
| Workload size for calculator inputs | `Measure-VBRSizingInput.ps1` | It already de-duplicates per file and works per job and repository. |

## Recipes

Run these in PowerShell from the folder with the CSV files. Each reads the files with `Import-Csv`; sizes are bytes.

```powershell
$repos   = Import-Csv (Get-ChildItem Repositories_*.csv).FullName
$backups = Import-Csv (Get-ChildItem Backups_*.csv).FullName
$points  = Import-Csv (Get-ChildItem RestorePoints_*.csv).FullName
$files   = Import-Csv (Get-ChildItem StorageFiles_*.csv).FullName
$nas     = @(Get-ChildItem NasStorage_*.csv | ForEach-Object { Import-Csv $_.FullName })   # none before #54
```

**Size per repository**, one figure per backup chain. NAS backups with `NasStorage` rows are left out of `Backups` here and those bytes added instead, so their long-term and metadata cache bytes count on the repository that holds them. An export from before `NasStorage` keeps its NAS backups' `Backups` sizes:

```powershell
$nasIds = @($nas | ForEach-Object BackupId | Sort-Object -Unique)
$chains = $backups | Where-Object { -not $_.ParentBackupId -and $_.PointsRead -ne 'Locked' -and $nasIds -notcontains $_.BackupId } |
    ForEach-Object { [pscustomobject]@{ Repository = $_.RepositoryName; Chain = $_.BackupId; Bytes = $_.BackupSizeBytes } }
$nasBytes = $nas | ForEach-Object { [pscustomobject]@{ Repository = $_.RepositoryName; Chain = $_.BackupId; Bytes = $_.Bytes } }
@($chains) + @($nasBytes) | Group-Object Repository | ForEach-Object {
        [pscustomobject]@{ Repository = $_.Name; Chains = @($_.Group | ForEach-Object Chain | Sort-Object -Unique).Count
            SizeGB = [math]::Round(($_.Group | Measure-Object Bytes -Sum).Sum / 1GB, 1) } } |
    Sort-Object SizeGB -Descending
```

A NAS repository that is a scale-out extent appears under the extent's own name in `NasStorage` (no lab has shown one yet).

**Which repositories are a Vault**: a repository with `IsVault` `True`, or a SOBR with a Vault extent. A Vault capacity extent means the SOBR offloads to a Vault; a Vault performance extent means backups land on it directly. Check the extent rows (`Kind`) to tell which.

```powershell
$vault = @($repos | Where-Object IsVault -eq 'True' | ForEach-Object { if ($_.Sobr) { $_.Sobr } else { $_.Name } }) | Sort-Object -Unique
```

**What already sits on a capacity or archive tier**, each file once:

```powershell
$points | Where-Object StorageId | Sort-Object StorageId -Unique |
    Group-Object RepositoryName, OnPerformanceTier, OnCapacityTier, OnArchiveTier | ForEach-Object {
        [pscustomobject]@{ Where = $_.Name; Files = $_.Count
            SizeGB = [math]::Round(($_.Group | Measure-Object BackupSizeBytes -Sum).Sum / 1GB, 1) } }
```

A file copied to the capacity tier reads `True` on both the performance and capacity tiers. Add `$files` the same way for plug-in backups.

**Where one workload's restore points live**, across repositories, jobs and tiers:

```powershell
$points | Where-Object WorkloadName -like '*vm-app-01*' |
    Group-Object RepositoryName, JobName, OnCapacityTier, OnArchiveTier | Select-Object Count, Name
```

**Copies of the same point** on two repositories: the same `ObjectId` and `CreationTimeUtc`. `Compare-VBRBackupInventory.ps1` does this for a whole repository pair.

**What's in the way of a Move**: chain format on top-level backups, and job settings.

```powershell
$backups | Where-Object { -not $_.ParentBackupId -and $_.ChainFormat } | Group-Object ChainFormat | Select-Object Count, Name
Import-Csv (Get-ChildItem Jobs_*.csv).FullName | Select-Object JobName, JobTypeName, EncryptionEnabled, BackupMethod, SyntheticFullEnabled, CompactFullEnabled, CopyMode, AgentJobMode
```

**What needs encrypting for a Move or Copy to a Vault**: `EncryptionRollup` `None` or `Partial` on top-level backups. Read a point's `IsEncrypted` with the SOBR's `CapacityTierEncryptionEnabled`: a point offloaded to an encrypted capacity tier still reads the job's value.

**Space on disk against backup sizes**, for the reduction a dedupe appliance gives: compare `UsedBytes` (the console's Used Space, the backups' size) with the space used on disk (`CapacityBytes` minus `FreeBytes`). Use repository and performance extent rows; SOBR, capacity extent and archive extent rows have no `UsedBytes`. One Vault can be both a performance extent and a capacity extent: count it once. Capacity minus free also counts anything else stored on the device, so a shared appliance shows a lower ratio than Veeam's data alone gets.

```powershell
$repos | Where-Object { $_.Kind -ne 'SOBR' -and $_.CapacityBytes -and $_.UsedBytes } | ForEach-Object {
    $onDisk = [long]$_.CapacityBytes - [long]$_.FreeBytes
    [pscustomobject]@{ Repository = $_.Name; Type = $_.Type
        OnDiskGB = [math]::Round($onDisk / 1GB, 1); UsedGB = [math]::Round([long]$_.UsedBytes / 1GB, 1)
        Ratio = if ($onDisk -gt 0) { [math]::Round([long]$_.UsedBytes / $onDisk, 1) } else { $null } } }
```

**Backups nothing manages any more**: `JobLinkState` `NoJob` or `JobNotFound` on top-level backups, with `RetentionSource` saying whether anything still removes them.

## What the Export Leaves Out

- **Backups held on tape**, including the `<job> on Tape` backups VBR doesn't flag as tape. They're left out of every file; the log counts them.
- **NAS (file share and object storage) restore points.** NAS backups and their shares are in `Backups_*.csv`, and their bytes on each repository in `NasStorage_*.csv`; the points are still to come ([#51](https://github.com/comnam90/vbr-backup-inventory/issues/51)).
- **The size and files of a locked backup**, until its password is entered.
- **Restore points of application plug-in backups**: VBR won't list them. Their files are in `StorageFiles_*.csv`.
- **Snapshot sizes of an Application Backup Repository**: its restore points read size 0.

The log lists every backup that couldn't be read and why.

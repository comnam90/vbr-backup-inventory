# VBR PowerShell and SDK Notes

How the VBR PowerShell objects behave, as these scripts depend on it. Each fact was checked on a real server unless it's marked (inferred) or (TBC). Builds checked: VBR 13.1.0.411 and 13.1.2.57.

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
- **A parent backup can list its children's points,** so de-duplicate points by `Id`.
- **Plug-in backups make `Get-VBRRestorePoint` throw,** with "encrypted or created by an enterprise application plug-in". This covers AHV, Proxmox and Morpheus. The collector logs these and skips them.

## Tier Placement

| Storage property | Meaning |
|---|---|
| `IsContentInternal` | On the performance tier |
| `IsContentExternal` | On the capacity tier |
| `IsContentFrozen` | On the archive tier |

- The capacity-tier shadow copy is found with `[Veeam.Backup.Core.CStorage]::FindShadowStorageByOriginalStorageId(storageId, capacityExtentId)`.
- **`Get-VBRSOBRObjectStorageRestorePoint`** exposes more than the documentation lists: `Id`, `CreationTime`, `Type` and `Name`. But its `BackupId` doesn't resolve through `Get-VBRSOBRObjectStorageBackup`, whose `JobId` is all zeros. Match those points back on `ObjectId` + `CreationTimeUtc`.
- **`storage.IsImmutable` is unreliable.** It read False on a point that had a future lock date, so derive immutability from `$rp.ImmutableTillUtc`.

## Sizes

- **`Stats.BackupSize` is the size of the whole backup *file*.** In jobs without per-machine files, many VMs share one file, so every one of their points reports the same size. Count each file once, on `StorageId`. In one environment, adding it up per point gave about 20 times the real total.
- **`Stats.DataSize` is the data read before compression and dedupe.** VBR skips free and zeroed blocks, so this is usually well below `ApproxSize`:
  - `DataSize / BackupSize` gives the overall data reduction.
  - Increment `DataSize` / full `DataSize` gives the change rate.
- **`Stats.DedupRatio` and `Stats.CompressRatio` are percentages:** the factor is 100 ÷ value. 33 means 3.0× dedupe and 64 means 1.56× compression. Their product (4.7×) matches `DataSize / BackupSize` (4.65×).
- **`ApproxSize` on a restore point** is VBR's approximate size of the source workload, not of the backup.

## Job Links: Imported vs Orphaned

- **`CBackup.IsImported` exists but isn't documented.** It's True on an imported backup, and False on an orphaned backup and on a normal per-machine child. Check both the backup and its parent.
- **An all-zero `JobId` covers two cases,** imported (Disk (Imported)) and orphaned (Disk (Orphaned)). Only `IsImported` tells them apart.
- **`CBackup.BackupPolicyTag` is the Id of the job the backup was created under.** It's still set after the backup is imported. It also links a backup to its job after the job is renamed, because a backup's `JobName` keeps the old name.
- **Listing jobs:** `[Veeam.Backup.Core.CBackupJob]::GetAll()` returns every job type, including agent, copy and child jobs. Its enabled flag is `IsScheduleEnabled`. `Get-VBRComputerBackupJob` and `Get-VBRBackupCopyJob` use `JobEnabled`.

What VBR does with each kind of backup (VBR v13 User Guide):

| | Background retention | Can go to the archive tier |
|---|---|---|
| Orphaned | Yes, using the deleted job's last known settings | Yes, if it has GFS flags |
| Imported | No | No |

## Running the Collector

- **`Export-Csv` with no rows writes an empty file,** which looks like a failure. The collector writes a header-only file instead.
- **`$script:` scope doesn't exist when the collector is pasted in and run as a function,** so its state is kept in a hashtable changed in place.
- **In tests, `pwsh -File` passes a comma-separated array argument as one string.** Use `pwsh -Command` to pass arrays.

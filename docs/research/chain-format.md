# Research: Where VBR Exposes a Backup's Chain Format

Ticket #7. Status: **candidates only.** Nothing here has been confirmed by a lab run yet. Each candidate lists its source and confidence. A lab probe run decides which one becomes a column.

## Question

VBR has three backup chain formats:

1. Per-machine with separate metadata files ("true per-machine")
2. Per-machine with a single metadata file ("split machine")
3. Single-file (many workloads in one file, "single storage")

Moving backups to object storage needs format 1. Today the collector can only separate per-machine from shared files, by counting workloads per storage file. That count can't tell format 1 from format 2, because both have one workload per file. Is there a direct property, and does it belong to the backup or the repository?

## Short Answer

- **The format belongs to each backup chain, not to the repository.** The v13 User Guide says that changing the repository's "Use per-machine backup files" option doesn't change existing chains, and that neither does moving a backup. The repository flags only describe what a new chain would get. On v13 they don't even do that, because repositories always create per-machine files.
- **Primary candidate: `CBackup.IsTruePerVmContainer`** (bool, undocumented). VeeamHub vHC saw it read False on a backup whose repository had per-machine files turned off. Expected to be True for format 1. Not yet seen on our lab builds.
- **Structural signal: child backups.** A format 1 chain is a parent backup with one child backup per workload, each child with its own .vbm. `CBackup.FindChildBackups()` (Veeam KB4485) and `GetParentOrThis()` show this. The collector already exports `PointBackupId` next to the parent `BackupId`, so this can be partly checked offline today (inferred).
- **Formats 2 and 3 need a second test.** A True/False flag can't separate them. Count distinct `ObjectId`s per `StorageId` in the existing CSV: more than one workload in a file means single-file (format 3).

## Sources

| Ref | Source |
|---|---|
| D1 | VBR 13 User Guide, Backup Chain Formats: https://helpcenter.veeam.com/docs/vbr/userguide/per_vm_backup_files.html |
| D2 | VBR 13 User Guide, Upgrading Backup Chain Formats: https://helpcenter.veeam.com/docs/vbr/userguide/backup_change_type.html |
| D3 | VBR 13 User Guide, Backup Move (Considerations and Limitations): https://helpcenter.veeam.com/docs/vbr/userguide/backup_moving.html |
| D4 | VBR 13 PowerShell Reference, Upgrade-VBRBackup: https://helpcenter.veeam.com/docs/vbr/powershell/upgrade-vbrbackup.html |
| D5 | VBR 13 PowerShell Reference, Set-VBRBackupRepository (`-UsePerVMFile`): https://helpcenter.veeam.com/docs/vbr/powershell/set-vbrbackuprepository.html |
| D6 | VBR 13 PowerShell Reference, VBRScaleOutBackupRepository type: https://helpcenter.veeam.com/docs/vbr/powershell/vbrscaleoutbackuprepository.html |
| D7 | VBR 12 User Guide (archive), Backup Chain Formats: https://helpcenter.veeam.com/archive/backup/120/vsphere/per_vm_backup_files.html |
| D8 | VBR 12 PowerShell Reference (archive), Upgrade-VBRBackup: https://helpcenter.veeam.com/archive/backup/120/powershell/upgrade-vbrbackup.html |
| K1 | Veeam KB4485, Validator CLI and per-machine backups with separate metadata files: https://www.veeam.com/kb4485 |
| V1 | VeeamHub veeam-healthcheck (vHC), `docs/adr/0027-backupid-objectid-grain-correction.md:21` and `:97` (commit 80b6272b) |
| V2 | vHC `CONTEXT.md:21` (same commit) |
| V3 | vHC `vHC/HC_Reporting/Tools/Scripts/HealthCheck/VBR/vHC-VbrConfig/Public/Get-VhcRepository.ps1:37`, `:78`, `:95`, `:108` |

What the docs establish:

- **D1:** In format 1, VBR writes one backup file and one .vbm per workload, and each workload has its own independent chain. Formats 2 and 3 write one .vbm per job. In format 3, all workloads also share one backup file. v13 marks formats 2 and 3 deprecated, and neither can be selected for new repositories.
- **D1 (v13):** "The backup chain format depends on the version of Veeam Backup & Replication used when you added the backup repository." Format 2 could only be selected before v12. Format 3 (Single Storage) could be selected before v13, and such repositories keep working after the upgrade.
- **D1, D2:** Changing the repository's "Use per-machine backup files" option doesn't change how existing chains are written. Format 2 is upgraded in place to format 1 (rebuilds the metadata). Any other change needs a detach and an active full.
- **D3:** Moving a backup doesn't change its format, and "for moving to object storage repositories you can move only per-machine backups with separate metadata files". Moving individual workloads between jobs also needs format 1.
- **D4:** `Upgrade-VBRBackup` converts "per-machine (split machine) to true per-machine" and "does not upgrade single storage backups". These are Veeam's internal names for the three formats, and they match the SDK member names below (`TruePerVm`, `SplitStorages`).
- **D1:** Agent jobs and policies create one backup file per computer or cluster, whatever the repository setting.
- **D1, D7:** New backup copy jobs always use format 1. Copy jobs created before v12 keep their old format: single-file if per-machine was off, format 2 if it was on.

## Format 1: Per-Machine with Separate Metadata Files

### Candidate 1a: `CBackup.IsTruePerVmContainer`

| | |
|---|---|
| Path | `$backup.IsTruePerVmContainer` on the `CBackup` from `Get-VBRBackup`, or from `$rp.GetBackup()` |
| Type | bool (expected) |
| Expected values | True on a format 1 chain. False on format 2 and 3. Unknown on a per-machine child and on agent, plug-in and NAS backups |
| Level | Per backup |
| Source | V1, V2. Not in the PowerShell Reference. Its name matches D4's "true per-machine" |
| Confidence | Medium. vHC saw it read False on a live backup of a multi-VM Hyper-V job whose repository had per-machine files off (all VMs shared one `BackupId`). vHC doesn't record a True reading or the VBR build |
| v12 | Format 1 arrived in v12 (D7), so the property probably exists from v12 on (inferred) |

**Read it on the parent and the child.** The name says "container", so it may be True only on the parent, or False or missing on per-workload children. vHC read it through `$rp.GetBackup()`, which returns the child for a format 1 chain. The collector works on `GetParentOrThis()`, so the probe reads both. `BackupIsImported` already does the same.

The existing probe's `Backup sample` blocks use `Format-List *` on the parent, so the value may already be in past lab probe files.

### Candidate 1b: Child Backups (Parent/Child Structure)

| | |
|---|---|
| Path | `$backup.FindChildBackups()` (children of a parent); `$backup.GetParentOrThis()`; child's parent Id via `ParentBackupId` (name inferred) |
| Type | `CBackup[]` / `CBackup` / Guid |
| Expected values | Format 1: the parent has one child per workload, and each restore point's `BackupId` is a child. Formats 2 and 3: no children, and every point's `BackupId` is the backup itself |
| Level | Per backup |
| Source | K1 calls `$backup.FindChildBackups()` on a format 1 backup to get per-VM child names. The collector already uses `GetParentOrThis()` and records `PointBackupId` as "a per-VM child for per-machine chains" (`scripts/Get-VBRBackupInventory.ps1`). V1 saw one shared `BackupId` across all workloads of a non-true-per-VM chain |
| Confidence | Medium-high that children exist for format 1. Inferred that they never exist for formats 2 and 3 |
| v12 | K1 is written against v12 docs, so `FindChildBackups()` exists on v12 |

**Offline check against current CSVs (inferred):** for one backup (`BackupId`), if any row has `PointBackupId` different from `BackupId`, the chain has children, so it's format 1. If every row has `PointBackupId` equal to `BackupId`, it isn't. Agent backups are the exception to check: they also have per-computer children (inferred), but D1 doesn't say whether that makes them "true per-machine" for moves.

## Format 2: Per-Machine with a Single Metadata File

No direct property was found in the docs. The candidates:

- **Not 1a and not 1b, and each storage file holds one workload.** Use the existing CSV: count distinct `ObjectId` per `StorageId`. This works for format 2 only when 1a or 1b rules out format 1. Source: inferred, from D1 and the collector notes in `docs/vbr-sdk-notes.md` (Sizes).
- **An undocumented member named after "split".** D4 calls this format "split machine", and the repository has `SplitStoragesPerVm` (V3). The backup or its storage may expose a similar flag. The probe's `Get-Member` sweep looks for it. Source: inferred.

## Format 3: Single-File

- **More than one `ObjectId` per `StorageId`** in the existing CSV means single-file. Source: inferred, from D1 (all workloads in the same backup file) and the existing `StorageId` de-duplication in `docs/vbr-sdk-notes.md`. Watch for a single-workload job on a format 3 repository, which looks like per-machine by this count. 1a (False) and the repository flags below are the only way to tell those apart.
- **An undocumented member named after "single storage"** (D4's term). The probe's `Get-Member` sweep looks for it. Source: inferred.

## Repository Flags (Weak, Secondary)

These describe what a repository gives new chains, not what an existing chain is (D1, D2, D3). Use them only as context, or as a tie-breaker for single-workload chains.

| Path | Type | Level | Source | Notes |
|---|---|---|---|---|
| `CBackupRepository.SplitStoragesPerVm` | bool | Repository and SOBR extent | V3 (`:95`, `:108`) | Undocumented. Likely the "Use per-machine backup files" checkbox |
| `CBackupRepository.Options.OneBackupFilePerVm` | bool | Repository | V3 (`:37`) | Undocumented. May be the same setting stored in another place |
| `VBRScaleOutBackupRepository.UsePerVMBackupFiles` | bool | SOBR | D6, V3 (`:78`) | Documented: "each VM ... stored as a separate chain of files" |
| `Set-VBRBackupRepository -UsePerVMFile` | switch | Repository | D5 | v13: "obsolete and is not supported ... Backup repositories always create per-VM backup files." Shows the flag no longer describes v13 behaviour |

None of these tells format 1 from format 2. On a pre-v12 repository with the option on, new chains were format 2. On a v12+ repository they were format 1 (D7).

## Probe Snippet

Paste this into `scripts/Get-VBRBackupInventory.ps1`, inside `#region Probe dump`, just before `Set-Content -Path $probeTxt ...`. It uses the collector's existing `$backups`, `$probe` and `Get-Safe`. It calls only `Get-VBRBackupRepository` and read-only `Get*`/`Find*` methods. It's ASCII and runs on PowerShell 5.1.

```powershell
# Chain format candidates (ticket #7). One sample per JobType, IsTruePerVmContainer value
# and child-count bucket (0, 1, 2+), so each format seen in the lab shows up once. Dumps the
# parent and one child, the values of chain-format members, and the members themselves.
$chainPattern = 'TruePerVm|PerVm|Split|Single|Container|Meta|Child|Parent|Vbm'
$chainKeys = @{}
foreach ($b in $backups) {
    if ($chainKeys.Count -ge 12) { break }
    if (Get-Safe { [bool]$b.IsTapeBackup }) { continue }
    $parent = Get-Safe { $b.GetParentOrThis() }
    if ($null -eq $parent) { $parent = $b }
    $children = @(Get-Safe { $parent.FindChildBackups() } | Where-Object { $null -ne $_ })
    $childBucket = [math]::Min($children.Count, 2)
    $parentFlag = Get-Safe { $parent.IsTruePerVmContainer }
    $key = '{0}|TruePerVm={1}|Children={2}' -f (Get-Safe { [string]$parent.JobType }), $parentFlag, $childBucket
    if ($chainKeys.ContainsKey($key)) { continue }
    $chainKeys[$key] = $true

    [void]$probe.AppendLine("==== Chain format sample [JobType|TruePerVm|Children] = $key  (child count $($children.Count))")
    $pair = [System.Collections.Generic.List[object]]::new()
    $pair.Add(@('Parent', $parent))
    if ($children.Count -gt 0) { $pair.Add(@('Child', $children[0])) }
    foreach ($p in $pair) {
        $label = $p[0]
        $obj = $p[1]
        [void]$probe.AppendLine("-- $label backup Id=$(Get-Safe { $obj.Id }) RepositoryId=$(Get-Safe { $obj.RepositoryId })")
        foreach ($prop in @(Get-Safe { $obj.PSObject.Properties } | Where-Object { $_.Name -match $chainPattern })) {
            $val = Get-Safe { $prop.Value }
            [void]$probe.AppendLine(('   {0} = {1}' -f $prop.Name, $val))
        }
        $members = @(Get-Safe { $obj | Get-Member } | Where-Object { $_.Name -match $chainPattern })
        if ($members.Count -gt 0) {
            [void]$probe.AppendLine(($members | Format-Table Name, MemberType, Definition -AutoSize | Out-String -Width 250))
        }
    }
}

# Repository-level per-machine flags. These describe new chains only, not existing ones.
foreach ($r in @(Get-Safe { Get-VBRBackupRepository -WarningAction SilentlyContinue })) {
    [void]$probe.AppendLine(('==== Repo chain flags: Id={0} SplitStoragesPerVm={1} Options.OneBackupFilePerVm={2} VersionOfCreation={3}' -f
        (Get-Safe { $r.Id }), (Get-Safe { $r.SplitStoragesPerVm }), (Get-Safe { $r.Options.OneBackupFilePerVm }), (Get-Safe { $r.VersionOfCreation })))
}
foreach ($s in @(Get-Safe { Get-VBRBackupRepository -ScaleOut -WarningAction SilentlyContinue })) {
    [void]$probe.AppendLine(('==== SOBR chain flags: Id={0} UsePerVMBackupFiles={1}' -f (Get-Safe { $s.Id }), (Get-Safe { $s.UsePerVMBackupFiles })))
}
```

Notes on the snippet:

- It prints Ids, not names, so a shared probe file doesn't carry customer backup or repository names. The existing probe blocks still print names.
- `VersionOfCreation` (from vHC's repository columns, V3) may record the VBR version a repository was created on. D1 says the format depends on that version, so it is worth seeing beside the flags (inferred).
- `FindChildBackups()` on a backup that isn't a parent should return nothing. If it throws, `Get-Safe` turns that into zero children.

## Proposed Rule, Once Confirmed (Inferred)

Per backup (parent):

1. `IsTruePerVmContainer` is True on the parent or a child, or the parent has child backups: **per-machine, separate metadata** (can move to object storage).
2. Otherwise, any `StorageId` holds more than one `ObjectId`: **single-file**.
3. Otherwise: **per-machine, single metadata**. If the chain has only one workload, it is ambiguous with single-file. Fall back to the repository flags and say so.

A new column could be `ChainFormat` with values `PerMachineSeparateMeta`, `PerMachineSingleMeta`, `SingleFile` or blank, added after the existing columns (CLAUDE.md: columns are a contract).

## Open Questions for the Lab Run

1. **The lab needs legacy chains.** On v13, formats 2 and 3 can't be created on a new repository (D1). A plain 13.1 lab will probably show only format 1, so it would "confirm" one value and nothing else. To see False, the lab needs one of these:
   - a repository created on v11 (format 2 with per-machine on, format 3 with it off) and upgraded;
   - imported legacy backups;
   - a backup copy job created before v12.
2. Does `IsTruePerVmContainer` exist on 13.1.0.411 and 13.1.2.57, and on which object is it True: the parent, the children or both?
3. Do format 2 and format 3 chains ever have child backups? If not, 1b alone separates format 1 from the rest.
4. Agent backups have one file per computer (D1). Are they parent/child, and is `IsTruePerVmContainer` True on them? Does VBR treat them as movable to object storage?
5. What do plug-in, NAS/unstructured and cloud plug-in backups return? The chain formats may not apply to them. D3 says most of them can't be moved at all.
6. Does the `Get-Member` sweep find a direct "split" or "single storage" flag on `CBackup` or `CStorage`, to separate format 2 from format 3 without counting workloads?
7. Are `SplitStoragesPerVm` and `Options.OneBackupFilePerVm` the same setting? What do they read on a v13-created repository, where D5 says the option is obsolete?
8. Does a chain upgraded with Upgrade Backup Chain Format (D2) flip `IsTruePerVmContainer` to True and gain child backups straight away, or only after the next job run?

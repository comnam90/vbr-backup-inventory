# Research: Reading Plug-in Backups (AHV, Proxmox, Morpheus)

Ticket: #10. Status: **candidates only**. Nothing here is confirmed until a lab probe run on VBR 13.1 (13.1.0.411 / 13.1.2.57). Each item gives its source and a confidence level.

## The Question

`Get-VBRRestorePoint -Backup $backup` throws on backups made by the Veeam plug-ins for Nutanix AHV, Proxmox VE and HPE Morpheus VM Essentials, with "Cannot get restore points from backup <name>, because it is encrypted or created by an enterprise application plug-in" (see [vbr-sdk-notes.md](../vbr-sdk-notes.md)). The collector logs the backup and skips it (`scripts/Get-VBRBackupInventory.ps1`, the `catch` after `Get-VBRRestorePoint -Backup`).

What can be read instead? Ideally full restore-point rows. Failing that, per backup: size, workload count, retention, repository and tier.

## Short Answer

1. **Most likely route to full rows: read the per-VM child backups.** A Veeam product manager answered this exact error (VBR 13, AHV) with: take the backup from `Get-VBRBackup`, call `GetAllChildBackupsIncludingThis()`, keep the ones where `IsChildBackup` is true, and pipe them to `Get-VBRRestorePoint`. The Veeam docs say all three plug-ins write a separate chain for each VM, so every plug-in backup should have one child per VM. If the children return ordinary `COib` points, the collector's existing row logic applies unchanged: `GetStorage()`, tier flags, `Stats.*`, `ImmutableTillUtc`, relabelling by `$rp.BackupId`, and de-duplication by `Id`.
2. **Per-backup fallback without restore points:** `CBackup.GetAllChildrenStorages()` / `GetAllStorages()` for sizes and tier flags, `GetLastOibs()` for workload names, `GetJob()` for retention, and `RepositoryId` for the repository. The collector already resolves `RepositoryId`.
3. **vHC doesn't solve this.** Its fallback reads one backup at a time, and it also skips plug-in backups with a WARNING. vHC is still useful for job discovery (`GetJob()` on the backup) and for telling platforms apart (`TypeToString`, session `Platform`).

## Sources

| Key | Source |
|---|---|
| F1 | Veeam R&D Forums, REST API forum, thread "Nutanix AHV 9 Rest API - Protected VMs", https://forums.veeam.com/viewtopic.php?t=101395 (post p=559840). The original post is dated 2025-12-09 (VBR 13, AHV plug-in); the Veeam PM reply is dated 2025-12-10. The original poster did not confirm the workaround. |
| F2 | Veeam forum threads on `GetAllStorages()` / `GetAllChildrenStorages()` for backup sizes, e.g. https://forums.veeam.com/powershell-f26/reporting-on-space-consumed-by-each-backup-job-t27061.html. These are community and staff posts on older versions. They report that `GetAllStorages()` returns nothing on a per-machine parent, and that `GetAllChildrenStorages()` returns the children's storages. |
| D1 | VBR 13 User Guide, AHV "Configuring Backup Repositories": the plug-in always creates a separate backup chain for each VM, even on a SOBR without per-VM files. https://helpcenter.veeam.com/docs/vbr/userguide/ahv_configure_repository.html |
| D2 | VBR 13 User Guide, "Backup Chain" for Proxmox VE and HPE Morpheus VM Essentials: each backup chain holds one VM. https://helpcenter.veeam.com/docs/vbr/userguide/pve_backup.html and https://helpcenter.veeam.com/docs/vbr/userguide/hpe_backup.html |
| D3 | VBR 13 User Guide, Archive Tier, "Supported Types of Backup Files": lists backups created by Veeam Plug-In for Nutanix AHV. It does not list Proxmox or Morpheus. https://helpcenter.veeam.com/docs/vbr/userguide/archive_tier.html |
| D4 | VBR 13 PowerShell Reference. `Get-VBRRestorePoint`, `Get-VBRBackupFile` (returns `VBRBackupFile`: Path, ID, IsAvailable only; platform listed as VMware, Hyper-V) and `Get-VBRFilesInRestorePoint` (needs a `COib`). The reference has no cmdlet for AHV, Proxmox or Morpheus backups or restore points: a keyword search for "Proxmox" in the v13 PowerShell reference returns nothing. https://helpcenter.veeam.com/docs/vbr/powershell/get-vbrrestorepoint.html |
| V1 | vHC `Private/Get-VhciAllRestorePoints.ps1:48-66` @ 80b6272b. Reads one backup at a time; a backup that throws is skipped with a WARNING. No plug-in path. |
| V2 | vHC `Public/Get-VhcJob.Tests.ps1:2849-2850` @ 80b6272b. A test pins that the plug-in error is skipped, confirming that vHC has no workaround. |
| V3 | vHC `Public/Get-VhcJobDiscovery.ps1:102-131, 140-174` @ 80b6272b. On 12.3.x, `Get-VBRJob` and `Get-VBRPluginJob` returned no AHV jobs. On a 13.1 lab, `Get-VBRBackup` `TypeToString` told AHV, Proxmox and Morpheus backups apart, and `$backup.GetJob()` resolved 1 of 4 AHV backups; the other 3 threw "Unable to get job for backup". |
| V4 | vHC `Public/Get-VhcProtectedWorkloads.ps1:54-58` @ 80b6272b. `GetLastOibs($true)`, falling back to `GetLastOibs()`, on `CBackup` objects. vHC uses it for VMware and Hyper-V backups, not plug-in backups. |
| V5 | vHC `Public/Get-VhcJob.ps1:690-694` @ 80b6272b. Retention read from `$Job.BackupStorageOptions` (`RetentionType`, `RetainCycles`, `RetainDaysToKeep`, `RetainDays`). |
| V6 | vHC `Public/Get-VhciPlatformMap.ps1:43-56` @ 80b6272b, and commit d5466d25. `Get-VBRSession -Type PlatformBackupJob`, then `Get-VBRBackupSession -Id`, then `.Platform.ToHumanReadable()`. The commit says plug-in jobs have JobType `VmbApiPolicyTempJob`. |

## Candidates, Item by Item

Confidence: **High** = documented or lab-verified somewhere for this case. **Medium** = a Veeam staff answer, or verified in vHC's lab on a related path. **Low** = inferred from the SDK shape or from community posts on other backup types.

### 1. Restore-point rows (the goal)

| Candidate | Type / expected values | Source | Confidence |
|---|---|---|---|
| `$backup.GetAllChildBackupsIncludingThis()`, filtered on `IsChildBackup`, each child to `Get-VBRRestorePoint -Backup $child` | `CBackup[]`, expected one child per VM (D1, D2), then `COib[]` per child | F1, D1, D2 | Medium |
| `$backup.FindChildBackups()`, the same idea through another method | `CBackup[]` | inferred (method name only, not seen in a source) | Low |
| `Get-VBRRestorePoint -Id <guid>`, once a point Id is known from a child | `COib` | D4 | Low (it may hit the same check) |
| REST API `/api/v1/restorePoints` | Out of scope for this collector: it needs a separate login, and the Veeam PM in F1 said some REST coverage for AHV was dropped in v13 | F1 | n/a |

If children work, each child point should carry the same members as today's rows: `Id`, `ObjectId`, `BackupId` (the child's Id), `CreationTimeUtc`, `Type`, `GetStorage()`, `ApproxSize`, `ImmutableTillUtc`, `IsCorrupted`. This is inferred from the `COib` type and has to be probed. The collector already labels a point by its own `$rp.BackupId` / `$rp.GetBackup()`, and `Resolve-BackupContext` walks `GetParentOrThis()` to reach the parent's job name. So child points should land under the parent job without new matching logic.

**Open:** does `Get-VBRBackup` already return the plug-in children as separate entries? If it does, are their points already in today's CSV, or does the cmdlet throw on the child too? The probe below records both.

### 2. Size per backup

| Candidate | Type / expected values | Source | Confidence |
|---|---|---|---|
| `$backup.GetAllChildrenStorages()`, summing `Stats.BackupSize` / `Stats.DataSize` over distinct `Id` | `CStorage[]`, bytes | F2 | Low to Medium |
| `$backup.GetAllStorages()` on each child, or on the parent | `CStorage[]`; on a per-VM parent, expected empty (F2) | F2 | Low |
| `$child` points: `GetStorage().Stats.BackupSize`, de-duplicated on `StorageId` | bytes | existing collector logic plus item 1 | Medium if item 1 works |

`Stats.BackupSize` is the size of the file. Count each `StorageId` once, as the SDK notes say. Per-VM chains mean one VM per file anyway (D1, D2).

### 3. Workload count

| Candidate | Type / expected values | Source | Confidence |
|---|---|---|---|
| Count of children with `IsChildBackup` | int, expected = VMs in the job (D1, D2) | F1, D1, D2 | Medium |
| `$backup.GetLastOibs()` / `GetLastOibs($true)`, then distinct `ObjectId` and `Name` | `COib[]` | V4 (used on VMware and Hyper-V backups) | Low (may hit the same plug-in check) |
| Distinct `ObjectId` over the child points | int | item 1 | Medium if item 1 works |

### 4. Retention

| Candidate | Type / expected values | Source | Confidence |
|---|---|---|---|
| `$backup.GetJob()`, then `.BackupStorageOptions.RetentionType`, `.RetainCycles`, `.RetainDaysToKeep` | `CBackupJob`; enum, int, int | V3 (GetJob on AHV backups, 13.1 lab), V5 (properties, on job types in general) | Medium for GetJob, Low for the properties being populated on a plug-in job |
| `$job.Options` dumped whole, to find the GFS settings (weekly, monthly, yearly) | object | inferred; the docs say these jobs have GFS (VBR 13 User Guide, "Configuring GFS Policy Schedules" for Proxmox and Morpheus) | Low |
| Per point: `GetStorage().GfsPeriod` / `GfsDates`, already in the row | existing columns | existing collector | Medium if item 1 works |

`GetJob()` throws on an orphaned backup (V3). Treat that as "no job" rather than an error. The collector's `JobLinkState` already models it.

### 5. Repository

| Candidate | Type / expected values | Source | Confidence |
|---|---|---|---|
| `$backup.RepositoryId`, then the collector's `$repoById`, via `Resolve-BackupContext` | Guid | existing collector | High (CBackup is the same type) |
| `$child.RepositoryId` | Guid, expected to equal the parent's | inferred | Low |

### 6. Tier

| Candidate | Type / expected values | Source | Confidence |
|---|---|---|---|
| Storage flags `IsContentInternal` / `IsContentExternal` / `IsContentFrozen` on the storages from items 1 or 2 | bool | SDK notes (verified for other types) | Medium |
| `Get-VBRSOBRObjectStorageRestorePoint`: plug-in points may already appear in `ObjectStorageRestorePoints_*.csv` with a blank `MatchedRestorePointId` | `VBRSOBRObjectStorageRestorePoint` | inferred; D3 says AHV backups can go to the archive tier | Low |
| Archive tier at all | AHV yes (D3). Proxmox and Morpheus are not listed in D3 | D3 | High for the AHV doc statement |

### 7. Platform label (supporting)

| Candidate | Type / expected values | Source | Confidence |
|---|---|---|---|
| `$backup.TypeToString` | string. The vHC test fixtures use `Nutanix AHV Backup`, `Proxmox Backup` and `HPE Morpheus VME Backup` for job types; these values are synthetic and unverified | V3 | Medium |
| `$backup.JobType` / job `JobType` | expected `VmbApiPolicyTempJob` | V6 (commit message) | Medium |
| Session `Platform.ToHumanReadable()` | string | V6 | Medium |

## Probe Snippets

Pure ASCII, PS 5.1 compatible, Get-only. They use the collector's own helpers (`Get-Safe`, `Write-Log`, `$probe`, `$backups`). Their output goes to `Probe_*.txt` only, with no new CSV columns, until the lab run settles what exists.

### Hook A: remember the plug-in backups that throw

Add before the restore-point loop (next to `$contextByBackupId = @{}`):

```powershell
# Backups whose restore points the cmdlet refuses (plug-in or encrypted), for the probe.
$pluginBackups = [System.Collections.Generic.List[object]]::new()
```

In the existing `catch` after `Get-VBRRestorePoint -Backup $backup`, before `continue`:

```powershell
        if ([string]$_.Exception.Message -match 'enterprise application plug-in') { $pluginBackups.Add($backup) }
```

### Hook B: dump what a plug-in backup exposes

Add in the `#region Probe dump`, before `Set-Content`. It covers at most three plug-in backups, and at most two children of each, so the file stays small.

```powershell
# Plug-in backups (AHV, Proxmox, Morpheus): what can be read when Get-VBRRestorePoint
# refuses the backup. Research: docs/research/plugin-backups.md (ticket #10).
$listedBackupIds = @{}
foreach ($b in $backups) { $bid = Get-Safe { [string]$b.Id }; if ($bid) { $listedBackupIds[$bid] = $true } }
[void]$probe.AppendLine("==== Plug-in backups refused by Get-VBRRestorePoint: $($pluginBackups.Count)")
foreach ($pb in @($pluginBackups | Select-Object -First 3)) {
    [void]$probe.AppendLine("==== Plug-in backup [$(Get-Safe { [string]$pb.Id })]")
    [void]$probe.AppendLine(('TypeToString={0} | JobType={1} | IsChildBackup={2} | JobId={3} | RepositoryId={4}' -f `
        (Get-Safe { [string]$pb.TypeToString }), (Get-Safe { [string]$pb.JobType }), (Get-Safe { [string]$pb.IsChildBackup }),
        (Get-Safe { [string]$pb.JobId }), (Get-Safe { [string]$pb.RepositoryId })))
    [void]$probe.AppendLine(($pb | Format-List * | Out-String -Width 250))

    # 1. Child backups (forum workaround, F1), and whether Get-VBRBackup already lists them.
    $all = @()
    try { $all = @($pb.GetAllChildBackupsIncludingThis() | Where-Object { $null -ne $_ }) }
    catch { [void]$probe.AppendLine("GetAllChildBackupsIncludingThis threw: $($_.Exception.Message)") }
    $children = @($all | Where-Object { Get-Safe { [bool]$_.IsChildBackup } })
    $found = @(Get-Safe { $pb.FindChildBackups() } | Where-Object { $null -ne $_ })
    [void]$probe.AppendLine(('-- GetAllChildBackupsIncludingThis={0} IsChildBackup={1} FindChildBackups={2}' -f $all.Count, $children.Count, $found.Count))
    foreach ($c in @($children | Select-Object -First 2)) {
        $cid = Get-Safe { [string]$c.Id }
        [void]$probe.AppendLine(('-- Child [{0}] listed by Get-VBRBackup={1} RepositoryId={2}' -f $cid, $listedBackupIds.ContainsKey([string]$cid), (Get-Safe { [string]$c.RepositoryId })))
        try {
            $cp = @(Get-VBRRestorePoint -Backup $c -WarningAction SilentlyContinue | Where-Object { $null -ne $_ })
            [void]$probe.AppendLine("   Get-VBRRestorePoint -Backup <child>: $($cp.Count) points")
            if ($cp.Count -gt 0) {
                [void]$probe.AppendLine(($cp[0] | Format-List * | Out-String -Width 250))
                $cs = Get-Safe { $cp[0].GetStorage() }
                [void]$probe.AppendLine('   -- Storage of first child point')
                [void]$probe.AppendLine(($cs | Format-List * | Out-String -Width 250))
                [void]$probe.AppendLine(('   Stats: BackupSize={0} DataSize={1}' -f (Get-Safe { [string]$cs.Stats.BackupSize }), (Get-Safe { [string]$cs.Stats.DataSize })))
            }
        } catch {
            [void]$probe.AppendLine("   Get-VBRRestorePoint -Backup <child> threw: $($_.Exception.Message)")
        }
    }

    # 2. Storages without restore points (F2): counts, size and tier flags.
    $storageSets = [ordered]@{
        'GetAllChildrenStorages' = @(Get-Safe { $pb.GetAllChildrenStorages() } | Where-Object { $null -ne $_ })
        'GetAllStorages'         = @(Get-Safe { $pb.GetAllStorages() } | Where-Object { $null -ne $_ })
    }
    foreach ($name in $storageSets.Keys) {
        $set = $storageSets[$name]
        $ids = @($set | ForEach-Object { Get-Safe { [string]$_.Id } } | Where-Object { $_ } | Select-Object -Unique)
        $sum = ($set | ForEach-Object { Get-Safe { [int64]$_.Stats.BackupSize } } | Measure-Object -Sum).Sum
        [void]$probe.AppendLine(('-- {0}: {1} storages, {2} distinct Id, BackupSize sum={3}, Internal={4} External={5} Frozen={6}' -f $name, $set.Count, $ids.Count, $sum,
            @($set | Where-Object { Get-Safe { $_.IsContentInternal } }).Count,
            @($set | Where-Object { Get-Safe { $_.IsContentExternal } }).Count,
            @($set | Where-Object { Get-Safe { $_.IsContentFrozen } }).Count))
        if ($set.Count -gt 0) { [void]$probe.AppendLine(($set[0] | Format-List * | Out-String -Width 250)) }
    }

    # 3. Latest point per workload (V4), if the plug-in check doesn't apply here.
    $oibs = $null
    try { $oibs = @($pb.GetLastOibs($true)) } catch {
        try { $oibs = @($pb.GetLastOibs()) } catch { [void]$probe.AppendLine("GetLastOibs threw: $($_.Exception.Message)") }
    }
    $oibs = @($oibs | Where-Object { $null -ne $_ })
    [void]$probe.AppendLine(('-- GetLastOibs: {0} points, {1} distinct ObjectId' -f $oibs.Count, @($oibs | ForEach-Object { Get-Safe { [string]$_.ObjectId } } | Select-Object -Unique).Count))
    if ($oibs.Count -gt 0) { [void]$probe.AppendLine(($oibs[0] | Format-List * | Out-String -Width 250)) }

    # 4. Job and retention (V3, V5). GetJob throws on an orphaned backup.
    try {
        $pj = $pb.GetJob()
        [void]$probe.AppendLine(('-- GetJob: Id={0} JobType={1} TypeToString={2}' -f (Get-Safe { [string]$pj.Id }), (Get-Safe { [string]$pj.JobType }), (Get-Safe { [string]$pj.TypeToString })))
        [void]$probe.AppendLine('   -- BackupStorageOptions')
        [void]$probe.AppendLine((Get-Safe { $pj.BackupStorageOptions | Format-List * | Out-String -Width 250 }))
        [void]$probe.AppendLine('   -- Options')
        [void]$probe.AppendLine((Get-Safe { $pj.Options | Format-List * | Out-String -Width 250 }))
    } catch {
        [void]$probe.AppendLine("-- GetJob threw: $($_.Exception.Message)")
    }
}
# Capacity/archive points that matched no main-CSV row: plug-in points may show up here.
[void]$probe.AppendLine(('==== ObjectStorageRestorePoints with no matched row: {0} of {1}' -f @($osRows | Where-Object { -not $_.MatchedRestorePointId }).Count, $osRows.Count))
```

Every call above is a getter or a `Get-*` cmdlet. Nothing changes VBR state. `GetAllChildBackupsIncludingThis`, `FindChildBackups`, `GetAllChildrenStorages`, `GetAllStorages` and `GetLastOibs` are undocumented `CBackup` methods. A missing method makes `Get-Safe` or the `try` return nothing, and the probe line shows a count of 0 or the exception text.

### Collector change, once the lab confirms item 1 (sketch, not for the probe run)

If the children return points, replace the skip in the `catch` with a read of the children. The rest of the loop is unchanged.

```powershell
    $points = $null
    try {
        $points = @(Get-VBRRestorePoint -Backup $backup -WarningAction SilentlyContinue)
    } catch {
        $refusal = [string]$_.Exception.Message
        if ($refusal -match 'enterprise application plug-in') {
            $kids = @(Get-Safe { $backup.GetAllChildBackupsIncludingThis() } | Where-Object { $_ -and (Get-Safe { [bool]$_.IsChildBackup }) })
            $points = @(foreach ($kid in $kids) {
                try { Get-VBRRestorePoint -Backup $kid -WarningAction SilentlyContinue }
                catch { Write-Log "Backup '$($backup.Name)' child [$($kid.Id)]: restore points could not be read: $($_.Exception.Message)" 'WARNING' }
            })
        }
        if (-not $points -or $points.Count -eq 0) {
            Write-Log "Backup '$($backup.Name)' [$($backup.Id)] skipped, restore points could not be read: $refusal" 'WARNING'
            continue
        }
        Write-Log "Backup '$($backup.Name)' [$($backup.Id)]: read $($points.Count) points from $($kids.Count) child backups (plug-in backup)."
    }
```

The message also covers encrypted backups. Their children may throw too, and the per-child `catch` logs that. A follow-up could add a `PointSource` column (`Backup` / `ChildBackup`). That would be a new column, which the CSV contract allows.

## v12 Notes

- On VBR 12.3.x, vHC found that `Get-VBRJob` and `Get-VBRPluginJob` returned no AHV jobs (V3). The collector's `CBackupJob::GetAll()` source may still list them; vHC runs that path only below v13. Job link state for plug-in backups on v12 is unverified.
- F1 is a v13 thread. Whether `GetAllChildBackupsIncludingThis()` exists and behaves the same on 12.x is unknown. The probe reports a throw or a count of 0 if it doesn't.
- The Proxmox and Morpheus plug-ins are newer than AHV (the Proxmox plug-in arrived in 12.2). Nothing found says their v12 SDK objects differ. Best effort only.

## Open Questions for the Lab Run

1. Does `Get-VBRRestorePoint -Backup <child>` return points for AHV, Proxmox and Morpheus children, or does it throw the same error?
2. Does `Get-VBRBackup` already list plug-in child backups? If it does, are their points already in `RestorePoints_*.csv`? (Check with `Listed by Get-VBRBackup=` in the probe.)
3. Do child points carry `ObjectId`, `CreationTimeUtc`, `GetStorage().Stats`, `GfsPeriod` and `ImmutableTillUtc` like VMware points? Is `Stats.DedupRatio` / `CompressRatio` populated?
4. Do `GetAllChildrenStorages()` sums match the child-point sums de-duplicated on `StorageId`? Does `GetAllStorages()` on the parent return nothing, as F2 suggests?
5. Is `BackupStorageOptions.RetainCycles` meaningful on a plug-in job (`VmbApiPolicyTempJob`)? Where does its GFS policy live?
6. Do plug-in points on a capacity or archive tier appear in `Get-VBRSOBRObjectStorageRestorePoint`, and do they match child points on `ObjectId` + `CreationTimeUtc`?
7. What do `TypeToString` and `JobType` read on each plug-in's backup in the lab, so the collector can tell them apart without parsing the error text?
8. Are plug-in backup copies (as distinct from the primary backups) already readable today? F1's poster saw copy-job points returned while the primary AHV backup threw.

# Research: Where VBR Exposes Job Retention, Including an Orphaned Backup's Last Known Retention

Ticket: #5. Status: **candidates only**. Nothing here is confirmed until a lab probe run. Each candidate names its source and a confidence level:

- **documented**: a Veeam Help Center page states it.
- **vHC**: VeeamHub veeam-healthcheck (MIT) reads it in production code. That makes the path likely, but its values have not been checked here.
- **inferred**: reasoned from a cmdlet parameter name or from neighbouring behaviour. Treat it as a guess to probe.

Target: VBR 13.x (labs 13.1.0.411 and 13.1.2.57). VBR 12 is best effort.

## Short Answer

- **The likeliest single path for every job type** is the `CBackupJob` option tree, from `[Veeam.Backup.Core.CBackupJob]::GetAll()`, which the collector already calls:
  - Short-term retention: `Options.BackupStorageOptions.RetentionType`, `.RetainCycles` and `.RetainDaysToKeep`.
  - Deleted items: `.EnableDeletedVmDataRetention` and `.RetainDays`.
  - GFS: `Options.GfsPolicy.Weekly|Monthly|Yearly`, each with `.IsEnabled` and `.KeepBackupsForNumberOf*`.

  Source: vHC. How those properties map to agent, copy and plug-in jobs is unverified.
- **Typed cmdlets as a fallback:**
  - `Get-VBRComputerBackupJob`: `RetentionType`, `RetentionPolicy`, `GFSOptions`, deleted-computer retention.
  - `Get-VBRBackupCopyJob`: `RetentionType`, `RetentionNumber`, `GFSOptions`.
  - `Get-VBRApplicationBackupJob`: `RetentionPolicy`, `GFSOptions`.

  These names come from the `Add-*` parameter tables. The getter objects have no type page, so the property names are inferred.
- **Orphaned backups: no candidate is known yet.** The deleted job is probably unreachable, because vHC wraps `CBackup.GetJob()` in try/catch for orphaned backups. The docs say only that background retention uses "the last known retention settings" for orphaned backups. They don't say where those settings are stored. The probe below searches the `CBackup` object and one GFS-flagged storage for any retention-shaped member. It does not guess a name.
- **What decides expiry** (documented, v13): for an orphaned backup, background retention can remove every outdated file if retention is set in **days**. If it is set in **restore points**, it removes nothing, because no new points arrive. Background retention **skips** plug-in backups, imported backups and capacity-tier and archive-tier copies. So `RetentionType` is the field that matters most, and an orphaned plug-in set never expires through background retention.

## Documented Behaviour That Frames the Question

Source: [Background Retention, VBR 13 User Guide](https://helpcenter.veeam.com/docs/vbr/userguide/background_retention_job.html).

- Background retention "mostly targets" orphaned backups and "uses the last known retention settings", and it can delete the entire backup.
- It runs every 24 hours at 00:30 and can be started manually with Apply retention.
- **It does not apply to:**
  - rotated-drive repositories
  - the archive tier
  - the capacity tier, directly (local deletions are cleaned from it at the next offload)
  - imported, exported, copied and VeeamZIP backups
  - replicas
  - Kasten exports
  - **backups from Veeam Plug-Ins for Enterprise Applications and the cloud plug-ins**
- **Orphaned backup, retention in days:** VBR "can remove all outdated backup files". **Retention in restore points:** VBR keeps at least as many files as the retention count. [KB4890](https://www.veeam.com/kb4890) says it more bluntly: with restore-point retention on an unmanaged chain, "nothing is deleted from the old chain".
- **Background GFS retention** removes a GFS flag once its period has expired. It then deletes the file under short-term retention if no other flag or dependent file remains.
- **Deleted Agent retention** is a separate background activity. It applies the agent job's retention for outdated backups.
- **Immutable files** wait until both the immutability period and the retention period have ended.

The collector already writes `GfsPeriod` and `GfsDates` per point. Whether a GFS point carries its own expiry, independent of the deleted job's counts, is open question 3.

## 1. Short-Term Retention (Restore Points or Days)

| Job type | Candidate path | Type / expected values | Source | Confidence |
|---|---|---|---|---|
| VM backup (`CBackupJob`, `Get-VBRJob`) | `$job.Options.BackupStorageOptions.RetainCycles` | Int32, restore-point count | vHC `Public/Get-VhcJob.ps1:680`; [New-VBRJobOptions example](https://helpcenter.veeam.com/docs/vbr/powershell/new-vbrjoboptions.html) sets `.BackupStorageOptions.RetainCycles` | documented + vHC |
| VM backup | `$job.BackupStorageOptions.RetentionType` | enum, probably `Cycles` or `Days` | vHC `Get-VhcJob.ps1:690` | vHC (enum values inferred) |
| VM backup | `$job.BackupStorageOptions.RetainDaysToKeep` | Int32, days when RetentionType is days | vHC `Get-VhcJob.ps1:692` | vHC |
| VM backup | same, via `$job.GetOptions().BackupStorageOptions` | as above | `GetOptions()` used in vHC `Check-CorruptionGuard-PS.ps1:25` | inferred |
| Agent job/policy (`Get-VBRComputerBackupJob`) | `RetentionType`, `RetentionPolicy` | `VBRRetentionType` (`RestorePoints` / `RestoreDays`?), Int32 | [Add-VBRComputerBackupJob](https://helpcenter.veeam.com/docs/vbr/powershell/add-vbrcomputerbackupjob.html) parameters | inferred (getter names) |
| Agent job (`CBackupJob` of agent type) | `Options.BackupStorageOptions.*` as for VM | as above | SDK notes: `CBackupJob.GetAll()` returns agent jobs | inferred |
| Backup copy (`Get-VBRBackupCopyJob`) | `RetentionType`, `RetentionNumber` | `VBRRetentionType` `RestorePoints` / `RestoreDays`, Int32 | [Add-VBRBackupCopyJob](https://helpcenter.veeam.com/docs/vbr/powershell/add-vbrbackupcopyjob.html) parameters | inferred (getter names) |
| Backup copy (`CBackupJob`, JobType `SimpleBackupCopyPolicy` / `BackupSync`) | `Options.BackupStorageOptions.*`; possibly `GetOptions().GenerationPolicy` (legacy copy retention) | as above | job types from vHC `Get-VhcJob.ps1:117`; GenerationPolicy from `Check-CorruptionGuard-PS.ps1:25` | inferred |
| Managed plug-in policy (`Get-VBRApplicationBackupJob`) | `RetentionPolicy` | Int32, "restore points or days" | [Add-VBRApplicationBackupJob](https://helpcenter.veeam.com/docs/vbr/powershell/add-vbrapplicationbackupjob.html) | inferred (getter name; days or points unit unclear) |
| Standalone plug-in job (`Get-VBRPluginJob`) | none expected; retention is set in the application (RMAN, SAP HANA housekeeping) | n/a | [SAP HANA retention](https://helpcenter.veeam.com/docs/vbr/userguide/saphana_retention.html) | documented for HANA, inferred for others |
| File / object storage (`Get-VBRUnstructuredBackupJob`) | `ShortTermRetentionType`, `ShortTermRetentionPeriod`; long-term `LongTermRetentionPeriod`; `VersionRetentionOptions` | enum Daily/Monthly?, Int32 | [Set-VBRNASBackupJob](https://helpcenter.veeam.com/docs/vbr/powershell/set-vbrnasbackupjob.html) syntax | inferred |

v12: the Add/Set cmdlets above exist in the v12 reference with the same parameters. `Get-VBRApplicationBackupJob` exists in v12 too, with `-Type OracleRMAN | SAPHANA | SAPOnOracle`. MSSQL managed policies are not listed in its v12 syntax.

**Gap in the collector:** it never calls `Get-VBRApplicationBackupJob`. Managed plug-in policies may surface only through that cmdlet, or through `CBackupJob.GetAll()`. The lab run should check which.

## 2. GFS Weekly, Monthly and Yearly Counts

| Job type | Candidate path | Type / expected values | Source | Confidence |
|---|---|---|---|---|
| VM backup (`CBackupJob`) | `$job.Options.GfsPolicy.Weekly.IsEnabled` / `.KeepBackupsForNumberOfWeeks` | Bool / Int32 | vHC `Get-VhcJob.ps1:704-705` | vHC |
| VM backup | `$job.Options.GfsPolicy.Monthly.IsEnabled` / `.KeepBackupsForNumberOfMonths` | Bool / Int32 | vHC `Get-VhcJob.ps1:706-707` | vHC |
| VM backup | `$job.Options.GfsPolicy.Yearly.IsEnabled` / `.KeepBackupsForNumberOfYears` | Bool / Int32 | vHC `Get-VhcJob.ps1:708-709` | vHC |
| Agent, backup copy, managed plug-in | `GFSOptions` (`VBRComputerGFSOptions`) with `GFSWeeklyOptions`, `GFSMonthlyOptions` and `GFSYearlyOptions`, each with `RetentionPeriod`, plus an enabled flag per period | Int32 counts; flag name unknown (the Set cmdlet uses `-EnableGFSWeeklyBackup` etc.) | [New-VBRComputerGFSOptions](https://helpcenter.veeam.com/docs/vbr/powershell/new-vbrcomputergfsoptions.html), [New-VBRComputerGFSWeeklyOptions](https://helpcenter.veeam.com/docs/vbr/powershell/new-vbrcomputergfsweeklyoptions.html), [Set-VBRComputerGFSOptions](https://helpcenter.veeam.com/docs/vbr/powershell/set-vbrcomputergfsoptions.html) | inferred (getter names) |
| Agent and copy jobs via `CBackupJob` | `Options.GfsPolicy.*` as for VM | as above | inferred from shared `CBackupJob` class | inferred |
| Managed plug-ins | GFS exists for Oracle RMAN, SAP HANA and MSSQL only; not SAP on Oracle | | [Plug-in GFS](https://helpcenter.veeam.com/docs/vbr/userguide/plugins_managed_retention_gfs.html) | documented |

Per point, the collector already writes `GfsPeriod` from `CStorage`, which shows which flags a point carries. Cloud-plug-in copy jobs (`New-VBRGFSRetentionPolicy` for EC2 and Azure) also have quarterly counts. They are out of scope here.

## 3. Deleted-Items Retention (On/Off and Days)

| Job type | Candidate path | Type / expected values | Source | Confidence |
|---|---|---|---|---|
| VM backup | `$job.BackupStorageOptions.EnableDeletedVmDataRetention` | Bool | vHC `Get-VhcJob.ps1:694` | vHC |
| VM backup | `$job.BackupStorageOptions.RetainDays` | Int32, default 14 | vHC `Get-VhcJob.ps1:693`; [Set-VBRJobAdvancedOptions](https://helpcenter.veeam.com/docs/vbr/powershell/set-vbrjobadvancedoptions.html) `-RetainDays` "number of days to keep backup data for the deleted VMs. Default: 14" | documented + vHC |
| Agent job/policy | `EnableDeletedComputerRetention` / `DeletedComputerRetentionPolicy` (or similar) on `VBRComputerBackupJob` | Bool / Int32, default 30 | [Add-VBRComputerBackupJob](https://helpcenter.veeam.com/docs/vbr/powershell/add-vbrcomputerbackupjob.html) parameters | inferred (getter names) |
| Backup copy | `Options.BackupStorageOptions.EnableDeletedVmDataRetention` / `RetainDays` on the `CBackupJob` | as for VM | `New-VBRBackupCopyJobStorageOptions` has no such parameter, so the SDK object is the only candidate | inferred |
| File / object storage | `VersionRetentionOptions` (`EnableDeletedFileVersionRetention`, `DeletedFileVersionRetention`) | Bool / Int32 | [Set-VBRUnstructuredBackupVersionRetentionOptions](https://helpcenter.veeam.com/docs/vbr/powershell/set-vbrunstructuredbackupversionretentionoptions.html) | inferred |

The `Set-VBRJobAdvancedOptions` page notes that deleted-VM retention can't be *enabled* from PowerShell. So the on/off flag may be readable but not settable. Reading it is all the collector needs.

## 4. Orphaned Backup: Where Is the Deleted Job's Last Known Retention?

What we already know (from [docs/vbr-sdk-notes.md](../vbr-sdk-notes.md) and vHC):

- An orphaned backup has an all-zero `JobId` and `IsImported = False`.
- `CBackup.BackupPolicyTag` holds the Id of the job the backup was created under. This is verified for imported backups. **Is it also set on orphaned ones?** (open question 1)
- vHC treats `CBackup.GetJob()` as throwing on orphaned backups: `Public/Get-VhcJobDiscovery.ps1:64-70` and `:147-152` log "Orphaned ... skipped". So the deleted job object is probably not reachable that way.

Candidates, in the order to try them:

| # | Candidate | Source | Confidence |
|---|---|---|---|
| A | A member on the orphaned `CBackup` (parent) holding a retention snapshot. Name unknown; search members matching `Retain|Retention|Gfs|Option|Policy|Expir|Keep|Deleted` | docs say the settings are "last known", so they're stored somewhere | inferred |
| B | A per-storage expiry on GFS points (`CStorage` member matching the same pattern) | background GFS retention works on "GFS flags" per file | inferred |
| C | `[Veeam.Backup.Core.CBackupJob]::Get([guid]BackupPolicyTag)`: a job row kept after deletion | assumes a soft-deleted job row exists | inferred (low) |
| D | `CBackup.GetJob()` | vHC treats it as failing for orphans | inferred (low) |
| E | The backup's `.vbm` metadata file on the repository | the collector can't read repository files (read-only, possibly remote) | out of scope |

If none of A to D turns up a value, the collector can still report the *current* settings of the job named by `BackupPolicyTag` for a **detached** backup, because its job still exists. It should label that "current job settings", not "last known". For a backup whose job was deleted, the column stays blank.

**Detached vs deleted:** "Detach from job" ([KB1885](https://www.veeam.com/kb1885)) orphans a backup while its job lives on. Whether background retention then uses the job's *current* settings or a snapshot taken at detach time is open question 2.

## Probe Snippets

Paste these into `scripts/Get-VBRBackupInventory.ps1` inside `#region Probe dump`, just before `Set-Content -Path $probeTxt ...`. They:

- use the existing `Get-Safe`, `$probe`, `$backupSamples` and `$jobQueries` conventions
- are pure ASCII and PowerShell 5.1-compatible
- call only `Get-*` cmdlets and getter-style SDK reads (`GetAll`, `GetOptions`, `GetJob`, `GetStorage`, static `Get`)

`Format-List *` does not expand nested objects, so each option object is dumped on its own.

### P1. Job Option Trees, One Job per JobType

```powershell
# Retention research (#5): expand the option objects that hold retention, one job per JobType.
# Both $job.Options.BackupStorageOptions and $job.BackupStorageOptions are dumped because
# vHC reads both paths; the lab run shows which one is populated.
$retJobSeen = @{}
foreach ($rj in @(Get-Safe { [Veeam.Backup.Core.CBackupJob]::GetAll() })) {
    if ($null -eq $rj) { continue }
    $rjType = Get-Safe { [string]$rj.JobType }
    if ($retJobSeen.ContainsKey($rjType) -or $retJobSeen.Count -ge 25) { continue }
    $retJobSeen[$rjType] = $true
    [void]$probe.AppendLine("==== Retention: CBackupJob [JobType] = $rjType  (job '$($rj.Name)', Id $($rj.Id))")
    $rjOpts = Get-Safe { $rj.GetOptions() }
    $rjParts = [ordered]@{
        'Options.BackupStorageOptions'      = Get-Safe { $rj.Options.BackupStorageOptions }
        'BackupStorageOptions'              = Get-Safe { $rj.BackupStorageOptions }
        'GetOptions().BackupStorageOptions' = Get-Safe { $rjOpts.BackupStorageOptions }
        'Options.GfsPolicy'                 = Get-Safe { $rj.Options.GfsPolicy }
        'Options.GfsPolicy.Weekly'          = Get-Safe { $rj.Options.GfsPolicy.Weekly }
        'Options.GfsPolicy.Monthly'         = Get-Safe { $rj.Options.GfsPolicy.Monthly }
        'Options.GfsPolicy.Yearly'          = Get-Safe { $rj.Options.GfsPolicy.Yearly }
        'GetOptions().GenerationPolicy'     = Get-Safe { $rjOpts.GenerationPolicy }
    }
    foreach ($rk in $rjParts.Keys) {
        [void]$probe.AppendLine("-- $rk")
        if ($null -eq $rjParts[$rk]) { [void]$probe.AppendLine('(null)'); continue }
        [void]$probe.AppendLine(($rjParts[$rk] | Format-List * | Out-String -Width 250))
    }
}
```

### P2. Typed Job Objects (Agent, Copy, Plug-In, Unstructured)

```powershell
# Retention research (#5): retention-shaped properties on the typed job objects, with
# nested option objects (GFSOptions and its weekly/monthly/yearly parts) expanded one level.
$retPattern = 'Retain|Retention|GFS|Gfs|Deleted|Keep|ShortTerm|LongTerm|Version'
$retTyped = [ordered]@{
    'Get-VBRComputerBackupJob'    = { Get-VBRComputerBackupJob -WarningAction SilentlyContinue }
    'Get-VBRBackupCopyJob'        = { Get-VBRBackupCopyJob -WarningAction SilentlyContinue }
    'Get-VBRApplicationBackupJob' = { Get-VBRApplicationBackupJob -WarningAction SilentlyContinue }
    'Get-VBRPluginJob'            = { Get-VBRPluginJob -WarningAction SilentlyContinue }
    'Get-VBRUnstructuredBackupJob' = { Get-VBRUnstructuredBackupJob -WarningAction SilentlyContinue }
}
foreach ($rsrc in $retTyped.Keys) {
    $rjobs = @(Get-Safe { & $retTyped[$rsrc] } | Where-Object { $null -ne $_ })
    [void]$probe.AppendLine("==== Retention: $rsrc : $($rjobs.Count) jobs")
    foreach ($tj in @($rjobs | Select-Object -First 2)) {
        [void]$probe.AppendLine("-- job '$($tj.Name)' type $($tj.GetType().FullName)")
        foreach ($p in @($tj.PSObject.Properties | Where-Object { $_.Name -match $retPattern })) {
            $v = Get-Safe { $p.Value }
            [void]$probe.AppendLine(('{0} = {1}' -f $p.Name, $v))
            if ($null -ne $v -and -not ($v -is [string]) -and -not $v.GetType().IsPrimitive -and -not ($v -is [enum])) {
                [void]$probe.AppendLine(($v | Format-List * | Out-String -Width 250))
                foreach ($sub in @($v.PSObject.Properties | Where-Object { $_.Name -match 'Weekly|Monthly|Yearly|Quarterly' })) {
                    [void]$probe.AppendLine("   .$($sub.Name)")
                    [void]$probe.AppendLine((Get-Safe { $sub.Value } | Format-List * | Out-String -Width 250))
                }
            }
        }
    }
}
```

### P3. Orphaned Backups: Search for the Last Known Retention

```powershell
# Retention research (#5): for each orphaned/imported backup sample (JobLinkState NoJob or
# JobNotFound), list every member whose name looks retention-related (methods listed, not
# called), try the job named by BackupPolicyTag, and do the same search on one GFS storage.
$retMemberPattern = 'Retain|Retention|Gfs|GFS|Option|Policy|Expir|Keep|Deleted|Job'
foreach ($bkey in @($backupSamples.Keys | Where-Object { $_ -match '\|(NoJob|JobNotFound)$' })) {
    $ob = $backupSamples[$bkey]
    [void]$probe.AppendLine("==== Retention: orphan/imported backup [$bkey] '$($ob.Name)' IsImported=$(Get-Safe { $ob.IsImported })")
    [void]$probe.AppendLine('-- CBackup members matching pattern')
    [void]$probe.AppendLine((Get-Safe { $ob | Get-Member -Force | Where-Object { $_.Name -match $retMemberPattern } | Format-Table Name, MemberType, Definition -AutoSize -Wrap | Out-String -Width 250 }))
    $otag = Get-Safe { [string]$ob.BackupPolicyTag }
    [void]$probe.AppendLine("-- BackupPolicyTag = $otag")
    if ($otag -and $otag -ne [string][guid]::Empty) {
        $ojob = Get-Safe { [Veeam.Backup.Core.CBackupJob]::Get([guid]$otag) }
        [void]$probe.AppendLine("-- CBackupJob::Get(BackupPolicyTag) returned: $(if ($ojob) { $ojob.Name } else { '(null or threw)' })")
        if ($ojob) { [void]$probe.AppendLine((Get-Safe { $ojob.Options.BackupStorageOptions } | Format-List * | Out-String -Width 250)) }
    }
    $ogj = Get-Safe { $ob.GetJob() }
    [void]$probe.AppendLine("-- CBackup.GetJob() returned: $(if ($ogj) { $ogj.Name } else { '(null or threw)' })")
    # One GFS-flagged storage, if any: does a GFS point carry its own expiry? (Get-VBRRestorePoint
    # -Backup can return other backups' points; the dump shows the storage's own BackupId.)
    $opts2 = @(Get-Safe { Get-VBRRestorePoint -Backup $ob -WarningAction SilentlyContinue } | Select-Object -First 300)
    $ogfs = $null
    foreach ($orp in $opts2) {
        $ost = Get-Safe { $orp.GetStorage() }
        if ($ost -and (Get-Safe { [string]$ost.GfsPeriod }) -and [string]$ost.GfsPeriod -ne 'None') { $ogfs = $ost; break }
    }
    if ($ogfs) {
        [void]$probe.AppendLine("-- GFS storage members matching pattern (GfsPeriod = $($ogfs.GfsPeriod))")
        [void]$probe.AppendLine((Get-Safe { $ogfs | Get-Member -Force | Where-Object { $_.Name -match $retMemberPattern } | Format-Table Name, MemberType, Definition -AutoSize -Wrap | Out-String -Width 250 }))
        [void]$probe.AppendLine(($ogfs | Format-List * | Out-String -Width 250))
    } else {
        [void]$probe.AppendLine('-- no GFS-flagged storage found in the first 300 points')
    }
}
```

### Lab Setup

The probe can only find what the lab contains. Before the run, set up:

- A VM backup job with retention in **days**, GFS W/M/Y on and deleted-VM retention on (for example 7 days, 2/3/1, 10 days). Run it, then **delete the job** and keep the backups.
- A second VM job with retention in **restore points**. Run it, then **detach** its backup and keep the job.
- An agent job/policy with GFS, and a backup copy job with GFS.
- A managed plug-in policy (application backup policy), if the lab has a database.

Use distinct values for each setting so each value can be told apart in the dump.

## Open Questions for the Lab Run

1. Is `BackupPolicyTag` set on an **orphaned** backup whose job was deleted, as it is on imported backups? And does `CBackupJob::Get(tag)` return anything for a deleted job?
2. On a **detached** backup, does background retention use the live job's current settings or a snapshot? If you change the job's retention after detaching, does the detached set follow?
3. Does a GFS-flagged `CStorage` expose its own expiry or keep-until date? If it does, GFS expiry for orphaned sets can come from the point rather than the deleted job.
4. Which of `$job.Options.BackupStorageOptions`, `$job.BackupStorageOptions` and `$job.GetOptions().BackupStorageOptions` is populated? Is that true for every JobType, including agent (`EpAgentBackup`-style), copy (`SimpleBackupCopyPolicy`, `BackupSync`) and plug-in types?
5. What are the actual `RetentionType` enum values on `CBackupJob` (`Cycles` / `Days`?) and on the typed objects (`RestorePoints` / `RestoreDays`)?
6. What are the getter property names for agent deleted-computer retention and for the GFS period enable flags on `VBRComputerGFSOptions`?
7. Is `RetentionPolicy` on a managed plug-in policy a count of points or days, and where is the unit?
8. Does `CBackupJob.GetAll()` return managed plug-in policies, or are they visible only through `Get-VBRApplicationBackupJob`? The collector doesn't call that cmdlet today.
9. VBR 12: does `Options.GfsPolicy` exist on copy jobs there? Does `Get-VBRApplicationBackupJob` return MSSQL policies? Its v12 syntax lists only OracleRMAN, SAPHANA and SAPOnOracle.

# Research: Where VBR Exposes Backup Copy Job Settings

Ticket: #9. Status: **candidates only**. Nothing here is confirmed on a server yet. A lab probe run (VBR 13.1.0.411 / 13.1.2.57) settles each item, after which confirmed facts move to [docs/vbr-sdk-notes.md](../vbr-sdk-notes.md) with their build.

Question: for a backup copy job, where does VBR expose

1. its sources (jobs, repositories, backups or workloads),
2. its copy mode (immediate or periodic), and how to tell a legacy periodic job,
3. its target repository?

## Sources Used

| Tag | Source |
|---|---|
| D-GET | VBR 13 PowerShell reference, [Get-VBRBackupCopyJob](https://helpcenter.veeam.com/docs/vbr/powershell/get-vbrbackupcopyjob.html). Returns `VBRBackupCopyJob`. There is no reference page for the `VBRBackupCopyJob` object itself (checked v13). |
| D-ADD | VBR 13 PowerShell reference, [Add-VBRBackupCopyJob](https://helpcenter.veeam.com/docs/vbr/powershell/add-vbrbackupcopyjob.html) and [Set-VBRBackupCopyJob](https://helpcenter.veeam.com/docs/vbr/powershell/set-vbrbackupcopyjob.html). Parameters `-Mode <VBRBackupCopyJobMode>` (Periodic or Immediate), `-BackupJob <CBackupJob[]>`, `-SourceRepository <CBackupRepository[]>`, `-Backup <VBRBackup[]>`, `-TargetRepository <CBackupRepository>`, `-EnablePeriodicModeSchedule`, `-ScheduleOptions`. |
| D-LEG | VBR 13 PowerShell reference, [Get-VBRLegacyBackupCopySourceJob](https://helpcenter.veeam.com/docs/vbr/powershell/get-vbrlegacybackupcopysourcejob.html): "Returns legacy periodic backup copy job source objects". Takes a `CBackupJob` from `Get-VBRJob`, returns `CBackupJob`. Also documented for v12. |
| D-CONV | VBR 13 PowerShell reference, [Convert-VBRLegacyCopyBackup](https://helpcenter.veeam.com/docs/vbr/powershell/convert-vbrlegacycopybackup.html). Its example gets the legacy job with `Get-VBRJob`, not `Get-VBRBackupCopyJob`, and checks `CBackup.IsTruePerVmContainer` on source backups. |
| D-MODES | VBR 13 User Guide, [Backup Copy Modes](https://helpcenter.veeam.com/docs/vbr/userguide/backup_copy_modes.html), and the v12 version of the same page. |
| D-EM | Enterprise Manager REST reference (v13), [Job Info](https://helpcenter.veeam.com/docs/vbr/em_rest/jobinfo.html) and [GET /jobs/{ID}](https://helpcenter.veeam.com/docs/vbr/em_rest/get_jobs_id.html) examples 2 and 3. |
| vHC | VeeamHub veeam-healthcheck (MIT), local clone at commit 80b6272b. Paths below are relative to `vHC/`. |

## 1. Sources

| Candidate | Type / expected values | Source | Confidence |
|---|---|---|---|
| `VBRBackupCopyJob.BackupJob` | `CBackupJob[]` (or agent job objects): the source jobs picked "From jobs" | Inferred from the D-ADD parameter name | Medium |
| `VBRBackupCopyJob.SourceRepository` | `CBackupRepository[]`: the source repositories picked "From repositories" | Inferred from D-ADD | Medium |
| `VBRBackupCopyJob.Backup` | `VBRBackup[]`: cloud-plugin backups (EC2, Azure, Google) added as sources | Inferred from D-ADD | Low-medium |
| `CBackupJob.GetObjectsInJob()` on the copy job | `CObjectInJob[]`, one per linked job, repository or backup | Called on every job by vHC `HC_Reporting/Tools/Scripts/HealthCheck/VBR/vHC-VbrConfig/Public/Get-VhcJob.ps1:475`. That it returns the copy job's links is inferred from D-EM, where each `LinkedJobObject` / `LinkedBackupRepository` carries an `ObjectInJobId` | Medium |
| `Get-VBRLegacyBackupCopySourceJob -Job <CBackupJob>` | `CBackupJob[]`: source jobs of a **legacy** periodic job only | D-LEG (documented v12 and v13) | High that it exists. Unknown what it does with a non-legacy job |
| Per-source worker jobs in `CBackupJob.GetAll()` | `JobType` `SimpleBackupCopyParentWorker` (or `SimpleBackupCopyWorker`), named `<CopyJob>\<SourceJob>` | vHC `Get-VhcJob.ps1:606-622`, `CONTEXT.md` (Child Job), `HC_Reporting/Functions/Collection/DB/CModel.cs:70,76` | Medium |

Notes:

- D-EM splits a legacy job's sources differently. A legacy periodic job (`BackupCopyJobInfo`) has `Includes` (individual VMs and containers) as well as `LinkedJobIncludes` and `LinkedBackupIncludes`. A v12+ job (`ImmediateBackupCopyJobInfo`) has only `LinkedJobIncludes`, `LinkedBackupIncludes` and `LinkedBackupRepositoryIncludes`. So a legacy job's sources can be workloads, which `GetObjectsInJob()` would list directly (inferred).
- vHC `CONTEXT.md` records that `GetSourceJob()` on a backup copy restore point resolves to a per-source child job, and that the child is **not** reachable from the copy job via `GetParentJob()`. If the collector ever wants copy job -> source from the restore point side, it has to go through the worker name or another link, not `GetParentJob()`.
- `Get-VBRComputerBackupCopyJob` appears in the v12 reference with obsolete siblings (`Copy-VBRComputerBackupCopyJob (obsolete)`). Since v12, agent copy jobs are created with `Add-VBRBackupCopyJob` (D-ADD example 3), so they should also come back from `Get-VBRBackupCopyJob` (inferred).

## 2. Copy Mode, and Legacy Periodic

| Candidate | Type / expected values | Source | Confidence |
|---|---|---|---|
| `VBRBackupCopyJob.Mode` | `VBRBackupCopyJobMode`: `Immediate` or `Periodic` | Inferred from the D-ADD / Set parameter | Medium-high |
| `CBackupJob.JobType` = `BackupSync` | Legacy periodic job (created in v11a or earlier) | vHC `CModel.cs:58` (`BackupSync = 51`), `Get-VhcJob.ps1:117`, `HC_Reporting/Functions/Reporting/Html/DataFormers/CJobTypesParser.cs:47`. Matches the D-EM split: `BackupCopyJobInfo` = "periodic backup copy jobs created by Veeam Backup & Replication 11a or earlier" | Medium |
| `CBackupJob.JobType` = `SimpleBackupCopyPolicy` | v12+ backup copy job, **either mode** | vHC `Get-VhcJob.ps1:117`, `CModel.cs:73`. D-EM shows a v13 periodic job and an immediate job with the same `JobType` (`ImmediateBackupCopy`) | Medium |
| `CBackupJob.ScheduleOptions.OptionsContinuous.Enabled` | `True` = immediate, `False` = periodic (v12+ jobs) | Inferred from D-EM: the periodic example differs from the immediate one only by `<ImmediateCopyMode><OptionsContinuous Enabled="false">` | Low-medium |
| Not returned by `Get-VBRBackupCopyJob` | A legacy job might show up only in `Get-VBRJob` / `CBackupJob.GetAll()` | Inferred from D-CONV and D-LEG, which both take the legacy job from `Get-VBRJob` | Low |
| `CBackup.IsTruePerVmContainer` on the copy job's backup | `False` for a single-file legacy chain | D-CONV example (uses it on source backups) | Low as a legacy signal |

Key points:

- **JobType probably separates legacy from new-style, but not periodic from immediate.** Per D-EM, v12+ periodic and immediate jobs are the same job type. Mode has to come from `VBRBackupCopyJob.Mode` or the schedule's continuous flag.
- **Legacy periodic jobs may not exist on VBR 13 at all.** D-MODES (v13): "[For Veeam Backup & Replication on Windows] Periodic backup copy jobs created in Veeam Backup & Replication 11 or earlier are deprecated". The upgrade to 13 requires upgrading their chain format first. The v12 page instead says that legacy jobs "are fully operational", and can be edited but not created. The Veeam Software Appliance is always a fresh v13 install. So on 13.x, the only legacy traces expected are old chains left behind after an upgrade with mapping, which go to the orphaned node (D-MODES, [Upgrading Backup Chain Formats](https://helpcenter.veeam.com/docs/vbr/userguide/backup_copy_change_type.html)). Legacy detection matters on **v12** servers.
- **"Can't be moved":** the docs found here describe upgrading or mapping the chain to a new job, not a move restriction by name. The ticket's premise that a legacy job can't be moved still needs a source or a lab check (open question 5).

## 3. Target Repository

| Candidate | Type / expected values | Source | Confidence |
|---|---|---|---|
| `VBRBackupCopyJob.TargetRepository` | `CBackupRepository` (or a SOBR) | Inferred from D-ADD | Medium-high |
| `CBackupJob.Info.TargetRepositoryId` | `Guid`, matched against repository Ids | vHC `Get-VhcJob.ps1:681` (used for all job types) | Medium for copy jobs |
| The copy job's backup: `CBackup.RepositoryId` | `Guid`. The collector already resolves it (extent -> SOBR) in `Resolve-BackupContext` | Collector, verified for backups in general | High for "where the copies are now", which can differ from the job's configured target after a move |

## Probe Snippet

Paste this into `scripts/Get-VBRBackupInventory.ps1` inside `#region Probe dump`, just before `Set-Content -Path $probeTxt ...`. It uses the collector's `$probe` and `Get-Safe`. It is read-only: one `Get-VBR*` cmdlet that wasn't used before (`Get-VBRLegacyBackupCopySourceJob`), plus property reads and `GetObjectsInJob()`. It's pure ASCII and parses under PowerShell 5.1 and 7.

```powershell
# Backup copy job settings (ticket #9): sources, mode, target. Candidates only.
# Expands nested values, since Format-List * prints them as type names.
$copyTypes = @('SimpleBackupCopyPolicy', 'BackupSync', 'SimpleBackupCopyParentWorker', 'SimpleBackupCopyWorker')
$copyCbj = @(Get-Safe { [Veeam.Backup.Core.CBackupJob]::GetAll() } |
    Where-Object { $null -ne $_ -and $copyTypes -contains [string]$_.JobType })
$bcjById = @{}
foreach ($b in @(Get-Safe { Get-VBRBackupCopyJob -WarningAction SilentlyContinue })) {
    if ($null -ne $b) { $bcjById[[string]$b.Id] = $b }
}
$cbcjIds = @{}
foreach ($b in @(Get-Safe { Get-VBRComputerBackupCopyJob -WarningAction SilentlyContinue })) {
    if ($null -ne $b) { $cbcjIds[[string]$b.Id] = $true }
}
[void]$probe.AppendLine(("==== Backup copy jobs: CBackupJob copy types = {0}, Get-VBRBackupCopyJob = {1}, Get-VBRComputerBackupCopyJob = {2}" -f $copyCbj.Count, $bcjById.Count, $cbcjIds.Count))

# Cross-reference: which job types each cmdlet returns, and the CBackupJob-side candidates.
foreach ($j in @($copyCbj | Select-Object -First 30)) {
    $jid = Get-Safe { [string]$j.Id }
    [void]$probe.AppendLine(('-- {0} | {1} | JobType={2} | InGetVBRBackupCopyJob={3} | InGetVBRComputerBackupCopyJob={4}' -f
        $jid, (Get-Safe { [string]$j.Name }), (Get-Safe { [string]$j.JobType }), $bcjById.ContainsKey([string]$jid), $cbcjIds.ContainsKey([string]$jid)))
    [void]$probe.AppendLine('   Info.TargetRepositoryId          : ' + (Get-Safe { [string]$j.Info.TargetRepositoryId }))
    [void]$probe.AppendLine('   ScheduleOptions.OptionsContinuous: ' + (Get-Safe { ($j.ScheduleOptions.OptionsContinuous | Format-List * | Out-String -Width 250).Trim() }))
    [void]$probe.AppendLine('   IsContinuous                     : ' + (Get-Safe { [string]$j.IsContinuous }))
    foreach ($o in @(Get-Safe { $j.GetObjectsInJob() })) {
        if ($null -eq $o) { continue }
        [void]$probe.AppendLine(('   ObjectInJob: Name={0} | Type={1} | ObjectId={2} | Location={3}' -f
            (Get-Safe { [string]$o.Name }), (Get-Safe { [string]$o.Type }), (Get-Safe { [string]$o.ObjectId }), (Get-Safe { [string]$o.Location })))
    }
    if ((Get-Safe { [string]$j.JobType }) -eq 'BackupSync') {
        foreach ($s in @(Get-Safe { Get-VBRLegacyBackupCopySourceJob -Job $j -WarningAction SilentlyContinue })) {
            if ($null -ne $s) { [void]$probe.AppendLine(('   LegacySourceJob: {0} [{1}] {2}' -f (Get-Safe { [string]$s.Name }), (Get-Safe { [string]$s.Id }), (Get-Safe { [string]$s.JobType }))) }
        }
    }
}

# VBRBackupCopyJob objects: the full object, then each nested value expanded one level.
foreach ($b in @($bcjById.Values | Select-Object -First 10)) {
    [void]$probe.AppendLine(("==== VBRBackupCopyJob '{0}' [{1}] Mode={2}" -f (Get-Safe { [string]$b.Name }), (Get-Safe { [string]$b.Id }), (Get-Safe { [string]$b.Mode })))
    [void]$probe.AppendLine(($b | Format-List * | Out-String -Width 250))
    foreach ($p in @(Get-Safe { $b.PSObject.Properties })) {
        $v = Get-Safe { $p.Value }
        if ($null -eq $v -or $v -is [string] -or $v -is [System.ValueType]) { continue }
        [void]$probe.AppendLine(('-- .{0} ({1})' -f $p.Name, (Get-Safe { $v.GetType().FullName })))
        [void]$probe.AppendLine((Get-Safe { @($v) | Select-Object -First 5 | Format-List * | Out-String -Width 250 }))
    }
}
```

What each line answers:

- The header counts and `InGetVBRBackupCopyJob` show whether `Get-VBRBackupCopyJob` returns `BackupSync` jobs and worker children, or only the configured v12+ jobs.
- `ObjectInJob` lines show whether `GetObjectsInJob()` on a copy job lists its source jobs, repositories or workloads, and how a linked job is identified (`ObjectId` = the source job's Id?).
- `VBRBackupCopyJob` blocks give the real property names and values for `Mode`, `BackupJob`, `SourceRepository`, `Backup` and `TargetRepository`, plus whatever schedule object carries the periodic schedule.
- `Info.TargetRepositoryId` next to `.TargetRepository` shows whether the two agree.

## Open Questions for the Lab Run

1. **Is there a legacy job to probe at all?** On 13.x, probably not (see section 2). Legacy detection (`JobType = BackupSync`, `Get-VBRLegacyBackupCopySourceJob`) can only be confirmed on a v12 server that still has a v11-era periodic job, or a lab built that way. If none can be found, the collector should report `BackupSync` as legacy on the strength of the docs and vHC alone, and say so.
2. Does `VBRBackupCopyJob` have properties named `Mode`, `BackupJob`, `SourceRepository`, `Backup` and `TargetRepository`, as the parameter names suggest? What does `Mode` print (`Immediate` / `Periodic`)?
3. Do periodic and immediate v12+ jobs really share `JobType = SimpleBackupCopyPolicy`? Lab needs one job of each mode. Does `ScheduleOptions.OptionsContinuous.Enabled` (or `IsContinuous`) track the mode?
4. Does `Get-VBRBackupCopyJob` return worker children (`SimpleBackupCopyParentWorker`)? Does it return agent copy jobs, and does `Get-VBRComputerBackupCopyJob` return the same Ids?
5. Is "a legacy periodic job can't be moved" documented anywhere? The sources here only describe upgrading the chain with mapping. If it matters for migration planning, check `Move-VBRBackup` behaviour on a v12 lab (manually, not from the collector).
6. For a copy job whose sources are repositories ("From repositories"), does `GetObjectsInJob()` list the repository, and does `.SourceRepository` return a SOBR or its extents?
7. Does a copy backup's `CBackup.JobId` name the copy job or a per-source worker? This affects how restore points are labelled with their copy job.

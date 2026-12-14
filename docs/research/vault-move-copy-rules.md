# Research: Which Facts Decide Whether a Backup Can Move or Copy into Vault

Ticket #11. Status: **candidates only.** Nothing here has been confirmed by a lab run. Each rule lists its source. Each fact lists where VBR might expose it and how confident that is. A lab probe run decides which facts become columns.

## Question

Which facts decide whether a backup can be moved or copied into Veeam Data Cloud Vault, and from which VBR build? The goal is a sourced list of rules, each with the fact the collector must show, so the column tickets collect what an SE needs to judge eligibility.

"Into Vault" here covers four routes:

- **Move** (Move backup) to a Vault repository, or to a SOBR whose performance tier is Vault.
- **Copy** (Copy backup, a one-time copy) to the same targets. The result is an Exported backup.
- **Evacuate** a SOBR capacity extent onto a Vault capacity extent.
- **Offload** from a performance tier to Vault as the capacity tier, or archive to Vault Archive.

## Short Answer

- **Encryption is the build gate.** Before 13.2 you couldn't move or copy unencrypted backups to Vault. From 13.2, Move and Copy encrypt them on the fly, including partially encrypted chains, but only for whole backups (W1, D1, D2). **Fact:** encryption state per backup, and whether it's partial.
- **Move into object storage needs per-machine chains with separate metadata files** (D1). Single-file chains can never be upgraded in place. They are detached and start a new chain, so their history stays single-file (D5, D6). **Fact:** chain format per backup (see ticket #7).
- **Move and Copy read only the performance tier** (D1, D2). Points on capacity or archive tiers are left behind as (Orphaned). Archive-tier data can't be migrated to another archive tier at all (D9). **Fact:** tier per point (already collected), and extent maintenance state (new).
- **Whole classes of backup can't be moved or copied:**
  - legacy periodic backup copy jobs (Windows backup servers);
  - backups imported without their .vbm;
  - enterprise application plug-ins, cloud plug-ins and Kasten;
  - agent backup policies (Copy only);
  - VeeamZIP into direct object storage;
  - unstructured data (Move); Cloud Connect; and a few more (D1, D2).

  **Facts:** job type, agent job mode, copy mode, import state, VeeamZIP flag.
- **Move to another repository also needs job settings fit for object storage:** synthetic full, reverse incremental and compact full turned off (D1). **Fact:** those job options.
- **Surprises:**
  - **Encryption:** the 13.2 Vault limitations page still says unencrypted backups can't be moved or copied to Vault. The 13.2 operation pages say they can.
  - **Plug-ins:** the 13.2 What's New says every hypervisor plug-in can now Move, but the Backup Move page still lists Proxmox, oVirt and KubeVirt as excluded.
  - **Lab builds:** both are 13.1, so a lab run can't show any 13.2 behaviour.

## Sources

| Ref | Source |
|---|---|
| D1 | VBR 13 User Guide (13.2.0.193 page), Backup Move: https://helpcenter.veeam.com/docs/vbr/userguide/backup_moving.html |
| D2 | VBR 13 User Guide (13.2.0.193 page), Copying Backups Using Console: https://helpcenter.veeam.com/docs/vbr/userguide/copy_backup_console.html (same limits in Backup Copy > Copying Backups: https://helpcenter.veeam.com/docs/vbr/userguide/backup_copy_copy_backups.html) |
| D3 | VBR 13 User Guide (13.2.0.193 page, updated 2026-12-02), Veeam Data Cloud Vault Considerations and Limitations: https://helpcenter.veeam.com/docs/vbr/userguide/data_cloud_limitations.html |
| D4 | VBR 13 User Guide (13.2.0.193 page, updated 2026-12-11), Veeam Agent Backup > Moving Backup: https://helpcenter.veeam.com/docs/vbr/userguide/agent_backup_move.html |
| D5 | VBR 13 User Guide, Upgrading Backup Chain Formats (backup jobs): https://helpcenter.veeam.com/docs/vbr/userguide/backup_change_type.html |
| D6 | VBR 13 User Guide, Upgrading Backup Chain Formats (backup copy jobs): https://helpcenter.veeam.com/docs/vbr/userguide/backup_copy_change_type.html |
| D7 | VBR 13 User Guide, Backup Chain Formats: https://helpcenter.veeam.com/docs/vbr/userguide/per_vm_backup_files.html |
| D8 | VBR 13 User Guide (13.2.0.193 page), Limitations for Capacity Tier: https://helpcenter.veeam.com/docs/vbr/userguide/capacity_tier_limitations.html |
| D9 | VBR 13 User Guide (13.2.0.193 page), Limitations for Archive Tier: https://helpcenter.veeam.com/docs/vbr/userguide/limitations_archive_tier.html |
| D10 | VBR 13 User Guide, Archive Tier (supported backup types): https://helpcenter.veeam.com/docs/vbr/userguide/archive_tier.html |
| D11 | VBR 13 User Guide, Evacuating Backups from Extents: https://helpcenter.veeam.com/docs/vbr/userguide/sobr_evacuate.html |
| D12 | VBR 12 User Guide (archive, 12.3.2.4854), Backup Move: https://helpcenter.veeam.com/archive/backup/120/vsphere/backup_moving.html |
| D13 | VBR 12 User Guide (archive, 12.3.2.4854), Veeam Data Cloud Vault Considerations and Limitations: https://helpcenter.veeam.com/archive/backup/120/vsphere/data_cloud_limitations.html |
| W1 | What's New in VBR 13.2, Backup Repositories ("Seamless backup migration to Veeam Data Cloud Vault"): https://helpcenter.veeam.com/wn/vdp/13.2/backup_repositories.html |
| W2 | What's New in VBR 13.2, Hypervisor Protection ("Move Backup", platform-wide): https://helpcenter.veeam.com/wn/vdp/13.2/hypervisor_protection.html |
| R1 | VBR 13.2 Release Notes, Known Issues, Scale-Out Backup Repository: https://helpcenter.veeam.com/rn/veeam_backup_13_2_release_notes.html |
| K1 | Veeam KB4510, Release Information for VBR 12.1 (12.1.2.172 adds Vault to the UI): https://www.veeam.com/kb4510 |
| P1 | VBR 13 PowerShell Reference, Move-VBRBackup: https://helpcenter.veeam.com/docs/vbr/powershell/move-vbrbackup.html |
| P2 | VBR 13 PowerShell Reference, Copy-VBRBackup: https://helpcenter.veeam.com/docs/vbr/powershell/copy-vbrbackup.html |
| P3 | VBR 13 PowerShell Reference, Add-VBRBackupCopyJob (`-Mode` Periodic or Immediate): https://helpcenter.veeam.com/docs/vbr/powershell/add-vbrbackupcopyjob.html |
| P4 | VBR 13 PowerShell Reference, VBRPerformanceExtent (`Status`) and VBRRepositoryExtentStatus enum: https://helpcenter.veeam.com/docs/vbr/powershell/vbrperformanceextent.html, https://helpcenter.veeam.com/docs/vbr/powershell/enums.html |
| P5 | VBR 13 PowerShell Reference, Get-VBRServer (`-Type Local`): https://helpcenter.veeam.com/docs/vbr/powershell/get-vbrserver.html |
| V1 | VeeamHub vHC, `vHC-VbrConfig/Public/Get-VhcJob.ps1:117` (`BackupSync`, `SimpleBackupCopyPolicy` as backup copy job types) |
| V2 | vHC, `Get-VhcJob.ps1:682-686` (`Options.BackupTargetOptions.Algorithm`, `TransformFullToSyntethic`, `TransformIncrementsToSyntethic`), `:688` (`Info.PwdKeyId`), `:699-700` (`BackupStorageOptions.UseSpecificStorageEncryption`, `StorageEncryptionEnabled`) |
| V3 | vHC, `Get-VhcBackupSessions.ps1:135-144` (agent job `Mode` = `ManagedByBackupServer` or `ManagedByAgent`) |
| V4 | vHC, `Get-VhcCapacityTier.ps1:7`, `:22` (Vault repository type `DataCloudVault` = 6) |
| T7 | This repo, ticket #7 research (chain format): branch `research/chain-format`, `docs/research/chain-format.md` |

vHC paths are relative to `vHC/HC_Reporting/Tools/Scripts/HealthCheck/VBR/vHC-VbrConfig/` in VeeamHub/veeam-healthcheck. They're used here for property names only.

## The Rules

Each rule has an ID that the fact table below refers to. "Min build" is the first build where the docs show the behaviour. "v12" says what the 12.3 docs show.

### Encryption and Compression

| ID | Rule | Min build | Source | v12 |
|---|---|---|---|---|
| E1 | A Vault repository needs encryption on every job that targets it. As a capacity extent it needs capacity-tier encryption instead. | 12.1.2.172 (Vault added) | D3, D8, K1 | Same (D13) |
| E2 | Unencrypted backups can't be moved or copied to Vault. | 12.1.2 to 13.1 | D13; still on D3 at 13.2 (see conflict C1) | Same (D13) |
| E3 | From 13.2, Move and Copy to Vault (or to a SOBR with Vault in the performance tier) can encrypt and recompress on the fly. Unencrypted and partially encrypted backups must be encrypted (the option can't be cleared). Fully encrypted backups keep their key, or can be re-encrypted. | 13.2.0.193 | W1, D1, D2, D4, P1, P2 | Not available |
| E4 | On-the-fly encryption transfers whole backups only. | 13.2 | W1 | n/a |
| E5 | Compression can't be changed on a backup that has at least one encrypted restore point. | 13.2 | D1, D2, D4 | n/a |
| E6 | Agent backup policies can't be encrypted with KMS keys during a Move; use a password. | 13.2 | D4 | n/a |
| E7 | Moving to another job keeps the backup's current settings, and you can't move between encrypted and unencrypted jobs. So an unencrypted workload can't be moved by itself into a job that targets Vault. Only a whole-job move to the repository can encrypt it (inferred from D1 + E4). | 12.0 (move-to-job) | D1, D12, W1 | Same restriction (D12) |

### Chain Format

| ID | Rule | Min build | Source | v12 |
|---|---|---|---|---|
| F1 | Moving to object storage (Vault included) works only for per-machine backups with separate metadata files. | 12.0 | D1, D12 | Same |
| F2 | Moving or copying a single workload needs per-machine backups with separate metadata files. Move-to-job also needs a target repository with per-machine files on. | 12.0 | D1, D2, P1 (`TruePerVm` parameter set) | Same |
| F3 | Move and Copy never change the chain format. | 12.0 | D1, D2, D5 | Same |
| F4 | Per-machine with a single metadata file can be upgraded in place to separate metadata files (Windows backup servers). This is the only upgrade allowed on immutable repositories. No upgrade is possible on rotated drives. | 12.0 | D1, D5, D6 | Upgrade has no "Windows" qualifier in v12 (D12) |
| F5 | Single-file chains can't be upgraded in place. You detach them and the job starts a new chain with an active full. So existing single-file history can never be *moved* to Vault (inferred). It ages out under background retention. | 12.0 | D5, D6 | Same |
| F6 | Backup copy chains: upgrade the source backups first. A mixed immediate-mode chain whose newest part is single-metadata can't be upgraded until the chain turns per-machine. | 12.0 | D6 | Same |
| F7 | A whole-job Copy states no format rule (D2 only restricts per-workload copies). Whether a single-file chain can be copied whole into Vault isn't documented. | 13.x | D2 | Open question Q4 |

### Where the Data Sits

| ID | Rule | Min build | Source | v12 |
|---|---|---|---|---|
| T1 | Move and Copy read only a SOBR's performance tier. To include capacity-tier data, download it first. | 12.0 | D1, D2 | Same |
| T2 | After a Move, the capacity-tier and archive-tier copies go to (Orphaned) and are kept by the source job's retention. | 12.0 | D1 | Same |
| T3 | Backups on extents in maintenance mode aren't moved or copied. | 12.0 | D1, D2 | Same |
| T4 | Move and Copy can't go between extents of one SOBR. | 12.0 | D1, D2 | Same |
| T5 | Archive-tier data can't be migrated to another archive tier. Vault Archive accepts data only from a Vault performance or capacity tier. | 13.x | D9, D3 | Check v12 |
| T6 | You can't evacuate a block performance extent to a direct object storage performance extent; use Move instead. | 13.x | D11 | Check v12 |
| T7 | Adding Vault as a capacity extent next to another provider's extent needs the old extent sealed. That Vault counts as "another provider" is inferred. | 13.x | D8 | Check v12 |
| T8 | Capacity-tier offload takes only inactive chains. Forever-forward chains without GFS never offload. | 12.0 | D8 | Same |
| T9 | Known issue in 13.2: evacuating a capacity extent when the performance tier isn't object storage doesn't reuse blocks on the target, so the target can use several times the source's space. | 13.2.0.193 | R1 | n/a |

### Backup and Job Type

| ID | Rule | Min build | Source | v12 |
|---|---|---|---|---|
| J1 | Backups from legacy periodic-mode backup copy jobs can't be moved (Windows backup servers). Upgrade first: create a new copy job and map it to the backups. | 12.0 | D1, D6 | Same, with no OS qualifier (D12) |
| J2 | Backups imported without the .vbm file can't be moved. | 12.0 | D1 | Same |
| J3 | These can't be moved or copied: enterprise application plug-ins, MongoDB, cloud plug-ins (AWS, Google Cloud, Azure) and Kasten. Move also excludes Epic EHR, oVirt KVM, Proxmox VE and KubeVirt. But see conflict C2. | 12.0; list changes by build | D1, D2, W2 | v12 Move list is shorter (D12) |
| J4 | Agent backup policies (managed by the agent) can't be copied, and can't be moved to another job. | 12.0 | D2, D4 | Same |
| J5 | Unstructured data backups can't be moved. From 13.2 they can be copied to Vault (on the backup copy engine). | 13.2 for Copy | D1, W1 | Not to Vault |
| J6 | VeeamZIP backups can't be moved to direct object storage or to an object-storage performance tier. | 12.0 | D1 | Same |
| J7 | No Move or Copy to, from or between Cloud Connect repositories. | 12.0 | D1, D2 | Same |
| J8 | Backups on an HPE StoreOnce repository that's a storage-copy target can't be moved. | 12.0 | D1 | Same (v12 names a StoreOnce backup copy target) |
| J9 | Other exclusions: vSphere Self-Service Portal backups can't be moved. For VMware Cloud Director, only whole jobs or vApps move or copy, not VMs, and only vApps linked to a job. | 12.0 | D1, D2 | Same |
| J10 | Workloads can't be moved into a job that already processes them. Agent jobs can't move between cluster and server or workstation jobs. | 12.0 | D1, D4 | Same |
| J11 | Orphaned or detached backups (no live job): Move to another repository works by retargeting the backup's job, so it is probably not offered for a backup with no job (inferred). The Copy limits don't exclude orphaned backups. Neither page says so directly. | 12.0 | D1, D2 (inferred) | Same (inferred) |

### Job Settings (Move to Another Repository Only)

| ID | Rule | Min build | Source | v12 |
|---|---|---|---|---|
| S1 | Moving to object storage by "move to another repository" needs synthetic full, reverse incremental and compact full turned off on the job. The alternative is to move to a job already targeted at object storage. | 12.0 | D1 | Same |
| S2 | After a Move, the job is re-enabled. Moving to another job applies the target job's GFS settings and deletes GFS points those settings don't keep. Moving all backups to another repository keeps the GFS flags. | 12.0 | D1 | Same |

### What a Copy Turns Into

| ID | Rule | Min build | Source | v12 |
|---|---|---|---|---|
| CP1 | A copied backup appears as (Exported). It has no job retention: it's kept until deleted, or for a fixed "delete automatically in" period. | 12.0 | D2 | Same |
| CP2 | Exported backups can go to an archive tier. So can orphaned backups with GFS flags. Imported backups can't. | 12.0 | D10, D9 | Same |

## Conflicts in the Docs

- **C1. Can unencrypted backups go to Vault on 13.2?**
  - **No:** D3 (13.2 page, updated 2026-12-02) still says "You cannot move or copy unencrypted backups to Veeam Data Cloud Vault."
  - **Yes:** W1, D1, D2 and D4 (all 13.2) say unencrypted and partially encrypted backups are encrypted during the move or copy.
  - **Reading:** D3 is probably a leftover line, so treat the operation pages as current. Confirm on a 13.2 server (Q1).
- **C2. Can plug-in backups be moved?**
  - **Yes:** W2 says backup chains "can be moved to another repository or job for every plug-in platform".
  - **No:** D1 still lists oVirt KVM, Proxmox VE and KubeVirt as excluded.
  - **Reading:** the What's New line probably covers hypervisor plug-ins only, not enterprise application or cloud plug-ins. For which hypervisor plug-ins, see Q2.
- **C3. Is "legacy periodic mode" the same as today's periodic mode?** P3 still creates backup copy jobs with `-Mode Periodic`. J1 says *legacy* periodic. So J1 most likely means copy jobs created before v12, not v12-or-later jobs in periodic mode (inferred). The collector needs a fact that separates the two (see facts table, X5).

## Facts the Collector Must Show

**Already collected** means it's in today's CSVs. **Derivable** means it can be worked out from today's CSVs (inferred, needs checking). **New** means it needs a probe first.

| ID | Fact | Rules | Status | Candidate path | Type / expected values | Confidence |
|---|---|---|---|---|---|---|
| X1 | VBR build | E2, E3, J5, T9 | Already collected | `Get-VBRBackupServerInfo` `.Build` (already used for `$vbrVersion`) | version, e.g. 13.1.2.57 | High |
| X2 | Backup server OS (Windows or Linux / Veeam Software Appliance) | F4, J1, J3 | New | `Get-VBRServer -Type Local` (P5), then a platform or OS property on it or on `.Info` (name unknown) | string/enum | Low: property name not known |
| X3 | Encryption state per backup and per point, including "partial" | E1 to E5, E7 | New | Backup: an `*Encrypt*` / `*KeySet*` / `*PwdKey*` member of `CBackup`. Point: a key or encryption member of `CStorage`. Job: `Info.PwdKeyId` (V2), `BackupStorageOptions.StorageEncryptionEnabled` (V2) | bool or Guid (empty = none) | Medium for the job (vHC reads it). Low for backup and storage: names not known. "Partial" means some points are encrypted and some aren't, so it can be derived per backup once a per-storage flag exists |
| X4 | Chain format (separate metadata / single metadata / single file) | F1 to F7 | Derivable in part; new for a direct flag | See T7: `CBackup.IsTruePerVmContainer`, child backups, workloads per `StorageId` | bool + structure | Medium (T7) |
| X5 | Backup copy job kind: legacy periodic vs v12+ | J1 | New | `CBackupJob.JobType`: `BackupSync` vs `SimpleBackupCopyPolicy` (V1). That `BackupSync` means legacy is inferred. Also the job's copy mode (Periodic or Immediate, P3) on `Get-VBRBackupCopyJob` output (property name not documented) | string enum | Medium for JobType (already in Jobs CSV). Low for the legacy meaning |
| X6 | Agent job mode (managed by the backup server vs by the agent, i.e. policy) | J4, E6 | New | `Mode` on `Get-VBRComputerBackupJob` output (V3) | `ManagedByBackupServer` / `ManagedByAgent` | Medium |
| X7 | Backup origin type: plug-in, cloud plug-in, Kasten, unstructured, VeeamZIP, VCD, self-service | J3, J5, J6, J9 | Partly collected (`JobType`) | `CBackup.JobType`, `CBackup.TypeToString` (vHC uses `TypeToString` but calls it unreliable). VeeamZIP: a `*VeeamZip*` member (name unknown) | string | Medium for JobType; low for VeeamZIP |
| X8 | Import state, whether the import had its .vbm, and job link state (orphaned or detached) | J2, J11, CP2 | Partly collected (`BackupIsImported`, `JobLinkState`) | Imported without .vbm: unknown. Maybe a metadata path or "no metadata" member on `CBackup` | bool | Low |
| X9 | Tier per point | T1, T2, T5 | Already collected | `OnPerformanceTier`, `OnCapacityTier`, `OnArchiveTier` | bool | High |
| X10 | SOBR extent state (Normal, Maintenance, Sealed) | T3, T7 | New | `$ext.Status` on `$sobr.Extent` (P4, `VBRRepositoryExtentStatus`). Same property on capacity extents: TBC | enum | High for performance extents (documented) |
| X11 | Repository type of target and source (Vault, Cloud Connect, StoreOnce, rotated drives, immutable) | E1, J7, J8, F4 | Partly collected (`Type` in the Repositories CSV) | `CBackupRepository.Type` (Vault = `DataCloudVault` / 6, V4). Rotated drives: `IsRotatedDriveRepository` (vHC `Get-VhcRepository.ps1:93`). Immutable: `GetImmutabilitySettings().IsEnabled` (vHC `Get-VhcRepository.ps1:109`) | enum / bool | Medium |
| X12 | Job backup method: synthetic full, reverse incremental, compact full | S1 | New | `Options.BackupTargetOptions.Algorithm`, `TransformFullToSyntethic`, `TransformIncrementsToSyntethic` (V2). Compact full: a `*Compact*` member under `Options` (name unknown) | enum / bool | Medium for the first three; low for compact |
| X13 | Job retention and GFS settings (what a Move or move-to-job keeps) | S2 | New (separate ticket) | `Options.GfsPolicy.*`, `BackupStorageOptions.RetainCycles` / `RetainDaysToKeep` (vHC `Get-VhcJob.ps1:690-709`) | ints / bools | Medium |

## Probe Snippet

This snippet would go in the collector's `#region Probe dump`, after the backup and job samples. It reuses the collector's `Get-Safe`, `$probe`, `$backupSamples`, `$probeSamples`, `$jobSamples` and `Get-VBRBackupRepository -ScaleOut`. It calls only `Get-*` cmdlets and read-only members. It's pure ASCII and uses no syntax that needs PowerShell 7. It was parsed and run with mock objects under PowerShell 7 only, not yet under Windows PowerShell 5.1 or against VBR.

The existing probe already dumps `CBackup`, `CStorage` and job objects with `Format-List *`. So X3, X7 and X8 may already show up in past lab probe files. Check those first. This snippet adds what `Format-List *` misses: nested option objects, child backups, the backup server host and extent status. It also adds a filtered member list per object, so the relevant names are easy to find.

```powershell
# ---- Vault move/copy eligibility probe (ticket #11). Read-only. ----
$vaultPattern = 'Encrypt|Crypt|KeySet|PwdKey|Kms|PerVm|Meta|Vbm|Format|Compact|Synthe|Algorithm|Transform|Reverse|Mode|Periodic|Legacy|Policy|Import|Export|Zip|Rotat|Immutab|Status|Seal|Mainten|Platform|OsType|Linux|Appliance'
$vaultDump = {
    param($Title, $Object)
    if ($null -eq $Object) { [void]$probe.AppendLine("==== Vault probe: $Title : <null>"); return }
    $typeName = Get-Safe { $Object.GetType().FullName }
    [void]$probe.AppendLine("==== Vault probe: $Title [$typeName]")
    foreach ($p in @(Get-Safe { $Object.PSObject.Properties })) {
        if ($null -eq $p -or $p.Name -notmatch $vaultPattern) { continue }
        $v = Get-Safe { $p.Value }
        $text = if ($v -is [string] -or $v -is [System.ValueType]) { [string]$v } else { Get-Safe { ($v | Out-String -Width 250).Trim() } }
        [void]$probe.AppendLine(('  {0} = {1}' -f $p.Name, $text))
    }
}

# X2: backup server host, for OS / appliance detection.
$localHost = @(Get-Safe { Get-VBRServer -Type Local -WarningAction SilentlyContinue }) | Select-Object -First 1
if ($localHost) {
    [void]$probe.AppendLine('==== Vault probe: Get-VBRServer -Type Local')
    [void]$probe.AppendLine(($localHost | Format-List * | Out-String -Width 250))
    [void]$probe.AppendLine((Get-Safe { $localHost.Info | Format-List * | Out-String -Width 250 }))
}

# X3, X4, X7, X8: backup objects, their first child, and one storage per sample.
foreach ($key in $backupSamples.Keys) {
    $b = $backupSamples[$key]
    & $vaultDump "Backup [$key]" $b
    $child = @(Get-Safe { $b.FindChildBackups() }) | Select-Object -First 1
    if ($child) { & $vaultDump "Child of backup [$key]" $child }
    $stg = @(Get-Safe { $b.GetAllStorages() }) | Select-Object -First 1
    if ($stg) { & $vaultDump "First storage of backup [$key]" $stg }
}
foreach ($key in $probeSamples.Keys) {
    & $vaultDump "Storage [$key]" $probeSamples[$key].Storage
}

# X5, X6, X12: job objects and their nested option blocks.
foreach ($src in $jobSamples.Keys) {
    $j = $jobSamples[$src]
    & $vaultDump "Job from $src" $j
    foreach ($path in 'Options.BackupTargetOptions', 'Options.BackupStorageOptions', 'Options.GenerationPolicy', 'BackupStorageOptions', 'Info') {
        $o = $j
        foreach ($part in $path.Split('.')) { $o = Get-Safe { $o.$part }; if ($null -eq $o) { break } }
        if ($o) {
            [void]$probe.AppendLine("==== Vault probe: Job from $src .$path")
            [void]$probe.AppendLine(($o | Format-List * | Out-String -Width 250))
        }
    }
}
# X5: one CBackupJob of each JobType, so BackupSync (legacy copy) shows up if present.
$seenTypes = @{}
foreach ($j in @(Get-Safe { [Veeam.Backup.Core.CBackupJob]::GetAll() })) {
    $t = Get-Safe { [string]$j.JobType }
    if (-not $t -or $seenTypes.ContainsKey($t)) { continue }
    $seenTypes[$t] = $true
    & $vaultDump "CBackupJob type $t" $j
}

# X10, X11: extent status and repository flags.
foreach ($sobr in @(Get-Safe { Get-VBRBackupRepository -ScaleOut -WarningAction SilentlyContinue })) {
    foreach ($ext in @(Get-Safe { $sobr.Extent })) {
        [void]$probe.AppendLine(('==== Vault probe: perf extent {0} Status={1} RepoType={2}' -f (Get-Safe { $ext.Repository.Name }), (Get-Safe { [string]$ext.Status }), (Get-Safe { [string]$ext.Repository.Type })))
    }
    foreach ($c in @(Get-Safe { Get-VBRCapacityExtent -Repository $sobr -WarningAction SilentlyContinue })) {
        & $vaultDump ("Capacity extent " + (Get-Safe { $c.Repository.Name })) $c
    }
}
foreach ($r in @(Get-Safe { Get-VBRBackupRepository -WarningAction SilentlyContinue }) | Select-Object -First 10) {
    & $vaultDump ("Repository " + $r.Name) $r
}
```

Notes on the snippet:

- **Reads only.** `FindChildBackups()` is read-only (KB4485, via T7). `GetAllStorages()` and `CBackupJob::GetAll()` are lookups (`GetAll` is already in the collector). `GetAllStorages` is an inferred name. If it doesn't exist, `Get-Safe` returns nothing.
- **Fixed size.** It dumps one object per sample key, so its output stays small on large servers.
- **Uses a scriptblock.** The dump helper is a scriptblock, not a function. That avoids adding a named function and works when the collector is pasted in as a function.
- **Repository names.** The dump prints repository names. They stay in the local probe file, as today.

## Open Questions for the Lab Run

- **Q1. 13.2 behaviour can't be probed on the lab builds.** Both are 13.1 (13.1.0.411, 13.1.2.57), and E3 to E6 and J5 need 13.2.0.193 or later. Either upgrade one lab server, or mark these rules "docs only". The same run should settle C1.
- **Q2. Which plug-in backups can be moved on 13.2 (C2)?** Check a Proxmox or other hypervisor plug-in backup in the 13.2 console: is Move backup offered?
- **Q3. Where's the encryption flag?** Find the per-backup and per-storage member that shows encryption (X3). Then find whether one backup can hold both encrypted and unencrypted storages ("partially encrypted"). A lab test needs a job whose encryption was turned on mid-chain.
- **Q4. Can a whole single-file chain be copied to Vault (F7)?** D2 doesn't forbid it, but F1 forbids moving one. This needs a 13.2 lab with a single-file chain, which v13 can't create on a new repository (D7). Use an old chain, or an import of one.
- **Q5. Is `BackupSync` the legacy periodic copy job (C3, X5)?** Check on a lab copy job created before v12 and on a v12+ periodic one. If no pre-v12 job exists in the lab, leave this as a candidate only.
- **Q6. Backup server OS (X2).** Which member of `Get-VBRServer -Type Local` (or its `.Info`) tells a Windows server from the Linux-based Veeam Software Appliance, when the collector runs remotely?
- **Q7. Compact full and imported-without-.vbm (X8, X12).** Find the members, or confirm they aren't exposed.
- **Q8. Capacity extent status.** Do capacity extents expose `Status` (maintenance or sealed) like performance extents (X10)?
- **Q9. Does Vault count as "another provider" for capacity extents (T7)?** That is, must an S3 or Azure capacity extent be sealed before a Vault capacity extent is added? The docs don't name Vault.
- **Q10. Are orphaned backups offered for Move or Copy (J11)?** On a 13.1 lab server, check whether Move backup and Copy backup are offered for a backup with `JobLinkState` = NoJob or JobNotFound. Check imported backups too.

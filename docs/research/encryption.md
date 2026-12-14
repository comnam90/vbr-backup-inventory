# Research: Where VBR Exposes Encryption per Backup

Ticket: #6. Status: **candidates only.** Nothing here is lab-confirmed. Each item gives its source, and names marked (inferred) are guesses for the lab probe to settle. Once confirmed, facts move to [docs/vbr-sdk-notes.md](../vbr-sdk-notes.md) with the build they were checked on.

## Why It Matters

From VBR 13.2 you can move or copy unencrypted or partly encrypted backups into Veeam Data Cloud Vault and encrypt them on the way. Before 13.2 that wasn't possible: "You cannot move or copy unencrypted backups to Veeam Data Cloud Vault" ([Vault limitations, UG v13](https://helpcenter.veeam.com/docs/vbr/userguide/data_cloud_limitations.html)). So an inventory needs to know, for each backup, whether every restore point is encrypted, some are, or none are.

## Short Answer

1. **For VM, agent and plug-in backups (`CBackup`, `CStorage`, `COib`), the documentation has no per-backup or per-file encryption property.** These are undocumented .NET types. Any flag on them has to be found by a lab probe.
2. **Encryption can differ between files in one backup.** So the target is a per-storage (per-file) flag. A per-backup roll-up is not enough. The documentation says so outright:
   - "If you enable encryption, Veeam Backup & Replication will automatically create a full backup file during the next job session ... Note that Veeam Backup & Replication does not encrypt the previous backup chain created by this job." ([Encrypting Backup Jobs, UG v13, build 13.2.0.193](https://helpcenter.veeam.com/docs/vbr/userguide/encrypting_backup_jobs.html))
   - Disabling encryption works the other way round: the old chain stays encrypted and a new unencrypted full is started. Changing the key starts a new increment under the new key (same page).
   - On Vault moves: "If backups are not encrypted or are only partially encrypted, you must encrypt them with a password or KMS key." ([Backup Move, UG v13, build 13.2.0.193](https://helpcenter.veeam.com/docs/vbr/userguide/backup_moving.html))
3. **The job's encryption setting is only a hint.** It describes the next run, not the files on disk.
4. **The only documented per-backup flag is `VBRUnstructuredBackup.IsEncrypted`,** for NAS and object storage backups. It exists in both v12 and v13.
5. **The capacity-tier copy of a point can be encrypted when its performance-tier copy isn't.** SOBR capacity-tier encryption is set separately from the job's encryption. Vault used as a capacity extent needs capacity-tier encryption, not job encryption ([Vault limitations](https://helpcenter.veeam.com/docs/vbr/userguide/data_cloud_limitations.html), [Job Encryption](https://helpcenter.veeam.com/docs/vbr/userguide/encryption_job.html)).

## Candidates

Confidence: **High** means it is documented, or read by vHC in production code. **Medium** means a documented concept on an undocumented property path. **Low** means inferred.

### A. Per storage file: `CStorage` (the target)

| | |
|---|---|
| Path | `$rp.GetStorage()`, which the collector already calls. Then the shadow storage on the capacity extent, from `[Veeam.Backup.Core.CStorage]::FindShadowStorageByOriginalStorageId(...)`, which the collector also already calls. |
| Candidate members | Unknown. Look for any property whose name matches `Encrypt\|Crypt\|KeySet\|Kms\|Key`, on the storage itself and on nested objects (`Info`, `Stats`). A boolean (`IsEncrypted`-style) or a key-set / crypto-key id that is empty when unencrypted is plausible **(inferred)**. No source names one. |
| Expected values | bool, or a Guid / id that is empty or all zeros when unencrypted **(inferred)** |
| Source | None documents it. The need for it comes from the UG pages quoted under Short Answer, items 2 and 5. |
| Confidence | Low, until the lab probe lists the members |
| v12 | Unknown. `CStorage` is an internal type and can change between builds. |

The existing probe already runs `Format-List *` on one sample storage per tier combination. If an earlier lab Probe file is to hand, search its `-- Storage` sections for `Encrypt` or `Key`. That costs nothing. But `Format-List *` prints nested objects as type names only, and the sampling key (tier and job type) doesn't separate encrypted from unencrypted backups. Snippets 1 and 2 below fix both.

### B. Per restore point: `COib` (`Get-VBRRestorePoint` output)

| | |
|---|---|
| Path | `$rp` and `$rp.Info` (inferred) |
| Candidate members | Same name scan as A **(inferred)** |
| Source | None. Encryption is a property of the file, so the flag more likely sits on the storage than on the point **(inferred)**. |
| Confidence | Low |
| v12 | Unknown |

### C. Per backup: `CBackup` (`Get-VBRBackup` output)

| | |
|---|---|
| Path | `$backup`, `$backup.Info` (inferred) |
| Candidate members | Same name scan **(inferred)**. A backup-level flag would have to be either "any file encrypted" or "all files encrypted". The lab must check which, using the partly encrypted backup in the lab setup. |
| Source | The [Get-VBRBackup](https://helpcenter.veeam.com/docs/vbr/powershell/get-vbrbackup.html) docs return `CBackup` and document no properties for it. |
| Confidence | Low |
| v12 | Unknown |

### D. Per backup, unstructured data: `VBRUnstructuredBackup.IsEncrypted`

| | |
|---|---|
| Path | `Get-VBRUnstructuredBackup` then `.IsEncrypted` |
| Type / values | Boolean: "Defines that the backup is encrypted" |
| Source | [VBRUnstructuredBackup, PS ref v13](https://helpcenter.veeam.com/docs/vbr/powershell/vbrunstructuredbackup.html). The v12 page ([archive](https://helpcenter.veeam.com/archive/backup/120/powershell/vbrunstructuredbackup.html)) has the same property table. |
| Confidence | High that it exists. Unknown what it reports for a partly encrypted backup. |
| v12 | Present |

The collector reads `Get-VBRBackup` today, not `Get-VBRUnstructuredBackup`. Match the two on `Id` **(inferred)**.

### E. Job settings (hint only)

| | |
|---|---|
| Path | `[Veeam.Backup.Core.CBackupJob]::GetAll()` or `Get-VBRJob`, then `.BackupStorageOptions.StorageEncryptionEnabled` and `.BackupStorageOptions.UseSpecificStorageEncryption` |
| Type / values | bool |
| Source | vHC `vHC/HC_Reporting/Tools/Scripts/HealthCheck/VBR/vHC-VbrConfig/Public/Get-VhcJob.ps1:699-700` |
| Other job types | The agent and backup copy cmdlets take `-EnableEncryption` / `-EncryptionKey` / `-KMSServer` on their storage options ([Set-VBRStorageOptions](https://helpcenter.veeam.com/docs/vbr/powershell/set-vbrstorageoptions.html), [Set-VBRBackupCopyJobStorageOptions](https://helpcenter.veeam.com/docs/vbr/powershell/set-vbrbackupcopyjobstorageoptions.html), [Set-VBRJobAdvancedStorageOptions](https://helpcenter.veeam.com/docs/vbr/powershell/set-vbrjobadvancedstorageoptions.html)). The property names on the objects they return aren't documented in the reference at this build, so the probe scans for them. |
| Confidence | High for the path on `CBackupJob`. **Not reliable** for whether a backup is encrypted (Short Answer, item 2). |
| v12 | vHC supports v12, so the `CBackupJob` path is very likely present **(inferred)** |

Use: if a job has encryption on and the backup has files from before it was switched on, the backup is partly encrypted. The job flag can't show that.

### F. Repository and SOBR tier settings (for capacity and archive copies)

| | |
|---|---|
| Path | `Get-VBRBackupRepository -ScaleOut`, then `.EncryptionEnabled`, `.EncryptionKey` (capacity tier) and `.ArchiveTierEncryptionEnabled` |
| Path | `Get-VBRBackupRepository`, then `.Options.EpEncryptionEnabled`. What it means is unclear. Agent ("Ep" = endpoint) backup encryption at repository level is a guess **(inferred)**. |
| Source | vHC `.../vHC-VbrConfig/Public/Get-VhcRepository.ps1:80,85` (SOBR) and `:36` (repository options). The SOBR objects come from `Get-VBRBackupRepository -ScaleOut` (`:26`). |
| Confidence | High that the properties exist. Medium that SOBR `EncryptionEnabled` means "capacity tier encrypted". The UG describes this setting, but the property-to-setting mapping is vHC's, not documented. |
| v12 | vHC reads them on v12 too **(inferred)** |

Use: for a point on the capacity tier (`IsContentExternal`), the shadow storage's own flag from A is the best evidence. Failing that, the SOBR's capacity-tier encryption flag is.

### Not Useful (traps)

- **`Get-VBREncryptedBackup`** returns `VBRImportedEncryptedBackup`, which has only a `Path` property. Its `-Name` is documented as "names of the imported encrypted backups". It lists imported encrypted backups that still need a password, not every encrypted backup ([Get-VBREncryptedBackup](https://helpcenter.veeam.com/docs/vbr/powershell/get-vbrencryptedbackup.html), [VBRImportedEncryptedBackup](https://helpcenter.veeam.com/docs/vbr/powershell/vbrimportedencryptedbackup.html)). It's still worth a count in the probe, to see what it returns on a normal server.
- **The `Get-VBRRestorePoint` error "encrypted or created by an enterprise application plug-in"** (sdk-notes) is no test for encryption. It fires for plug-in backups too, and it means "points could not be read". Whether it fires for an encrypted backup whose key VBR holds is unknown **(inferred: probably not)**.
- **13.2 PowerShell changes are on the write side only.** `Move-VBRBackup`, `Copy-VBRBackup` and `Copy-VBRUnstructuredBackup` gained `EnableEncryption`, `EncryptionKey`, `KMSServer` and `CompressionLevel`. No Get-side encryption property was added ([v13.2 Updated Cmdlets](https://helpcenter.veeam.com/docs/vbr/powershell/updated_cmdlets_v13.2.html)). Note that the PowerShell type pages in the index used here were last crawled at build 13.1.1.18. The UG and changelog pages are at 13.2.0.193.
- `Start-VBREncryptionAnalysis` / `VBREncryptionAnalysis` are about malware detection (ransomware encrypting the source data), not backup encryption.

## Probe Snippets

All snippets are pure ASCII and work in PS 5.1. They read properties only, through `Get-Safe`, and call no SDK methods beyond what the collector already calls (`GetStorage()`, `FindShadowStorageByOriginalStorageId`). They use `Get-Member` to list member names, so no property name is guessed. Methods whose names match are listed but **not invoked**.

### Snippet 1: State, before the restore-point loop

Next to `$backupSamples = @{}`:

```powershell
$encSamples = @{}   # BackupId -> oldest/newest point and storage, for the encryption probe (#6)
```

### Snippet 2: Sample capture, inside the restore-point loop

After the existing `$probeSamples[$probeKey] = ...` block, still inside `foreach ($rp in $points)`. This keeps the oldest and the newest point of up to 25 backups, so a backup encrypted partway through shows both states. The capacity-tier shadow storage is kept too, if found.

```powershell
        # Encryption probe (#6): oldest and newest point per backup, with shadow storage.
        $encKey = [string]$backup.Id
        $encWhen = Get-Safe { $rp.CreationTimeUtc }
        $encShadow = if ($onCapacity) { $shadow } else { $null }
        $encItem = @{ Rp = $rp; Storage = $storage; Shadow = $encShadow; When = $encWhen }
        if (-not $encSamples.ContainsKey($encKey)) {
            if ($encSamples.Count -lt 25) {
                $encSamples[$encKey] = @{ Backup = $backup; Oldest = $encItem; Newest = $encItem }
            }
        } else {
            $e = $encSamples[$encKey]
            if ($encWhen -and $e.Oldest.When -and $encWhen -lt $e.Oldest.When) { $e.Oldest = $encItem }
            if ($encWhen -and $e.Newest.When -and $encWhen -gt $e.Newest.When) { $e.Newest = $encItem }
        }
```

In the lab, run the collector with `-BackupName` set to the lab jobs below, so they make up the 25.

### Snippet 3: Dump, in the `#region Probe dump`

Before `Set-Content -Path $probeTxt ...`:

```powershell
# ---- Encryption probe (#6): list every member whose name suggests encryption, on the
# objects that could carry it. Property values are read; methods are only named.
$encPattern = 'Encrypt|Crypt|KeySet|Kms|Key'
$encNested  = @('Info', 'Options', 'Stats', 'BackupStorageOptions', 'StorageOptions', 'EncryptionOptions')
$encDump = {
    param($Object, [string]$Label, [int]$Depth)
    if ($null -eq $Object) { [void]$probe.AppendLine("  $Label = <null>"); return }
    $typeName = Get-Safe { $Object.GetType().FullName }
    [void]$probe.AppendLine("  $Label [$typeName]")
    $members = @(Get-Safe { Get-Member -InputObject $Object -MemberType Properties })
    foreach ($m in $members) {
        $n = $m.Name
        if ($n -match $encPattern) {
            $v = Get-Safe { $Object.$n }
            [void]$probe.AppendLine("    $n = $v")
        }
    }
    $methods = @(Get-Safe { Get-Member -InputObject $Object -MemberType Method } |
        Where-Object { $_.Name -match $encPattern } | ForEach-Object { $_.Name } | Select-Object -Unique)
    if ($methods.Count -gt 0) { [void]$probe.AppendLine("    methods (not called): $($methods -join ', ')") }
    if ($Depth -gt 0) {
        foreach ($m in $members) {
            if ($encNested -contains $m.Name) {
                $n = $m.Name
                & $encDump (Get-Safe { $Object.$n }) "$Label.$n" ($Depth - 1)
            }
        }
    }
}

[void]$probe.AppendLine("==== Encryption probe: $($encSamples.Count) backups sampled")
foreach ($k in $encSamples.Keys) {
    $e = $encSamples[$k]
    [void]$probe.AppendLine("== Backup '$($e.Backup.Name)' [$k] JobId=$(Get-Safe { $e.Backup.JobId })")
    & $encDump $e.Backup 'Backup' 1
    foreach ($which in 'Oldest', 'Newest') {
        $it = $e[$which]
        [void]$probe.AppendLine("  -- $which point $(ConvertTo-UtcString $it.When)")
        & $encDump $it.Rp "$which.Rp" 1
        & $encDump $it.Storage "$which.Storage" 1
        if ($it.Shadow) { & $encDump $it.Shadow "$which.ShadowStorage" 1 }
    }
}

# Job-level settings (hint only): one entry per sampled job source.
foreach ($src in $jobSamples.Keys) {
    [void]$probe.AppendLine("== Encryption on job sample from $src")
    & $encDump $jobSamples[$src] 'Job' 1
}
# Every CBackupJob's storage encryption flags, so lab jobs can be told apart.
foreach ($j in @(Get-Safe { [Veeam.Backup.Core.CBackupJob]::GetAll() })) {
    $o = Get-Safe { $j.BackupStorageOptions }
    [void]$probe.AppendLine(("  JOB {0} [{1}] StorageEncryptionEnabled={2} UseSpecificStorageEncryption={3}" -f
        $j.Name, $j.Id, (Get-Safe { $o.StorageEncryptionEnabled }), (Get-Safe { $o.UseSpecificStorageEncryption })))
}

# Unstructured backups carry a documented IsEncrypted.
foreach ($ub in @(Get-Safe { Get-VBRUnstructuredBackup -WarningAction SilentlyContinue } | Select-Object -First 10)) {
    [void]$probe.AppendLine(("  UNSTRUCTURED {0} [{1}] IsEncrypted={2}" -f $ub.Name, $ub.Id, (Get-Safe { $ub.IsEncrypted })))
}

# SOBR tier encryption and repository options.
foreach ($sobr in @(Get-Safe { Get-VBRBackupRepository -ScaleOut -WarningAction SilentlyContinue })) {
    [void]$probe.AppendLine(("  SOBR {0} EncryptionEnabled={1} ArchiveTierEncryptionEnabled={2}" -f
        $sobr.Name, (Get-Safe { $sobr.EncryptionEnabled }), (Get-Safe { $sobr.ArchiveTierEncryptionEnabled })))
    & $encDump $sobr 'Sobr' 0
}
foreach ($r in @(Get-Safe { Get-VBRBackupRepository -WarningAction SilentlyContinue } | Select-Object -First 5)) {
    [void]$probe.AppendLine("  REPO $($r.Name) Options.EpEncryptionEnabled=$(Get-Safe { $r.Options.EpEncryptionEnabled })")
}

# What Get-VBREncryptedBackup returns on a normal server (expected: imported, locked backups only).
$encImported = @(Get-Safe { Get-VBREncryptedBackup -WarningAction SilentlyContinue })
[void]$probe.AppendLine("==== Get-VBREncryptedBackup : $($encImported.Count) backups")
foreach ($x in ($encImported | Select-Object -First 5)) { [void]$probe.AppendLine("  $(Get-Safe { $x.Path })") }
```

Notes on the snippets:

- `$encDump` is a scriptblock, not a function, so it can't clash with a name in a customer's session when the collector is pasted in as a function. It sees `$probe`, `$encPattern` and `$encNested` through dynamic scope.
- `EncryptionKey` objects print as their type name or description. The probe output must not end up in the repo anyway. Key **ids** are fine to look at: they aren't secrets.
- The `Get-VBRBackupRepository` and `CBackupJob::GetAll()` calls repeat reads that the collector makes earlier. That's acceptable for a probe. A real column would reuse the cached objects.

## Lab Setup the Probe Needs

On a 13.1 or 13.2 lab, with a tiny VM:

1. **Plain:** backup job, never encrypted.
2. **Encrypted:** backup job, encrypted with a password from the first run.
3. **Switched on:** backup job run twice unencrypted, then encryption enabled and run again. Per the UG this gives an unencrypted chain plus a new encrypted full: the "partially encrypted" case Vault 13.2 cares about.
4. **Switched off:** the reverse of 3.
5. **Key changed:** encrypted job, then the password changed and the job run again.
6. **Capacity tier:** SOBR with capacity-tier encryption on and copy policy on, fed by job 1 (unencrypted). Then the performance copy is unencrypted and the capacity copy encrypted.
7. Optional: one NAS or object storage job, to see `IsEncrypted` on the unstructured side.
8. Optional on 13.2: copy job 3's backup to a Vault or other object repository with encryption chosen on the copy, then probe the copy.

Run the collector with `-BackupName` covering these jobs, and record the build.

## Open Questions for the Lab Run

1. Does `CStorage` (or its `Info`) have a member that separates the encrypted and unencrypted files in jobs 3 and 4? Its name, type and values?
2. Does it change when the key changes (job 5)? A key-set id would, a boolean wouldn't. Either answers the Vault question.
3. Does `CBackup` have a backup-level flag? For job 3, does it read "any encrypted", "all encrypted" or "the job's current setting"?
4. Is there anything on `COib` (the restore point), or only on the storage?
5. On the capacity-tier shadow storage of job 6, does the flag from 1 read encrypted while the performance copy reads unencrypted? Does SOBR `EncryptionEnabled` match?
6. What does `Get-VBREncryptedBackup` return on a server with encrypted backups whose keys are all known? Empty is expected.
7. Does `Get-VBRRestorePoint` work normally on the encrypted jobs (2, 3, 5)? Expected yes, since VBR holds the key.
8. What does `VBRUnstructuredBackup.IsEncrypted` report for a NAS job whose encryption was switched on partway through?
9. Do the job-level properties for agent, backup copy and plug-in jobs (`Get-VBRComputerBackupJob`, `Get-VBRBackupCopyJob`, `Get-VBRPluginJob`) carry an encryption flag? Under what names?
10. v12 (best effort): do the same members exist on a 12.3 server?
11. What is `Options.EpEncryptionEnabled` on a repository?

Once answered: add a per-row `IsEncrypted` (or key id) column from the storage, plus a per-backup roll-up (`None` / `Partial` / `All`) in the offline scripts. Record the facts in `docs/vbr-sdk-notes.md` with the build.

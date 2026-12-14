# Where VBR Exposes Scale-Out Repository Tier Settings

Research for issue #8. **Everything here is a candidate.** Nothing is confirmed until a lab run of the probe snippets below (labs: VBR 13.1.0.411 and 13.1.2.57). Each candidate names its source and a confidence level:

- **High:** documented by Veeam *and* read by vHC.
- **Medium:** one of those two sources.
- **Low / inferred:** neither source; the name is a guess from a cmdlet parameter or a sibling property.

Sources:

- Veeam PowerShell Reference v13 (helpcenter.veeam.com/docs/vbr/powershell/, page build 13.1.1.18 to 13.2.0.193).
- Veeam User Guide v13.
- v12 archive of the Set- cmdlet page (12.3.2.4854).
- VeeamHub veeam-healthcheck (vHC), MIT, read-only. Paths are relative to `vHC/HC_Reporting/Tools/Scripts/HealthCheck/VBR/vHC-VbrConfig/` unless they start with `vHC/`.

## Short Answer

**Most SOBR tier settings are undocumented properties on the `VBRScaleOutBackupRepository` object that `Get-VBRBackupRepository -ScaleOut` returns.**

- The v13 type page lists only seven properties: `Id`, `Name`, `Description`, `PolicyType`, `Extent`, `UsePerVMBackupFiles` and `PerformFullWhenExtentOffline`.
- vHC reads about twenty more straight off the same object (`Public/Get-VhcRepository.ps1:75-85`). They include:
  - `EnableCapacityTier`, `CapacityTierCopyPolicyEnabled`, `CapacityTierMovePolicyEnabled` and `OperationalRestorePeriod`
  - `ArchiveTierEnabled`, `ArchivePeriod` and `CapacityExtent` / `ArchiveExtent`
  - `CostOptimizedArchiveEnabled` and `ArchiveFullBackupModeEnabled`
- The `Set-VBRScaleOutBackupRepository` parameters back these names up. A parameter name doesn't prove a property name, though.

**Immutability lives on the repository behind each extent,** not on the SOBR:

| Tier | Where | Properties |
|---|---|---|
| Capacity | `(Get-VBRCapacityExtent).Repository` | `BackupImmutabilityEnabled`, `ImmutabilityPeriod`, `ImmutabilityMode` (v13+) |
| Archive | `(Get-VBRArchiveExtent).Repository` | `BackupImmutabilityEnabled`, plus `ImmutabilityMode` / `ImmutabilityPeriod` from 13.1 |
| Performance | `$extent.Repository.GetImmutabilitySettings()` | Only `IsEnabled` is known. The period's property name has no source. |

**Extent and repository types are mostly collected already** (`scripts/Get-VBRBackupInventory.ps1:179-215`).

## Where the Collector Stands Today

The repository-map region (`Get-VBRBackupInventory.ps1:179-215`) already does the following:

- Enumerates SOBRs with `Get-VBRBackupRepository -ScaleOut`.
- Reads performance extents from `$sobr.Extent`, capacity extents from `Get-VBRCapacityExtent -Repository $sobr` and archive extents from `Get-VBRArchiveExtent -Repository $sobr`.
- Writes each extent's `Repository.Type`, or `Repository.ArchiveType` for archive extents.
- Keeps `$capacityExtentsBySobr` and `$archiveExtentsBySobr` (SOBR Id to extents), which the probe snippets below reuse.

It doesn't keep the SOBR objects themselves, so the snippets query them again.

## 1. Capacity and Archive Extents

| Candidate | Type / values | Source | Confidence |
|---|---|---|---|
| `Get-VBRCapacityExtent -Repository $sobr` | `VBRCapacityExtent[]`, with `ParentId`, `Repository` (`VBRObjectStorageRepository`) and `Status` | [VBRCapacityExtent](https://helpcenter.veeam.com/docs/vbr/powershell/vbrcapacityextent.html); collector line 196; `Public/Get-VhcCapacityTier.ps1:18` | High (in use) |
| `VBRCapacityExtent.Status` | `VBRCapacityExtentStatus` flags: 0 Normal, 1 Pending, 2 Maintenance, 4 Evacuating, 8 Sealed, 16 ResyncRequired, 32 TenantEvacuating | [enums](https://helpcenter.veeam.com/docs/vbr/powershell/enums.html#VBRCapacityExtentStatus) | High (documented) |
| `Get-VBRArchiveExtent -Repository $sobr` | `VBRArchiveExtent`, with `ParentId`, `Repository` (`VBRArchiveObjectStorageRepository`) and `Status` | [VBRArchiveExtent](https://helpcenter.veeam.com/docs/vbr/powershell/vbrarchiveextent.html); collector line 205; `Public/Get-VhcArchiveTier.ps1:16` | High (in use) |
| `$sobr.EnableCapacityTier` | bool | `Public/Get-VhcRepository.ps1:78`; Set- param `EnableCapacityTier` | Medium |
| `$sobr.CapacityExtent` | Probably an object or collection. vHC writes it to CSV, which suggests it renders as a name or type string. | `Public/Get-VhcRepository.ps1:80` | Medium |
| `$sobr.ArchiveTierEnabled` | bool | `Public/Get-VhcRepository.ps1:81` | Medium |
| `$sobr.ArchiveExtent` | Unknown. vHC falls back to it as the archive extent's *name* (`vHC/HC_Reporting/Functions/Reporting/Html/CDataFormer.cs:1516`). | `Public/Get-VhcRepository.ps1:82` | Medium |

There can be more than one capacity extent: `Set-VBRScaleOutBackupRepository -ObjectStorageRepository` takes `VBRObjectStorageRepository[]`. An archive extent is singular: `-ArchiveObjectStorageRepository` takes one object.

**v12:** the cmdlets and these SOBR property names exist (vHC reads them on v12 and v13). Sealed and maintenance mode for capacity extents are documented in v13. Their v12 status wasn't checked.

**Probe snippet:**

```powershell
# --- SOBR tier settings (issue #8). Paste inside #region Probe dump. ---
# Raw SOBR objects, plus a presence check per candidate name. A missing property and a
# null value look the same under Select-Object, and that difference matters on v12.
$sobrTierNames = @(
    'PolicyType', 'EnableCapacityTier', 'CapacityExtent', 'CapacityTierCopyPolicyEnabled',
    'CapacityTierMovePolicyEnabled', 'OperationalRestorePeriod', 'OverridePolicyEnabled',
    'OverrideSpaceThreshold', 'OffloadWindowOptions', 'EncryptionEnabled',
    'PluginBackupsOffloadEnabled', 'CopyAllPluginBackupsEnabled', 'CopyAllMachineBackupsEnabled',
    'ArchiveTierEnabled', 'ArchiveExtent', 'ArchivePeriod', 'CostOptimizedArchiveEnabled',
    'ArchiveFullBackupModeEnabled', 'ArchiveTierEncryptionEnabled',
    'ArchiveTierCopyPolicyEnabled', 'ArchiveTierMovePolicyEnabled'   # last two: inferred names
)
foreach ($sobr in @(Get-Safe { Get-VBRBackupRepository -ScaleOut -WarningAction SilentlyContinue })) {
    if ($null -eq $sobr) { continue }
    [void]$probe.AppendLine("==== SOBR '$($sobr.Name)' ($($sobr.GetType().FullName))")
    [void]$probe.AppendLine(($sobr | Format-List * | Out-String -Width 250))
    foreach ($n in $sobrTierNames) {
        $p = $sobr.PSObject.Properties[$n]
        if ($null -eq $p) { [void]$probe.AppendLine("  [absent] $n"); continue }
        $v = Get-Safe { $p.Value }
        $t = if ($null -ne $v) { $v.GetType().FullName } else { 'null' }
        [void]$probe.AppendLine(("  [present] {0} = {1}  ({2})" -f $n, $v, $t))
    }
    # Every property whose name mentions a tier, archive, offload or immutability, so names
    # neither source knows still show up.
    $extra = @($sobr.PSObject.Properties | Where-Object { $_.Name -match 'Archive|Capacity|Offload|Immut|Tier|Period|Window' } | ForEach-Object { $_.Name })
    [void]$probe.AppendLine('  Tier-related property names: ' + ($extra -join ', '))
    # Nested objects only show their type name under Format-List *, so expand them.
    foreach ($n in 'CapacityExtent', 'ArchiveExtent', 'OffloadWindowOptions') {
        $nested = Get-Safe { $sobr.$n }
        if ($null -ne $nested) {
            [void]$probe.AppendLine("  -- $n")
            [void]$probe.AppendLine((@($nested) | Format-List * | Out-String -Width 250))
        }
    }
}
```

## 2. Move and Copy Policy, and the Operational Restore Window

### Capacity Tier

| Candidate | Type / values | Source | Confidence |
|---|---|---|---|
| `$sobr.CapacityTierCopyPolicyEnabled` | bool. Copies new backups to object storage as soon as they're created. | `Public/Get-VhcRepository.ps1:81`; Set- param `EnableCapacityTierCopyPolicy` | Medium |
| `$sobr.CapacityTierMovePolicyEnabled` | bool. Moves inactive chains once they're older than the operational restore window. | `Public/Get-VhcRepository.ps1:81`; Set- param `EnableCapacityTierMovePolicy` | Medium |
| `$sobr.OperationalRestorePeriod` | Int32, days. 0 moves everything as soon as it's inactive. Only meaningful when the move policy is on. | `Public/Get-VhcRepository.ps1:79`; vHC maps it to `MovePeriodDays` (`vHC/.../CDataFormer.cs:1459`); Set- param `OperationalRestorePeriod` | Medium-high |
| `$sobr.OverridePolicyEnabled`, `$sobr.OverrideSpaceThreshold` | bool; Int32 percent. Moves early when the performance tier is full. | `Public/Get-VhcRepository.ps1:79`; Set- params of the same names | Medium |
| `$sobr.OffloadWindowOptions` | `VBRBackupWindowOptions` | `Public/Get-VhcRepository.ps1:80`; Set- param | Medium |
| `$sobr.CopyAllMachineBackupsEnabled`, `$sobr.CopyAllPluginBackupsEnabled`, `$sobr.PluginBackupsOffloadEnabled` | bool. Controls copy-policy scope and plug-in offload. | `Public/Get-VhcRepository.ps1:83-84`; Set- params `EnableCopyAll*` and `EnablePluginBackupOffload` | Medium |

vHC forces the copy and move flags to False when `EnableCapacityTier` is False (`vHC/HC_Reporting/Functions/Reporting/DataTypes/CDataTypesParser.cs:199-203`). The flags can stay True on a SOBR whose capacity tier is disabled, so **gate them on `EnableCapacityTier`**.

### Archive Tier

According to the [v13 User Guide, Archive Tier Policies](https://helpcenter.veeam.com/docs/vbr/userguide/archive_tier_policies.html):

- The archive tier now has its own copy policy, move policy, or both.
- The copy policy works only from the performance tier directly. With a capacity tier, only the move policy is available.

[Updated Cmdlets v13.1](https://helpcenter.veeam.com/docs/vbr/powershell/updated_cmdlets_v13.1.html) adds `EnableArchiveTierCopyPolicy` and `EnableArchiveTierMovePolicy` to `Add-`/`Set-VBRScaleOutBackupRepository`. **So archive copy and move are new in 13.1.** The v12 (12.3.2) Set- syntax has neither parameter.

| Candidate | Type / values | Source | Confidence |
|---|---|---|---|
| `$sobr.ArchiveTierCopyPolicyEnabled` | bool | **Inferred** from the 13.1 Set- param and the capacity-tier naming pattern. vHC doesn't read it. | Low |
| `$sobr.ArchiveTierMovePolicyEnabled` | bool | **Inferred**, as above | Low |

The section 1 snippet checks both names and lists every property matching `Archive|Tier`, so the lab run will find the real names if these guesses are wrong.

**v12:** expect the capacity-tier names above to be present. The archive copy/move properties should be absent (there was no archive copy policy before 13.1). Treat archive as move-only on v12.

## 3. Archive Window (Archive GFS Older Than N Days)

| Candidate | Type / values | Source | Confidence |
|---|---|---|---|
| `$sobr.ArchivePeriod` | Int32, days | `Public/Get-VhcRepository.ps1:82`; vHC maps it to the archive extent's `OffloadPeriod` (`vHC/.../CDataFormer.cs:1546`); Set- param `ArchivePeriod` | Medium for the name; **the meaning is disputed** |

**The sources disagree on what `ArchivePeriod` means:**

- The [v13 Set-VBRScaleOutBackupRepository](https://helpcenter.veeam.com/docs/vbr/powershell/set-vbrscaleoutbackuprepository.html) page calls it "For retention policy. Specifies the number of days to keep backup files on the archive extent", which reads as archive *retention*.
- The [User Guide, Add Archive Tier](https://helpcenter.veeam.com/docs/vbr/userguide/new_archive_tier.html) step has one number, the archive window ("Move GFS full backups older than N days", 0 allowed). Nothing in the GUI sets a separate retention on the archive extent; archived backups keep their GFS retention.
- vHC treats `ArchivePeriod` as the offload window.

The likely reading is that `ArchivePeriod` *is* the archive window and the cmdlet description is loose. It isn't proven. The lab must settle it by setting a known window in the console (for example 37 days) and reading the value back.

Two settings sit next to the window:

| Candidate | Type / values | Source | Confidence |
|---|---|---|---|
| `$sobr.CostOptimizedArchiveEnabled` | bool. Archives only if the remaining retention exceeds the provider's minimum storage period. | `Public/Get-VhcRepository.ps1:82`; Set- param `EnableCostOptimizedArchive` | Medium |
| `$sobr.ArchiveFullBackupModeEnabled` | bool. Stores archived GFS backups as standalone fulls. Matters for sizing. | `Public/Get-VhcRepository.ps1:83`; Set- param `EnableArchiveFullBackupMode` | Medium |

**v12:** `ArchivePeriod`, `CostOptimizedArchiveEnabled` and `ArchiveFullBackupModeEnabled` all appear as Set- params in the 12.3.2 syntax.

The section 1 snippet covers these.

## 4. Immutability on Each Tier, and Its Period

### Capacity Tier: `(Get-VBRCapacityExtent).Repository`

| Candidate | Type / values | Source | Confidence |
|---|---|---|---|
| `.Repository.BackupImmutabilityEnabled` | bool | [VBRAmazonS3Repository](https://helpcenter.veeam.com/docs/vbr/powershell/vbramazons3repository.html) (and the sibling S3 types); `Public/Get-VhcCapacityTier.ps1:27` | High for S3-family types |
| `.Repository.ImmutabilityPeriod` | Int, days | Type pages for VBRAmazonS3Repository and [VBRDataCloudVaultRepository](https://helpcenter.veeam.com/docs/vbr/powershell/vbrdatacloudvaultrepository.html); `Public/Get-VhcCapacityTier.ps1:30` | High |
| `.Repository.ImmutabilityMode` | `VBRRepositoryImmutabilityMode`: `RepositoryRetention` or `BackupRetention` | [enums](https://helpcenter.veeam.com/docs/vbr/powershell/enums.html#VBRRepositoryImmutabilityMode); new `-ImmutabilityMode` param on every object-storage Add-/Set- cmdlet in [Updated Cmdlets v13](https://helpcenter.veeam.com/docs/vbr/powershell/updated_cmdlets_v13.html); `Public/Get-VhcCapacityTier.ps1:31` | Medium-high |
| `.Repository.Type` | `VBRObjectStorageRepositoryType`: AmazonS3, AmazonS3Compatible, AzureBlob, AzureDataBox, GoogleCloudStorage, Wasabi, DataCloudVault, ElevenEleven | [enums](https://helpcenter.veeam.com/docs/vbr/powershell/enums.html#VBRObjectStorageRepositoryType); collector line 199 | High (in use) |

Things to watch for:

- **DataCloudVault doesn't expose `BackupImmutabilityEnabled`.** vHC infers immutability from `ImmutabilityPeriod -gt 0` for that type (`Public/Get-VhcCapacityTier.ps1:7-8, 21-29`). The v13 type page lists only `AzureBlobFolder`, `ImmutabilityPeriod` and `MountServerOptions`, which agrees. vHC compares `Type -eq 6`, so the enum's numeric value for DataCloudVault is 6 by vHC's account. Compare the string name instead.
- **The meaning of the period changes in 13.2.** From 13.2, the capacity-tier lock follows either the job's retention or a minimum period ([Immutability for Capacity Tier](https://helpcenter.veeam.com/docs/vbr/userguide/immutability_capacity_tier.html)), and GFS backups are extended to the GFS expiry plus Block Generation. **The labs are 13.1.x, so the lab run won't show 13.2 behaviour.**
- **Block Generation** adds days to the lock beyond `ImmutabilityPeriod`. No property for it was found. Per-point lock dates already come from `$rp.ImmutableTillUtc` (see `docs/vbr-sdk-notes.md`), which is the better source for actual lock dates. The repository settings give the *policy*.
- Google Cloud repositories got `EnableBackupImmutability`/`ImmutabilityPeriod` parameters only in v13.

**v12:** `BackupImmutabilityEnabled` and `ImmutabilityPeriod` exist. `ImmutabilityMode` should be absent: the parameter arrived in v13.

### Archive Tier: `(Get-VBRArchiveExtent).Repository`

| Candidate | Type / values | Source | Confidence |
|---|---|---|---|
| `.Repository.ArchiveType` | `VBRArchiveObjectStorageRepositoryType`: AzureArchive, AmazonS3Glacier, S3GlacierCompatible | [VBRArchiveObjectStorageRepository](https://helpcenter.veeam.com/docs/vbr/powershell/vbrarchiveobjectstoragerepository.html), [enums](https://helpcenter.veeam.com/docs/vbr/powershell/enums.html#VBRArchiveObjectStorageRepositoryType); collector line 208; `Public/Get-VhcArchiveTier.ps1:21` | High (in use) |
| `.Repository.BackupImmutabilityEnabled` | bool | [VBRS3GlacierCompatibleRepository](https://helpcenter.veeam.com/docs/vbr/powershell/vbrs3glaciercompatiblerepository.html); `Public/Get-VhcArchiveTier.ps1:22`. The [VBRAmazonS3GlacierRepository](https://helpcenter.veeam.com/docs/vbr/powershell/vbramazons3glacierrepository.html) page lists it as `EnableBackupImmutability` instead. | Medium |
| `.Repository.ImmutabilityMode` | `VBRRepositoryImmutabilityMode` | New `-ImmutabilityMode` param on the Glacier, AzureArchive and S3GlacierCompatible Add-/Set- cmdlets in [Updated Cmdlets v13.1](https://helpcenter.veeam.com/docs/vbr/powershell/updated_cmdlets_v13.1.html). Not on any type page, and vHC doesn't read it. | Low-medium (inferred from the param) |
| `.Repository.ImmutabilityPeriod` | Int, days. The *minimum* period. | Same 13.1 changelog | Low-medium (inferred from the param) |

According to the [User Guide, Immutability for Archive Tier](https://helpcenter.veeam.com/docs/vbr/userguide/immutability_archive_tier.html):

- There are two modes. "For the entire duration of their retention policy" locks for the larger of the GFS retention and the minimum period. "Minimum immutability" locks for the minimum period only.
- Only the archive extent's own settings apply. The capacity extent's settings are ignored.

This matches the enum's `BackupRetention` / `RepositoryRetention`, but that mapping is **inferred**.

Open points on the archive tier:

- **Veeam Data Cloud Vault Archive.** The User Guide names it as an archive target, but `VBRArchiveObjectStorageRepositoryType` has no member for it. What `ArchiveType` reports for a Vault Archive extent is an open question.
- **v12 and 13.0:** expect `ImmutabilityMode` and `ImmutabilityPeriod` to be absent on archive repositories. Before 13.1, archive immutability followed the GFS retention, as far as the parameter history shows.

### Performance Tier: `$sobr.Extent[i].Repository`

| Candidate | Type / values | Source | Confidence |
|---|---|---|---|
| `$ext.Repository.GetImmutabilitySettings().IsEnabled` | bool | `Public/Get-VhcRepository.ps1:69-70, 109` | Medium (vHC only) |
| The immutability period | Unknown name | None. vHC reads only `IsEnabled`. | **Gap** |
| `$ext.Repository.Type` | `EDbBackupRepositoryType`-style string (WinLocal, LinuxLocal, LinuxHardened, CifsShare, DDBoost, ...) | Collector line 190 | High (in use) |

`GetImmutabilitySettings()` is a getter method, so calling it is read-only. `tests/Test-ScriptRules.ps1` checks only cmdlets, so it won't flag the call either way.

Two User Guide points apply here:

- The performance tier can also be an object-storage repository, so `Repository` may be an object-storage type with `ImmutabilityPeriod`. Dump the whole object.
- [Immutability for Performance Tier](https://helpcenter.veeam.com/docs/vbr/userguide/immutability_performance_tier.html) caps immutability for GFS files on the performance tier at the operational restore window when archiving is configured. That ties `OperationalRestorePeriod` and `ArchivePeriod` to the performance-tier lock.

**Probe snippet** (covers all three tiers):

```powershell
# --- Tier immutability and extent types (issue #8). Paste inside #region Probe dump. ---
$immutNames = @('Type', 'ArchiveType', 'BackupImmutabilityEnabled', 'EnableBackupImmutability',
                'ImmutabilityPeriod', 'ImmutabilityMode', 'ImmutabilityEnabled')
function Add-ProbePresence {
    param($Object, [string[]]$Names)
    foreach ($n in $Names) {
        $p = $Object.PSObject.Properties[$n]
        if ($null -eq $p) { [void]$probe.AppendLine("  [absent] $n"); continue }
        $v = Get-Safe { $p.Value }
        [void]$probe.AppendLine(("  [present] {0} = {1}" -f $n, $v))
    }
}
foreach ($sobr in @(Get-Safe { Get-VBRBackupRepository -ScaleOut -WarningAction SilentlyContinue })) {
    if ($null -eq $sobr) { continue }
    $sobrId = [string]$sobr.Id
    foreach ($ext in @(Get-Safe { $sobr.Extent })) {
        if ($null -eq $ext) { continue }
        $r = Get-Safe { $ext.Repository }
        [void]$probe.AppendLine("==== Performance extent of '$($sobr.Name)': repository type $(Get-Safe { $r.GetType().FullName })")
        [void]$probe.AppendLine(($ext | Format-List * | Out-String -Width 250))
        Add-ProbePresence $r $immutNames
        # Getter only; dumps every field, so the period's property name shows up.
        $imm = Get-Safe { $r.GetImmutabilitySettings() }
        [void]$probe.AppendLine('  -- GetImmutabilitySettings()')
        [void]$probe.AppendLine(($imm | Format-List * | Out-String -Width 250))
    }
    foreach ($c in @($capacityExtentsBySobr[$sobrId])) {
        if ($null -eq $c) { continue }
        [void]$probe.AppendLine("==== Capacity extent of '$($sobr.Name)': Status=$(Get-Safe { $c.Status }) repository type $(Get-Safe { $c.Repository.GetType().FullName })")
        [void]$probe.AppendLine(($c.Repository | Format-List * | Out-String -Width 250))
        Add-ProbePresence $c.Repository $immutNames
    }
    foreach ($a in @($archiveExtentsBySobr[$sobrId])) {
        if ($null -eq $a) { continue }
        [void]$probe.AppendLine("==== Archive extent of '$($sobr.Name)': Status=$(Get-Safe { $a.Status }) repository type $(Get-Safe { $a.Repository.GetType().FullName })")
        [void]$probe.AppendLine(($a.Repository | Format-List * | Out-String -Width 250))
        Add-ProbePresence $a.Repository $immutNames
    }
}
```

## 5. Extent and Repository Types

The collector already captures these in `Repositories_*.csv`:

| Extent | Type property | Enum | Collector line |
|---|---|---|---|
| Performance | `$ext.Repository.Type` | Backup repository type (string) | 190 |
| Capacity | `$c.Repository.Type` | `VBRObjectStorageRepositoryType` | 199 |
| Archive | `$a.Repository.ArchiveType` | `VBRArchiveObjectStorageRepositoryType` | 208 |

Gaps the probe should fill:

- **The concrete .NET type name** of each extent's `Repository`, for example `VBRAmazonS3CompatibleRepository` or `VBRDataCloudVaultRepository`. It's finer-grained than the enum, and it's what decides which immutability properties exist. The section 4 snippet prints it.
- **`$sobr.PolicyType`:** `VBRScaleOutBackupRepositoryPolicyType`, either `DataLocality` or `Performance` ([type page](https://helpcenter.veeam.com/docs/vbr/powershell/vbrscaleoutbackuprepository.html)). High confidence. Covered by the section 1 snippet.
- **Extent status:** `VBRRepositoryExtentStatus` for performance extents ([VBRRepositoryExtent](https://helpcenter.veeam.com/docs/vbr/powershell/vbrrepositoryextent.html)), plus `VBRCapacityExtentStatus` and `VBRArchiveExtentStatus`. A sealed or maintenance extent changes how sizing should treat it. Printed by the section 4 snippet.
- **v12 and 13.0:** archive `ArchiveType` and capacity `Type` exist on v12, since vHC reads both.

## Applying the Snippets

- Paste both blocks into `#region Probe dump` in `scripts/Get-VBRBackupInventory.ps1`, before `Set-Content -Path $probeTxt`.
- They use only `Get-VBRBackupRepository` (a Get- cmdlet) and getter calls. They need the `$probe`, `Get-Safe`, `$capacityExtentsBySobr` and `$archiveExtentsBySobr` already defined in the collector.
- They're PS 5.1-compatible: no `??`, no `?.`, no ternaries.
- The probe output holds SOBR and repository names, like the existing probe dumps. It stays on the customer side, or in the lab, and never goes in the repo.

## Open Questions for the Lab Run

1. **What does `ArchivePeriod` mean?** Is it the archive window ("move GFS older than N days"), as vHC and the GUI suggest, or archive retention, as the v13 Set- cmdlet description says? Set a distinctive value in the console and read it back.
2. **What are the archive-tier copy and move property names on 13.1?** `ArchiveTierCopyPolicyEnabled` / `ArchiveTierMovePolicyEnabled` are guesses. Check the `Tier-related property names` line in the probe.
3. **What do the copy and move flags read on a SOBR with no capacity tier?** Confirm vHC's rule that they can be True while `EnableCapacityTier` is False.
4. **What is the performance-tier immutability period's property name?** Look in the `GetImmutabilitySettings()` dump on a hardened-repository extent.
5. **Do archive repositories on 13.1 expose `ImmutabilityMode` and `ImmutabilityPeriod`,** and which `ImmutabilityMode` value matches the GUI's "entire duration of their retention policy"?
6. **Does DataCloudVault (capacity) lack `BackupImmutabilityEnabled` on 13.1?** What does a Vault Archive extent report for `ArchiveType` and its .NET type?
7. **What do `CapacityExtent`, `ArchiveExtent` and `OffloadWindowOptions` contain** when expanded?
8. **Which properties are absent on v12?** A v12 lab would confirm the predictions above: no archive copy/move, no `ImmutabilityMode` anywhere, no archive `ImmutabilityPeriod`.
9. **What changes in 13.2?** The capacity-tier immutability semantics change there, beyond the 13.1.x labs. Re-probe once a 13.2 lab exists.

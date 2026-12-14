# Research: Reading the Backup Server's OS and Build

Resolves issue #24. The question: how can the collector, which may run on another machine, read the VBR backup server's OS (Windows, or Linux on the Veeam Software Appliance) and its build from the VBR session only, on VBR 12 and 13? It also lists where the values could go, without deciding.

Research only. Nothing here has been run on a lab server yet. Facts are marked:

- **(doc)**: Veeam PowerShell Reference.
- **(vHC)**: VeeamHub/veeam-healthcheck source, or that project's issue or PR.
- **(TBC)**: still to be checked in our lab.

vHC was read at commit `9e8d57dbbb356b98c5ba2d30b4690991b1eced17` (2026-12-11). Line numbers below refer to that commit. vHC is a reference only: no code is copied from it.

## Summary

| What | Recommended source | Remote-safe | Confidence |
|---|---|---|---|
| Build | `(Get-VBRBackupServerInfo).Build`, and `.PatchLevel` | Yes, VBR session | High on 12 and 13 (doc). The collector already reads `.Build`. |
| OS family and name | The backup server's own `CHost` from `Get-VBRServer`, then `.GetPhysicalHost()`: read `.UnixBasedOsInfo` (Linux) or `.OsType` (Windows) | Yes, VBR session | Medium. Confirmed by vHC on 12.3 (Windows) and 13.1 (appliance). Not yet seen in our lab. |
| Which `CHost` is the backup server | The row whose `Id` is `6745a759-2205-4cd2-b172-8ec8f7e60ef8` | Yes | Medium-low. vHC relies on it. It is not documented, and is TBC on the appliance. |
| OS family fallback | Build major 12 or lower means Windows. The appliance only exists from v13. | Yes | High for the rule itself, but it cannot tell Windows from the appliance on 13. |

## 1. Build

- **`Get-VBRBackupServerInfo` returns `VBRBackupServerInfo`,** with `Name` (string), `Build` (version) and `PatchLevel` (string) (doc). The v12 archive and the v13 page document the same three properties:
  - v13: https://helpcenter.veeam.com/docs/vbr/powershell/vbrbackupserverinfo.html
  - v12: https://helpcenter.veeam.com/archive/backup/120/powershell/vbrbackupserverinfo.html
  - Cmdlet: https://helpcenter.veeam.com/docs/vbr/powershell/get-vbrbackupserverinfo.html
- **The cmdlet asks the connected server,** so it describes the backup server, not the console machine. vHC uses it as its remote path for exactly this reason (see below).
- **The collector already reads `$serverInfo.Build`** (scripts/Get-VBRBackupInventory.ps1, around line 151). Today the value only goes to the log and the probe file.
- **`PatchLevel` is not read yet.** It may help the 13.2 encryption rules (E2, E3) if a patch changes behaviour. What it holds is TBC: probe it.

### How vHC Reads the Build

vHC has two paths. Only one of them is acceptable for us.

- **Local, NOT acceptable for us.** This path reads the registry and a file on the machine vHC runs on:
  - `Get-VhcMajorVersion.ps1:31-39` reads `HKLM:\Software\Veeam\Veeam Backup and Replication\CorePath`, then `Veeam.Backup.Core.dll` `VersionInfo.ProductVersion`. It does this for v10 to 12.
  - `Get-VhcVbrInfo.ps1:79-90` does the same in local mode, and also reads `VersionInfo.Comments` as "fixes".
  - On a remote console, this reports the console's install, not the server's.
- **Session, acceptable.**
  - `Get-VhcMajorVersion.ps1:17-18, 26-28` uses `Get-VBRBackupServerInfo` and treats `Build.Major` as authoritative for v13 and later.
  - `Get-VhcVbrInfo.ps1:69-77` uses `Get-VBRBackupServerInfo` when `-RemoteExecution` is set, and as a fallback at lines 93-97.
- **Not the VBR session, out of scope.** `Get-VhcVbrInfo.ps1:108-117` reads the database vendor from the REST API `GET /api/v1/serverInfo` (port 9419). That needs separate credentials. A comment at lines 64-68 plans to move the build to REST as well.

vHC paths are under `vHC/HC_Reporting/Tools/Scripts/HealthCheck/VBR/vHC-VbrConfig/Public/`.

## 2. OS

### What the Documentation Says

- **No documented cmdlet or type gives the backup server's OS** (doc). `VBRBackupServerInfo` has no OS property.
- **`Get-VBRServer` returns `CHost`** (doc), but the reference does not document the properties of `CHost`.
- **The `-Type` parameter changed between versions** (doc):
  - v12: it is of type `EType`, and its list includes `BackupServer`.
  - v13: it is of type `VBRHostType`, and `BackupServer` is no longer in the parameter list. It is still in the cmdlet's description list.
  - Whether `-Type BackupServer` still works on 13 is TBC.
  - v13: https://helpcenter.veeam.com/docs/vbr/powershell/get-vbrserver.html
  - v12: https://helpcenter.veeam.com/archive/backup/120/powershell/get-vbrserver.html
- **`Get-VBRLocalhost` "returns the local server on which the backup infrastructure is installed"** (doc). The v12 page lists its output object as "None", and the v13 page names no output type.
  - It's documented on both versions, but neither page says what it returns from a remote console, or on the appliance (TBC).
  - It would be the cleanest way to find the backup server's own `CHost`, if the lab shows it returns that.
  - https://helpcenter.veeam.com/docs/vbr/powershell/get-vbrlocalhost.html

### How vHC Reads the OS (Session, Remote-Safe)

All of this runs through the VBR session. None of it reads WMI or the registry. So it describes the backup server even when vHC runs remotely.

- **`Get-VhcServer.ps1:20`** calls `Get-VBRServer` unfiltered. Lines 28-61 build an `OSInfo` column for each host:
  1. If `$_.Info.Info` is set, use it. This is a caption for hosts that were added and inventoried. For a managed Windows server it reads like "Microsoft Windows Server 2022 Standard 64-bit (10.0.20348 build:20348)".
  2. Otherwise take `@($_.GetPhysicalHost())[0]`:
     - If it has a `UnixBasedOsInfo` property whose `.Type` is not `Unknown`, use `"<Type> <DistribVersion>"`.
     - Otherwise, if `.OsType` is not `Other` or `Unknown`, use `.OsType.ToString()`.
     - Otherwise leave it blank.
- **Why the fallback exists** (vHC issue #190, fixed by PR #191, commit `dcb8f1109`, merged 2026-08-19):
  - `Info.Info` is **always blank for the backup server's own host record.** vHC confirmed this on VBR 12.3 (Windows) and VBR 13.1 (Linux appliance).
  - `GetPhysicalHost()` has the data. The issue's table shows these shapes:

| Backup server | `Type` | `Info.Info` | `GetPhysicalHost()` |
|---|---|---|---|
| Windows, VBR 12.3 | `Local` | (blank) | `OsType` = `WinServer2019_1809` |
| Appliance, VBR 13.1 | `Linux` | (blank) | `OsType` = `Linux`, `UnixBasedOsInfo` = Rocky 9.6.0.0 |

- **The backup server's host `Type` differs by OS:** `Local` on Windows, `Linux` on the appliance. So filtering on `Type` cannot find the backup server on both. That fits our earlier finding that `Get-VBRServer -Type Local` returned nothing on 12.3.2.3617.
- **vHC labels the OS family from `Type`.** `CDataTypesParser.cs:982-985` maps `Type` `Local` to "Windows", and passes any other type through.
- **vHC finds the backup server's row by a fixed Id,** not by name or type:
  - `CBackupServerTableHelper.cs:158` selects the row whose `Id` equals `CGlobals.backupServerId`.
  - `CGlobals.cs:48` sets that to `6745a759-2205-4cd2-b172-8ec8f7e60ef8`.
  - `CBackupServerTableHelper.cs:281` then reports that row's `OSInfo` as the backup server's OS version.
  - The C# files are under `vHC/HC_Reporting/Functions/Reporting/` and `vHC/HC_Reporting/Common/`.
  - This implies the backup server's own host record has the same Id on every install. That is undocumented. It's TBC in our lab, on both Windows and the appliance.

### Fit With Our Rules

- **`GetPhysicalHost()` is a method on `CHost`, not a cmdlet,** so the Get-verb check in `tests/Test-ScriptRules.ps1` does not cover it.
  - It reads only, like the `GetBackup()` and `GetStorage()` calls the collector already makes.
  - Wrap it in `Get-Safe`, as vHC wraps it in try/catch.
- **The values are enums and objects,** so stringify them:
  - `OsType` is an enum. On Windows its names look like `WinServer2019_1809`: a product name, not a version string.
  - `UnixBasedOsInfo.Type` and `.DistribVersion` give the distribution and its version.
  - The exact .NET type names are TBC: the probe below dumps them.
- **Ways to identify the backup server's row,** most preferred first. All of them are TBC on both platforms:
  1. `Get-VBRLocalhost`, if it returns that `CHost` from a remote console.
  2. `Get-VBRServer` filtered on `Id -eq '6745a759-2205-4cd2-b172-8ec8f7e60ef8'`.
  3. `Get-VBRServer` filtered on `Name -eq $serverInfo.Name`. This is fragile: the name can be an IP, a short name or an FQDN.

## 3. Probe Snippet for the Next Lab Run

Run it on two servers: a Windows backup server and a Veeam Software Appliance, both on v13. Add a v12 Windows server if one is available. Run it from a remote console as well as on the box, so we see what `Get-VBRLocalhost` returns from a remote console.

The snippet is Get-only, and every read is wrapped in `Get-Safe`. It is written to go in the Probe dump region, after `$probe` is created. It only appends to the probe file and adds no CSV columns.

```powershell
# Backup server host record: OS sources (issue #24). Get-only, each read guarded.
$bsHostId = '6745a759-2205-4cd2-b172-8ec8f7e60ef8'
[void]$probe.AppendLine('==== Get-VBRBackupServerInfo')
[void]$probe.AppendLine(($serverInfo | Format-List * | Out-String -Width 250))
$allHosts = @(Get-Safe { Get-VBRServer -WarningAction SilentlyContinue })
[void]$probe.AppendLine("==== Get-VBRServer (unfiltered): $($allHosts.Count) hosts")
[void]$probe.AppendLine(($allHosts | Select-Object Name, Type, Id, @{ n = 'InfoInfo'; e = { Get-Safe { $_.Info.Info } } } | Format-Table -AutoSize | Out-String -Width 250))
$bsCandidates = [ordered]@{
    'ById'          = Get-Safe { $allHosts | Where-Object { [string]$_.Id -eq $bsHostId } | Select-Object -First 1 }
    'ByName'        = Get-Safe { $allHosts | Where-Object { $_.Name -eq $serverInfo.Name } | Select-Object -First 1 }
    'LocalhostCmd'  = Get-Safe { Get-VBRLocalhost -WarningAction SilentlyContinue }
    'TypeBackupSrv' = Get-Safe { Get-VBRServer -Type BackupServer -WarningAction SilentlyContinue }
}
foreach ($k in $bsCandidates.Keys) {
    $h = @($bsCandidates[$k]) | Select-Object -First 1
    [void]$probe.AppendLine("==== Backup server host [$k]: type $(Get-Safe { $h.GetType().FullName })")
    if ($null -eq $h) { continue }
    [void]$probe.AppendLine(($h | Format-List * | Out-String -Width 250))
    $ph = Get-Safe { @($h.GetPhysicalHost())[0] }
    [void]$probe.AppendLine("-- GetPhysicalHost(): type $(Get-Safe { $ph.GetType().FullName }), OsType type $(Get-Safe { $ph.OsType.GetType().FullName })")
    if ($ph) {
        [void]$probe.AppendLine(($ph | Format-List * | Out-String -Width 250))
        [void]$probe.AppendLine('-- UnixBasedOsInfo')
        [void]$probe.AppendLine((Get-Safe { $ph.UnixBasedOsInfo | Format-List * | Out-String -Width 250 }))
    }
}
```

What to look for in the dump:

- Does `ById` find the backup server on both Windows and the appliance? That tests whether the Id is fixed.
- Do `ById`, `ByName` and `LocalhostCmd` return the same `Id`?
- Does `TypeBackupSrv` return the row, return nothing, or throw (shown as an empty section) on v12 and v13?
- On Windows, `OsType` and any version fields on the physical host. Is there a build number or caption we could use instead of the enum name?
- On the appliance, `UnixBasedOsInfo.Type` and `.DistribVersion`. Does anything mark the host as the Veeam Software Appliance rather than a generic Linux install?
- What `PatchLevel` holds.

The dump will hold the lab server's name. Keep it out of the repo, and record only the shapes in `docs/vbr-sdk-notes.md`.

## 4. Where the Values Could Go (Not Decided)

Options for the grilling ticket. Each has to respect "columns are a contract": add columns, never remove or rename them, and keep the offline scripts reading old CSVs that lack the new fields.

- **(a) A new one-row file `BackupServer_<server>_<stamp>.csv`.**
  - Columns could be: `VbrServer`, `Build`, `PatchLevel`, `HostType` (`Local`/`Linux`), `OsFamily` (Windows/Linux), `OsName`, `OsVersion`, `OsSource` (which property it came from).
  - Pro: one row per run, with no repetition, and room for more server facts later.
  - Con: the offline scripts gain an optional input, and need a "file missing" path for old exports.
- **(b) The same fields as columns on every `RestorePoints` row,** at least `VbrBuild` and `VbrOsFamily`.
  - Pro: one file carries everything, and rows from several servers stay self-describing when combined.
  - Con: the same value repeated on every row, and the file gets wider.
- **(c) Probe and log only,** as the build is today.
  - Pro: no contract change.
  - Con: the Vault rules (F4, J1, E2, E3) can't use it offline. This doesn't meet the need in issue #24.

Whichever option is chosen, `OsFamily` can fall back to the build when the host record can't be read: a build major of 12 or lower means Windows. On 13 it stays blank rather than guessed.

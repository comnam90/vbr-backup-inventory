# vbr-backup-inventory

PowerShell tools that list every backup and restore point on a Veeam Backup & Replication (VBR) server, then analyse the export offline. They answer questions such as:

- What restore points exist, on which repository, and on which tier (performance, capacity or archive)?
- Which backups still belong to a job, and which are imported or orphaned?
- Which restore points on one repository also exist on another, for example before retiring a repository whose archive tier can't be migrated?
- What source size, daily change rate, data reduction and retention should go into a storage calculator, for example when sizing Veeam Data Cloud Vault?

There are three scripts:

| Script | Runs on | What it does |
|---|---|---|
| [`Get-VBRRestorePointInventory.ps1`](scripts/Get-VBRRestorePointInventory.ps1) | The VBR server | Collects. Read-only; writes CSV files. |
| [`Compare-VBRRestorePointInventory.ps1`](scripts/Compare-VBRRestorePointInventory.ps1) | Anywhere with PowerShell | Compares restore points on two repositories. |
| [`Measure-VBRSizingInput.ps1`](scripts/Measure-VBRSizingInput.ps1) | Anywhere with PowerShell | Works out storage calculator inputs per job. |

Only the collector needs VBR. The other two work on its CSV files.

## Collecting (on the VBR server)

**Requirements:**
- Windows PowerShell 5.1 or PowerShell 7.
- The `Veeam.Backup.PowerShell` module, which is installed with the VBR console.
- An account that can read the VBR configuration.

**To collect:**

1. Copy `Get-VBRRestorePointInventory.ps1` to the VBR server.
2. Run it from a PowerShell prompt:

   ```powershell
   .\Get-VBRRestorePointInventory.ps1
   ```

   By default it connects to the local VBR server and writes to `C:\temp\VbrRestorePointInventory`. Options:

   ```powershell
   # A different output folder, and only backups whose name matches
   .\Get-VBRRestorePointInventory.ps1 -OutputFolder D:\export -BackupName "SQL*","File*"

   # A remote VBR server
   .\Get-VBRRestorePointInventory.ps1 -Server vbr01 -Credential (Get-Credential)
   ```

3. Zip the output folder and send it back.

**How long it takes:** a few minutes on a small server. It took about 15 minutes for about 16,000 restore points in one real environment.

**What it changes:** nothing on the server. No credentials are written to any output.

**What it writes**, with `<server>` and `<timestamp>` in each file name:

| File | Contents |
|---|---|
| `RestorePoints_*.csv` | One row per restore point: job, workload, repository, tier placement, GFS flags, immutability, health, sizes, dedupe and compression ratios, and the backup's job link (linked, imported or orphaned). |
| `Repositories_*.csv` | Repositories, scale-out repositories and their extents. |
| `Jobs_*.csv` | Every job and whether it's enabled. |
| `ObjectStorageRestorePoints_*.csv` | Capacity and archive tier copies, as VBR reports them separately. |
| `Probe_*.txt` | Raw property dumps of a few sample objects, for checking the export by hand. |
| `Log_*.txt` | Progress and warnings, including any backup that couldn't be read. |

> The output contains server, job, workload and repository names. Treat it as customer data.

## Comparing two repositories

```powershell
.\Compare-VBRRestorePointInventory.ps1 -InventoryPath .\export `
    -SourceRepository "SOBR-Cloud*" -TargetRepository "SOBR-OnPrem*"
```

Each source restore point is given a coverage value:
- **Exact:** the same point is on the target.
- **SameGfsPeriod:** a GFS point of the same period is on the target.
- **SameMonthNonGfs:** only a non-GFS point from the same month is on the target. This doesn't count as covered.
- **None:** nothing on the target.

The script writes detail and summary CSV files, broken down by tier, by workload and by job link. GFS periods are compared in the VBR server's local time. Run `Get-Help .\Compare-VBRRestorePointInventory.ps1 -Full` for the details.

## Working out calculator inputs

```powershell
.\Measure-VBRSizingInput.ps1 -InventoryPath .\export -Repository "SOBR-Primary*"
```

For each job, the script gives:
- source size
- data read by the newest full
- daily change %
- data reduction %
- compression and dedupe factors
- the daily, weekly, monthly and yearly restore points kept per workload

Measure change rate on the primary backup jobs, not on backup copy targets, which keep only a short chain. Point counts are what's on disk today, not the jobs' retention settings.

## Notes

- Behaviour of the VBR PowerShell objects that these scripts rely on, verified against real servers, is recorded in [docs/vbr-sdk-notes.md](docs/vbr-sdk-notes.md).
- Not affiliated with or supported by Veeam Software. Use at your own risk.

## License

[MIT](LICENSE)

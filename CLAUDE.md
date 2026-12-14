# CLAUDE.md

Guidance for Claude Code when working in this repository.

## What This Is

These are standalone PowerShell scripts that inventory every backup and restore point on a Veeam Backup & Replication (VBR) server, then analyse the export offline. They're used to:
- size Veeam Data Cloud Vault and other storage
- plan migrations between repositories
- find out which restore points exist where

See [README.md](README.md) for usage.

| Script | Where it runs | Role |
|---|---|---|
| `scripts/Get-VBRBackupInventory.ps1` | Any Windows machine with the VBR console. Usually it runs in a PowerShell session opened from the console (**Console > PowerShell**), which is already connected to the VBR server. That may be remote, and it **must** be remote for the Veeam Software Appliance. | Collector. **Read-only.** Writes CSV files. |
| `scripts/Compare-VBRBackupInventory.ps1` | Offline | Compares two repositories from the collector CSVs. |
| `scripts/Measure-VBRSizingInput.ps1` | Offline | Storage calculator inputs per job, from the collector CSVs. |

## Hard Rules

- **The collector must stay read-only.** Never call a cmdlet or method that changes VBR state. Use only `Get-*` cmdlets and property or method reads.
- **The collector must be one self-contained file.** Customers copy one `.ps1` to the VBR server, or to a machine with the console, and run it, sometimes by pasting it in as a function. So:
  - no dot-sourcing, modules or helper files
  - no `$script:` scope; keep shared state in a hashtable changed in place
- **Don't assume the collector runs on the VBR server.** It mustn't read the local registry or file system, or use `$env:COMPUTERNAME`, to describe the VBR server. Use what the VBR session reports. `$env:COMPUTERNAME` is only a last resort for naming the output files. It also has to reuse an existing session (`Get-VBRServerSession`) before calling `Connect-VBRServer`.
- **It must run on Windows PowerShell 5.1 (VBR 12) and PowerShell 7 (VBR 13).** Keep the scripts **pure ASCII**: 5.1 reads a UTF-8 file without a BOM as ANSI, which corrupts non-ASCII characters such as em dashes and × signs.
- **One bad object mustn't stop the collection.** Wrap property reads in `Get-Safe { }` and log a warning per skipped backup or point. A customer run that throws halfway through means another round trip.
- **Never commit customer data.** That includes collector output, customer or server names, and figures from a real environment. Test fixtures must come from a lab, or be synthetic. `.gitignore` blocks output files, but check the diff too.
- **Columns are a contract.** The offline scripts read old CSVs as well as new ones:
  - Add new columns. Don't rename or remove existing ones.
  - The analysis scripts must tolerate a missing column, by checking `$row.PSObject.Properties['Name']`.
  - Say in a column's comment what it means and how it was verified.

## Verified VBR Behaviour

[docs/vbr-sdk-notes.md](docs/vbr-sdk-notes.md) records how the VBR PowerShell objects actually behave, checked on real servers. **Read it before changing matching or sizing logic, and don't re-derive these facts.** The main ones:
- Match copies on `ObjectId` + `CreationTimeUtc`; `OriginalOibId` is only a hint. Never match on Full/Increment.
- Match workloads on `ObjectId`, never on name.
- Bucket GFS periods in the VBR server's local time.
- `Stats.BackupSize` is per backup *file*, so add sizes up once per `StorageId`.
- `Get-VBRRestorePoint -Backup X` can return other backups' points, so label each point from its own `BackupId`.

When a new fact is verified in a lab or on a customer server, add it to that file, with the VBR build. Anything not checked gets (TBC) or (inferred).

## Working on the Scripts

- **There's no VBR server here (macOS).** The offline scripts can be run with `pwsh` against lab CSVs. The collector can only be syntax-checked locally:

  ```bash
  pwsh -NoProfile -Command '$null = [System.Management.Automation.Language.Parser]::ParseFile("scripts/Get-VBRBackupInventory.ps1", [ref]$null, [ref]$e); $e'
  ```

  Collector changes need a run on a lab VBR server before they're called done. Say which build they were tested on.
- **To test a new SDK property:** read it into the `Probe_*.txt` dump first, have it run in a lab, then build a column on it once you know what it returns.
- **On macOS use `Sort-Object`, not `sort`.** It's an alias only on Windows.
- **In `pwsh -File`, array arguments arrive as one string,** so use `pwsh -Command` when passing `-BackupName a,b`.
- **Help:** keep each script's comment-based help (`.SYNOPSIS`, `.DESCRIPTION`, `.PARAMETER`, `.EXAMPLE`) up to date with its behaviour and its output files.

## Commits

- Use Conventional Commits (`feat:`, `fix:`, `docs:`, `refactor:`, `test:`, `chore:`).
- Make one commit per logical change.

## Agent skills

### Issue tracker

Issues live in GitHub Issues for comnam90/vbr-backup-inventory, via the `gh` CLI. See `docs/agents/issue-tracker.md`.

### Triage labels

Default vocabulary: `needs-triage`, `needs-info`, `ready-for-agent`, `ready-for-human`, `wontfix`. See `docs/agents/triage-labels.md`.

### Domain docs

Single-context: `GLOSSARY.md` and `docs/adr/` at the repo root, both created when first needed. See `docs/agents/domain.md`.

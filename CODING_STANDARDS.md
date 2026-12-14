# Coding Standards

Rules for reviewing a diff to `scripts/`. They need judgement, so no check enforces them. The mechanical hard rules (ASCII, parse on 5.1 and 7, Get-only VBR cmdlets, no write-named methods, probe dumps only through `Format-ProbeDump`, a self-contained collector) are enforced by `tests/Test-ScriptRules.ps1` in CI.

## Collector (`Get-VBRBackupInventory.ps1`)

- **Read-only goes beyond what the check sees.** The check catches write-named methods (`Set...`, `Update...`, `Delete...`) but not a write hidden behind a read-sounding name, a bare `.Add()`, `.Clear()`, `.Remove()` or `.CopyTo()` on an SDK object, or setting a property on an SDK object. Flag those, and any non-VBR cmdlet that writes anywhere other than the output folder.
- **One bad object mustn't stop the collection.** Every SDK property read goes through `Get-Safe { }`, and each skipped backup or point logs a warning. A customer run that throws halfway through means another round trip.
- **Describe the VBR server from the session, not the local machine.** No local registry or file system reads, and no `$env:COMPUTERNAME`, except as a last resort for output file names. `Get-VBRServerSession` is reused before `Connect-VBRServer`.

## Columns are a contract

The offline scripts read old CSVs as well as new ones.

- New columns are added. Existing ones are never renamed or removed.
- The analysis scripts tolerate a missing column by checking `$row.PSObject.Properties['Name']`.
- Each new column has a comment saying what it means and how it was verified.

## Matching and sizing

Any change to matching or sizing logic is consistent with [docs/vbr-sdk-notes.md](docs/vbr-sdk-notes.md). A new fact is added there with its VBR build, or marked (TBC) or (inferred).

## Help

Each script's comment-based help (`.SYNOPSIS`, `.DESCRIPTION`, `.PARAMETER`, `.EXAMPLE`) matches its behaviour and its output files after the change.

## Customer data

The diff has no collector output, customer or server names, or figures from a real environment. Test fixtures come from a lab or are synthetic.

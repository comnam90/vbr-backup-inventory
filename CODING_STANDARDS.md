# Coding Standards

Rules for reviewing a diff to `scripts/`, `tools/` and `tests/`. They need judgement, so no check enforces them. The mechanical hard rules (ASCII, parse on 5.1 and 7, no array assigned through a bare `if` or `switch`, Get-only VBR cmdlets, no write-named methods, probe dumps only through `Format-ProbeDump`, each after its own heading, a self-contained collector) are enforced by `tests/Test-ScriptRules.ps1` in CI.

## Every script

- **What may be one item is counted inside `@()`.** On Windows PowerShell 5.1 a lone `[pscustomobject]` (one `Import-Csv` row, one `Select-Object` result) has no `.Count`, so a pipeline or lookup that can return one item is wrapped in `@()` before it is counted or indexed. Nothing here runs 5.1 before CI does.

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

- **An SDK fact names the full path it was read from.** `CNasBackupTermExtentInfo.Info.DataSize`, not "the extent's `DataSize`": the same name can sit on an object and on its `Info` and read differently (#53: empty on the extent, set on its `Info`). The collector, the mock and the notes use that path, the one the probe dump's heading shows.

- **A filter names the lab build where its excluded case was seen.** A condition that leaves objects out (a property check, a type list) cites the run that showed such an object. Without one it is marked (inferred) and uses the weakest check that does the job, such as "the Id names a listed job" rather than a flag no lab has shown. A guard that only a reviewer reasoned about can drop real rows (`IsChildWorkerJob` dropped an agent policy's join on 13.1.2.57).

## Tests

- **A fix's test fails before the fix.** A new assertion that passes on the old code proves nothing; the mock then needs the case that made the bug real.
- **A check fires in its test.** A check, comparison or report gets a test where it finds something, not only one where it stays quiet: comparing a run with itself passes whether or not a switch works.
- **The collector is tested both ways it starts** when the change depends on how it was started: as a file, and pasted in as a function.
- **A mock returns what the lab returns,** as `docs/vbr-sdk-notes.md` records it: mock data that contradicts a note there is a bug (#100: the mock linked object storage points to their backup by `BackupId`, which the notes said doesn't resolve). Mock data for SDK behaviour no note covers says `unverified` in a comment. Include values that look wrong (False where VBR can't read the setting, capacity equal to used space). A mock that returns empty where VBR returns a wrong value hides the bug the code guards against.

## Help

Each script's comment-based help (`.SYNOPSIS`, `.DESCRIPTION`, `.PARAMETER`, `.EXAMPLE`) matches its behaviour and its output files after the change.

## Customer data

The diff, the commit messages and the PR text have no collector output, customer, server, job or repository names, or figures from a real environment. `tools/Test-NoLabNames.ps1` catches the names it can read from `lab-runs/`; judge the rest, such as a figure or a name the runs don't hold. Test fixtures come from a lab or are synthetic.

# Probe Sections

`Probe_*.txt` holds two kinds of dump:

- An **investigation** is a probe section (`Invoke-ProbeSection`) that asks VBR a question no column answers yet. It is temporary: once a lab run has answered it and the columns are built, it goes.
- A **diagnostic sample** is a small, permanent raw dump of the objects behind an output file's rows, such as the per-type backup samples and `NAS samples`. A customer run whose rows look wrong can then be read without a second run.

## Adding a section or sample

1. Dump objects through `Format-ProbeDump`, each after its own `-- <path>` heading (the rules check enforces both). The heading names the full SDK path, `CNasBackup.Info`, not "the backup's info".
2. Have it run in a lab, then read the new dump in the run (`tools/Read-ProbeRun.ps1 -Section '<header regex>'`) for properties that hold key material or identifiers the exclusion list in `Format-ProbeDump` misses. Customers send us this file. `Salt` on `CNasBackup` was found this way (13.2.0.193). Add any such property to the list, with a mock that carries it so the test fails without the exclusion.
3. If it is a new probe section, add its name to `$expectedProbeSections` in `tests/mock/asserts/Log.ps1`. That list pins the sections the default mock run runs, and the mock tests fail until it matches.

Done when the lab run's dump has been read whole and the exclusion list covers everything in it that shouldn't leave the customer.

## Removing a section

1. **Keep a diagnostic sample.** List the objects the section dumped raw. For each, find the sample that still dumps it once the section goes. Where none does, add one first (as above). #57 removed the NAS investigation and left NAS rows with no raw dump until the `NAS samples` were added.
2. **Find what reads it.** Search `tools/` and `tests/` for the section's header and its line shapes. `tools/Test-ProbeRunJoins.ps1` found job-less NAS backups only through the NAS section's Ids until #57.
3. **Compare the tools' counts, not only their failures.** Run `tools/Test-ProbeRunJoins.ps1` on the newest lab zip and on mock output (`tests/Test-Collector.ps1 -Scenario <name> -KeepOutput`), with and without the section, and diff the outputs. A tool that loses its input reports fewer rows checked, not a miss: without the NAS section, the joins tool found 3 of 7 NAS backups and still reported 0 misses.
4. **Keep old zips readable.** Where a tool still checks the section on older runs, freeze a few synthetic lines of it under `tests/mock/data/` (as `NasProbeSection.txt`) and test the tool on a copy of the output carrying them. Make sure the sample that remains shares no line shape with them, or the tool reads it as the old section.
5. Record in `docs/vbr-sdk-notes.md` which run let the section go, by its VBR build.
6. Remove the section's name from `$expectedProbeSections` in `tests/mock/asserts/Log.ps1`. That list pins the sections the default mock run runs, and the mock tests fail until it matches.

Done when every object the section dumped has a sample, and each tool's counts match with and without the section.

# Adding an Output File

A new CSV from the collector touches more places than the code that writes it. Each one below fails quietly if missed: the file is written but nothing reads it, tests it or documents it.

- **Collector:** give it a path in `$outFiles`, next to the others in `Set-OutputNames`, so the name follows the server name and the run's timestamp.
- **Mock run reader:** add it to the `$files` list in `Get-MockRun` (`tests/mock/Assert.ps1`). Without that, a scenario's asserts can't see the file.
- **Joins:** add its keys to `tools/Test-ProbeRunJoins.ps1`, so a lab run checks that every row links to a backup, repository or job that exists.
- **Rerun diffs:** `tools/Compare-ProbeRun.ps1` pairs rows across two runs on the first entry of `$keyColumns` the file has. If that entry repeats across the new file's rows, give the file a key that names one row (as `ShareBackupId` + `RepositoryId` for `NasStorage`). Otherwise rows pair in file order, and two runs that list them in a different order show false differences.
- **Old exports:** the old-format check in `tests/Test-Collector.ps1` compares only files that exist in `tests/fixtures/old-format`. A new file has no old version, so the offline scripts must cope with it missing. Test that by running them on the fixture.
- **Offline checks run on the `default` scenario only** (`$runOffline`). A file that only a scenario such as `NasBackups` writes gets no offline coverage unless that block also runs on that scenario's output.
- **README:** add a row to the output-file table and a column table in the column reference.

New columns on an existing file follow the same contract: add them at the end and keep the existing ones.

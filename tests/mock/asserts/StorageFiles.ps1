# StorageFiles_*.csv: not written by the collector yet (spec #27). Its ticket adds the header and row
# assertions here; until then, check the file is absent so its arrival is noticed.
# Runs inside tests/Test-Collector.ps1 with $run (Get-MockRun) and $ids (MockIds.ps1).

Assert-Equal $null $run.Files.StorageFiles 'StorageFiles_*.csv not written yet'

# NasStorage_*.csv (#54) on a server with no NAS backups (the default world): the file is written
# with its header and no rows. Runs inside tests/Test-Collector.ps1 with $run.
Assert-HeaderStartsWith $run.Files.NasStorage @('VbrServer', 'BackupId', 'ShareBackupId', 'ShareName', 'RepositoryName', 'RepositoryId', 'Role', 'Bytes', 'ExtentDataSizeBytes') 'NasStorage with no NAS backups'
Assert-Equal 0 $run.NasStorage.Count 'NasStorage has no rows with no NAS backups'

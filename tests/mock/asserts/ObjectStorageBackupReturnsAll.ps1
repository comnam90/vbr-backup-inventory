# An object storage backup whose -Backup read returns other backups' points, next to reads that
# return their own (scenario ObjectStorage-BackupReturnsAll). The over-inclusive read is set aside,
# and every point keeps its own backup's SOBR.
# Runs inside tests/Test-Collector.ps1 with $run and $ids.

Assert-Row (Find-Row $run.ObjectStore 'Id' $ids.OsPointCap) ([ordered]@{ SobrName = 'SOBR-Main'; MatchedRestorePointId = $ids.PointAppFull }) 'source point keeps its own backup'
Assert-Row (Find-Row $run.ObjectStore 'Id' $ids.OsPointOnly) ([ordered]@{ SobrName = 'SOBR-Main'; RepositoryName = 'Cap-Object-01' }) 'object storage only point keeps its own backup'
Assert-Row (Find-Row $run.ObjectStore 'Id' $ids.OsPointCross) ([ordered]@{ SobrName = 'SOBR-Vault'; MatchedRestorePointId = $ids.PointCrossCopy }) 'copy point keeps its own backup'
Assert-True (($run.Log -join "`n") -match "\[WARNING\] Set aside the -Backup read of object storage backup $($ids.BackupObjStoreAll): its points also came back under a backup that returned fewer") 'log names the set-aside read'
Assert-True ($run.Probe -match "Object storage backup $($ids.BackupObjStoreAll): .*-Backup points 4, set aside") 'probe marks the set-aside read'

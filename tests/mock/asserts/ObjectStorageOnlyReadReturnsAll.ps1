# The only readable object storage backup returns every point (scenario
# ObjectStorage-OnlyReadReturnsAll). Nothing overlaps it, but it returned every point while
# other backups are listed, so it is set aside and no point takes its SOBR.
# Runs inside tests/Test-Collector.ps1 with $run and $ids.

Assert-Row (Find-Row $run.ObjectStore 'Id' $ids.OsPointCross) ([ordered]@{ SobrName = ''; MatchedRestorePointId = '' }) 'copy point is not put on SOBR-Main'
Assert-Row (Find-Row $run.ObjectStore 'Id' $ids.OsPointOnly) ([ordered]@{ SobrName = '' }) 'object storage only point takes no SOBR from it'
Assert-True (($run.Log -join "`n") -match "\[WARNING\] Set aside the -Backup read of object storage backup $($ids.BackupObjStoreAll): it returned all 4 points") 'log names the set-aside read'

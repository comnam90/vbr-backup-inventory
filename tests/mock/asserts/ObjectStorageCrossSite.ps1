# ObjectStorageRestorePoints_*.csv when ObjectId + CreationTimeUtc alone can't place a point
# (#100, scenario ObjectStorageCrossSite). Each point takes its SOBR from the object storage
# backup that -Backup returns it under, and its extent from that SOBR's tier.
# Runs inside tests/Test-Collector.ps1 with $run and $ids.

Assert-Equal 4 $run.ObjectStore.Count 'ObjectStorageRestorePoints row count'
# Same ObjectId + time on SOBR-Main and SOBR-Vault, both offloaded: each goes to its own SOBR's row.
Assert-Row (Find-Row $run.ObjectStore 'Id' $ids.OsPointCap) ([ordered]@{
    Tier = 'Capacity'; SobrName = 'SOBR-Main'; RepositoryName = 'Cap-Object-01'; RepositoryId = $ids.CapExtent
    MatchedRestorePointId = $ids.PointAppFull; JobName = 'Job-VM-Daily'
}) 'source point on SOBR-Main'
Assert-Row (Find-Row $run.ObjectStore 'Id' $ids.OsPointCross) ([ordered]@{
    Tier = 'Capacity'; SobrName = 'SOBR-Vault'; RepositoryName = 'Vault-Cap-01'; RepositoryId = $ids.VaultCapExtent
    MatchedRestorePointId = $ids.PointCrossCopy; JobName = (Find-Row $run.Rp 'RestorePointId' $ids.PointCrossCopy).JobName
}) 'its backup copy on SOBR-Vault'
# Held only on object storage: no row to match, but the SOBR and extent still come from its backup.
Assert-Row (Find-Row $run.ObjectStore 'Id' $ids.OsPointOnly) ([ordered]@{
    Tier = 'Capacity'; SobrName = 'SOBR-Main'; RepositoryName = 'Cap-Object-01'; MatchedRestorePointId = ''
}) 'point only on object storage'

# The probe's object storage backup section: per-backup counts add up, no point under two backups.
Assert-True ($run.Probe -match 'Object storage points: 4 unfiltered, 4 under -Backup, 0 under more than one backup, 4 placed by -Backup') 'probe sums the -Backup counts'
Assert-True ($run.Probe -match 'Object storage backup b1000000-0000-0000-0000-000000000a02: RepositoryId a1000000-0000-0000-0000-000000000020 \(SOBR\)') 'probe names the kind of the backup repository'
# The log says why the one unmatched row stayed unmatched.
Assert-True (($run.Log -join "`n") -match '1 capacity/archive tier point left without a MatchedRestorePointId: 1 no RestorePoints row at its ObjectId and time\.') 'log explains the unmatched row'

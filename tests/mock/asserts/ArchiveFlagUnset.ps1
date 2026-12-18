# RestorePoints_*.csv when an archived file doesn't read Frozen (#99, scenario ArchiveFlagUnset):
# the point's archive tier object storage point places it on the archive tier, not the capacity tier.
# Runs inside tests/Test-Collector.ps1 with $run and $ids.

Assert-Row (Find-Row $run.Rp 'RestorePointId' $ids.PointAppYearly) ([ordered]@{
    OnPerformanceTier = 'False'; OnCapacityTier = 'False'; CapacityExtent = $null; OnArchiveTier = 'True'; ArchiveExtent = 'Arch-Glacier-01'
}) 'archived yearly whose file reads External, not Frozen'
# A point on the capacity tier keeps its flags.
Assert-Row (Find-Row $run.Rp 'RestorePointId' $ids.PointAppFull) ([ordered]@{
    OnPerformanceTier = 'True'; OnCapacityTier = 'True'; CapacityExtent = 'Cap-Object-01'; OnArchiveTier = 'False'; ArchiveExtent = $null
}) 'full on performance + capacity unchanged'
Assert-Row (Find-Row $run.ObjectStore 'Id' $ids.OsPointArch) ([ordered]@{
    Tier = 'Archive'; MatchedRestorePointId = $ids.PointAppYearly; SobrName = 'SOBR-Main'
}) 'archive tier point still matched'
# The probe's archive tier sample is picked by the archive tier point, whatever the storage flag
# says, and dumps the shadow storage lookups on the SOBR's archive and capacity extents.
Assert-True ($run.Probe -match "==== Archive tier sample \[Perf\|Cap\|Arch\] = False\|False\|True  \(backup 'Job-VM-Daily'\)") 'probe archive tier sample picked by its archive tier point'
Assert-True ($run.Probe -match "-- CStorage\.FindShadowStorageByOriginalStorageId\(Storage\.Id, archive extent $($ids.ArchExtent)\)") 'probe looks up the shadow on the archive extent'
Assert-True ($run.Probe -match "-- CStorage\.FindShadowStorageByOriginalStorageId\(Storage\.Id, capacity extent $($ids.CapExtent)\)") 'probe looks up the shadow on the capacity extent'
# The log says how many points the archive tier points corrected.
Assert-True (($run.Log -join "`n") -match '1 restore point placed on the archive tier by its archive tier point') 'log counts the corrected point'

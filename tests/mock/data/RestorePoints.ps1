# Mock data: restore points and their storage files (RestorePoints_*.csv and
# ObjectStorageRestorePoints_*.csv). Each point has its own storage, with the same Id suffix
# (point d1...0002 -> storage e1...0002). Sizes in bytes; ratios are percentages.

function Get-MockStorageId { param([string]$PointId) 'e1' + $PointId.Substring(2) }

$GB = [int64]1073741824

# vm-app-01 (child of Job-VM-Daily on SOBR-Main): yearly full now only on the archive tier,
# a full on performance + capacity (shadow copy), and two increments.
$null = New-MockStorage -Id (Get-MockStorageId $ids.PointAppYearly) -BackupId $ids.BackupVmApp -CreationUtc '2026-01-01T22:05:00Z' `
    -FilePath 'vm-app-01D2026-01-01T220000_A1B2.vbk' -Internal $false -Frozen $true -GfsPeriod 'Yearly' `
    -BackupSize (20 * $GB) -DataSize (50 * $GB) -DedupRatio 50 -CompressRatio 80
$null = New-MockPoint -Id $ids.PointAppYearly -BackupId $ids.BackupVmApp -StorageId (Get-MockStorageId $ids.PointAppYearly) `
    -Name 'vm-app-01' -ObjectId $ids.WlApp -CreationUtc '2026-01-01T22:00:00Z' -Type 'Full' -ApproxSize (100 * $GB)

$null = New-MockStorage -Id (Get-MockStorageId $ids.PointAppFull) -BackupId $ids.BackupVmApp -CreationUtc '2026-11-01T22:05:00Z' `
    -FilePath 'vm-app-01D2026-11-01T220000_C3D4.vbk' -Internal $true -GfsPeriod 'None' `
    -BackupSize (21 * $GB) -DataSize (52 * $GB) -DedupRatio 50 -CompressRatio 80 -ShadowOn $ids.CapExtent -ShadowId $ids.StorageShadow
$null = New-MockPoint -Id $ids.PointAppFull -BackupId $ids.BackupVmApp -StorageId (Get-MockStorageId $ids.PointAppFull) `
    -Name 'vm-app-01' -ObjectId $ids.WlApp -CreationUtc '2026-11-01T22:00:00Z' -Type 'Full' -ApproxSize (100 * $GB)

$null = New-MockStorage -Id (Get-MockStorageId $ids.PointAppInc1) -BackupId $ids.BackupVmApp -CreationUtc '2026-11-02T22:05:00Z' `
    -FilePath 'vm-app-01D2026-11-02T220000_E5F6.vib' -BackupSize (2 * $GB) -DataSize (5 * $GB) -DedupRatio 90 -CompressRatio 50
$null = New-MockPoint -Id $ids.PointAppInc1 -BackupId $ids.BackupVmApp -StorageId (Get-MockStorageId $ids.PointAppInc1) `
    -Name 'vm-app-01' -ObjectId $ids.WlApp -CreationUtc '2026-11-02T22:00:00Z' -ApproxSize (100 * $GB)

$null = New-MockStorage -Id (Get-MockStorageId $ids.PointAppInc2) -BackupId $ids.BackupVmApp -CreationUtc '2026-11-03T22:05:00Z' `
    -FilePath 'vm-app-01D2026-11-03T220000_A7B8.vib' -BackupSize (2 * $GB) -DataSize (4 * $GB) -DedupRatio 90 -CompressRatio 50
$null = New-MockPoint -Id $ids.PointAppInc2 -BackupId $ids.BackupVmApp -StorageId (Get-MockStorageId $ids.PointAppInc2) `
    -Name 'vm-app-01' -ObjectId $ids.WlApp -CreationUtc '2026-11-03T22:00:00Z' -ApproxSize (100 * $GB)

# vm-db-01 (child of Job-VM-Daily): a full and an increment on the performance tier, both
# encrypted (vm-app-01 is not, so the parent rolls up Partial; ticket #38).
$null = New-MockStorage -Id (Get-MockStorageId $ids.PointDbFull) -BackupId $ids.BackupVmDb -CreationUtc '2026-11-01T22:10:00Z' `
    -FilePath 'vm-db-01D2026-11-01T220000_C9D0.vbk' -BackupSize (30 * $GB) -DataSize (60 * $GB) -DedupRatio 70 -CompressRatio 70 -IsEncrypted $true
$null = New-MockPoint -Id $ids.PointDbFull -BackupId $ids.BackupVmDb -StorageId (Get-MockStorageId $ids.PointDbFull) `
    -Name 'vm-db-01' -ObjectId $ids.WlDb -CreationUtc '2026-11-01T22:00:00Z' -Type 'Full' -ApproxSize (200 * $GB)

$null = New-MockStorage -Id (Get-MockStorageId $ids.PointDbInc1) -BackupId $ids.BackupVmDb -CreationUtc '2026-11-02T22:10:00Z' `
    -FilePath 'vm-db-01D2026-11-02T220000_E1F2.vib' -BackupSize (3 * $GB) -DataSize (6 * $GB) -DedupRatio 90 -CompressRatio 60 -IsEncrypted $true
$null = New-MockPoint -Id $ids.PointDbInc1 -BackupId $ids.BackupVmDb -StorageId (Get-MockStorageId $ids.PointDbInc1) `
    -Name 'vm-db-01' -ObjectId $ids.WlDb -CreationUtc '2026-11-02T22:00:00Z' -ApproxSize (200 * $GB)

# Job-Copy-01 on Repo-Copy-01: a copy of the vm-app-01 full (same ObjectId and CreationTimeUtc,
# OriginalOibId = the source point), and a monthly GFS copy with no source point left.
# Encryption was switched on after the monthly: the newer full is encrypted, the monthly not (#38).
$null = New-MockStorage -Id (Get-MockStorageId $ids.PointCopyFull) -BackupId $ids.BackupCopy -CreationUtc '2026-11-02T01:00:00Z' `
    -FilePath 'vm-app-01D2026-11-01T220000_COPY.vbk' -BackupSize (21 * $GB) -DataSize (52 * $GB) -DedupRatio 50 -CompressRatio 80 -IsEncrypted $true
$null = New-MockPoint -Id $ids.PointCopyFull -BackupId $ids.BackupCopy -StorageId (Get-MockStorageId $ids.PointCopyFull) `
    -Name 'vm-app-01' -ObjectId $ids.WlApp -CreationUtc '2026-11-01T22:00:00Z' -Type 'Full' -OriginalOibId $ids.PointAppFull -ApproxSize (100 * $GB)

$null = New-MockStorage -Id (Get-MockStorageId $ids.PointCopyMonth) -BackupId $ids.BackupCopy -CreationUtc '2026-10-01T01:00:00Z' `
    -FilePath 'vm-app-01D2026-09-30T220000_MNTH.vbk' -GfsPeriod 'Monthly' -BackupSize (19 * $GB) -DataSize (48 * $GB) -DedupRatio 50 -CompressRatio 80
$null = New-MockPoint -Id $ids.PointCopyMonth -BackupId $ids.BackupCopy -StorageId (Get-MockStorageId $ids.PointCopyMonth) `
    -Name 'vm-app-01' -ObjectId $ids.WlApp -CreationUtc '2026-09-30T22:00:00Z' -Type 'Full' -ApproxSize (100 * $GB)

# Imported agent backup on Repo-Local-01.
$null = New-MockStorage -Id (Get-MockStorageId $ids.PointImported) -BackupId $ids.BackupImported -CreationUtc '2025-06-01T10:05:00Z' `
    -FilePath 'host-agent-01D2025-06-01T100000_IMPT.vbk' -BackupSize (8 * $GB) -DataSize (16 * $GB) -DedupRatio 80 -CompressRatio 60
$null = New-MockPoint -Id $ids.PointImported -BackupId $ids.BackupImported -StorageId (Get-MockStorageId $ids.PointImported) `
    -Name 'host-agent-01' -ObjectId $ids.WlAgent -CreationUtc '2025-06-01T10:00:00Z' -Type 'Full' -ApproxSize (40 * $GB)

# Orphaned backup on Repo-Local-01, locked until 2099 (far ahead, so the test never ages).
$null = New-MockStorage -Id (Get-MockStorageId $ids.PointOrphan) -BackupId $ids.BackupOrphan -CreationUtc '2025-03-01T20:05:00Z' `
    -FilePath 'vm-old-01D2025-03-01T200000_ORPH.vbk' -BackupSize (5 * $GB) -DataSize (10 * $GB) -DedupRatio 90 -CompressRatio 55
$null = New-MockPoint -Id $ids.PointOrphan -BackupId $ids.BackupOrphan -StorageId (Get-MockStorageId $ids.PointOrphan) `
    -Name 'vm-old-01' -ObjectId $ids.WlOld -CreationUtc '2025-03-01T20:00:00Z' -Type 'Full' -ImmutableTillUtc '2099-01-01T00:00:00Z' -ApproxSize (30 * $GB)

# Capacity and archive tier copies as Get-VBRSOBRObjectStorageRestorePoint lists them. Their
# BackupId matches no backup (13.1.2.57, 13.2.0.193); -Backup returns them under BackupObjStore.
$global:MockVbr.ObjectStoragePoints.Add([pscustomobject][ordered]@{
    Id = [guid]$ids.OsPointCap; BackupId = [guid]$ids.OsPointBackup; Name = 'vm-app-01'; ObjectId = [guid]$ids.WlApp
    CreationTime = ConvertTo-MockUtc '2026-11-01T22:00:00Z'; Type = 'Full'; IsCapacity = $true; IsArchive = $false; IsCorrupted = $false })
$global:MockVbr.ObjectStoragePoints.Add([pscustomobject][ordered]@{
    Id = [guid]$ids.OsPointArch; BackupId = [guid]$ids.OsPointBackup; Name = 'vm-app-01'; ObjectId = [guid]$ids.WlApp
    CreationTime = ConvertTo-MockUtc '2026-01-01T22:00:00Z'; Type = 'Full'; IsCapacity = $false; IsArchive = $true; IsCorrupted = $false })
foreach ($osp in @($ids.OsPointCap, $ids.OsPointArch)) { $global:MockVbr.ObjectStoragePointBackup[$osp] = $ids.BackupObjStore }

# Hypervisor plug-in backup (ticket #40, AHV; BackupPlatform.IsVmbAPIPlatform True on parent and children): Get-VBRRestorePoint refuses the parent with the
# same message as an application plug-in, but each per-VM child reads normally. The second
# child's read fails, so the run must log it and carry on.
$null = New-MockBackup -Listed -Id $ids.BackupAhv -Name 'Job-AHV-01' -JobType 'VmbApiPolicyTempJob' -TypeToString 'Nutanix AHV Backup' `
    -JobId $ids.JobAhv -RepositoryId $ids.RepoLocal -VmbApiPlatform $true `
    -RefuseMessage 'Unable to get restore points: the backup is encrypted or created by an enterprise application plug-in.'
$null = New-MockBackup -Id $ids.BackupAhvVm1 -Name 'Job-AHV-01 - ahv-vm-01' -JobType 'VmbApiPolicyTempJob' -JobId $ids.JobAhv `
    -RepositoryId $ids.RepoLocal -ParentBackupId $ids.BackupAhv -VmbApiPlatform $true
$null = New-MockBackup -Id $ids.BackupAhvVm2 -Name 'Job-AHV-01 - ahv-vm-02' -JobType 'VmbApiPolicyTempJob' -JobId $ids.JobAhv `
    -RepositoryId $ids.RepoLocal -ParentBackupId $ids.BackupAhv -VmbApiPlatform $true -RefuseMessage 'Mock child read failure.'

$null = New-MockStorage -Id (Get-MockStorageId $ids.PointAhvFull) -BackupId $ids.BackupAhvVm1 -CreationUtc '2026-11-05T21:05:00Z' `
    -FilePath 'ahv-vm-01D2026-11-05T210000_AHV1.vbk' -BackupSize (12 * $GB) -DataSize (30 * $GB) -DedupRatio 60 -CompressRatio 70
$null = New-MockPoint -Id $ids.PointAhvFull -BackupId $ids.BackupAhvVm1 -StorageId (Get-MockStorageId $ids.PointAhvFull) `
    -Name 'ahv-vm-01' -ObjectId $ids.WlAhv1 -CreationUtc '2026-11-05T21:00:00Z' -Type 'Full' -ApproxSize (80 * $GB)
$null = New-MockStorage -Id (Get-MockStorageId $ids.PointAhvInc) -BackupId $ids.BackupAhvVm1 -CreationUtc '2026-11-06T21:05:00Z' `
    -FilePath 'ahv-vm-01D2026-11-06T210000_AHV2.vib' -BackupSize (1 * $GB) -DataSize (3 * $GB) -DedupRatio 90 -CompressRatio 60
$null = New-MockPoint -Id $ids.PointAhvInc -BackupId $ids.BackupAhvVm1 -StorageId (Get-MockStorageId $ids.PointAhvInc) `
    -Name 'ahv-vm-01' -ObjectId $ids.WlAhv1 -CreationUtc '2026-11-06T21:00:00Z' -ApproxSize (80 * $GB)

# Files of the agent child (Backups.ps1). No restore points: the Backups row only needs files.
$null = New-MockStorage -Id $ids.StorageAgentFull -BackupId $ids.BackupAgentHost -CreationUtc '2026-11-05T01:00:00Z' `
    -FilePath 'host-agent-01D2026-11-05T010000_AG01.vbk' -BackupSize (10 * $GB) -DataSize (20 * $GB) -DedupRatio 80 -CompressRatio 60
$null = New-MockStorage -Id $ids.StorageAgentInc -BackupId $ids.BackupAgentHost -CreationUtc '2026-11-06T01:00:00Z' `
    -FilePath 'host-agent-01D2026-11-06T010000_AG02.vib' -BackupSize (1 * $GB) -DataSize (2 * $GB) -DedupRatio 90 -CompressRatio 60

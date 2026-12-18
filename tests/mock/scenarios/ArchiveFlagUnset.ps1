# An archive tier point whose storage doesn't read Frozen (#99). On 13.1.2.57 with a Veeam Data
# Cloud Vault Archive extent, CStorage.IsContentFrozen read False on every storage while
# Get-VBRSOBRObjectStorageRestorePoint listed many points with IsArchive True; the
# archived files read IsContentExternal True. Here vm-app-01's yearly full, archived on
# SOBR-Main, reads that way; its object storage point (OsPointArch) still says Archive.
$s = $global:MockVbr.Storages[(Get-MockStorageId $ids.PointAppYearly)]
$s.IsContentFrozen   = $false
$s.IsContentExternal = $true

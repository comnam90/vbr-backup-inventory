# Restore points that share a backup file (#19): a job without per-machine files on the
# copy repository keeps two VMs' points in one 10 GiB file, so each point reports that file's size.
# Two more files have an Id that can't be read (an empty StorageId), of 4 and 3 GiB; the 4 GiB
# one holds two points, told apart from the other by BackupId + StorageFile. Synthetic: no lab
# has shown an unreadable CStorage.Id; it covers the summary's fallback key.
$GB = [int64]1073741824
$null = New-MockBackup -Listed -Id $ids.BackupShared -Name 'Job-VM-Shared' -JobType 'Backup' -JobId $ids.JobDeleted `
    -RepositoryId $ids.RepoCopy -BackupPolicyTag $ids.JobDeleted

$null = New-MockStorage -Id $ids.StorageShared -BackupId $ids.BackupShared -CreationUtc '2026-11-07T22:05:00Z' `
    -FilePath 'Job-VM-SharedD2026-11-07T220000_SH01.vbk' -BackupSize (10 * $GB) -DataSize (25 * $GB) -DedupRatio 50 -CompressRatio 80
foreach ($p in @(@{ Id = $ids.PointSharedA; Name = 'vm-app-01'; Wl = $ids.WlApp }, @{ Id = $ids.PointSharedB; Name = 'vm-db-01'; Wl = $ids.WlDb })) {
    $null = New-MockPoint -Id $p.Id -BackupId $ids.BackupShared -StorageId $ids.StorageShared -Name $p.Name -ObjectId $p.Wl `
        -CreationUtc '2026-11-07T22:00:00Z' -Type 'Full' -ApproxSize (100 * $GB)
}

foreach ($f in @(@{ Point = $ids.PointNoIdA; Storage = $ids.StorageNoIdA; Size = 4; Day = '08' },
                 @{ Point = $ids.PointNoIdB; Storage = $ids.StorageNoIdB; Size = 3; Day = '09' })) {
    $s = New-MockStorage -Id $f.Storage -BackupId $ids.BackupShared -CreationUtc "2026-11-$($f.Day)T22:05:00Z" `
        -FilePath "Job-VM-SharedD2026-11-$($f.Day)T220000_NOID.vib" -BackupSize ($f.Size * $GB) -DataSize ($f.Size * 2 * $GB) -DedupRatio 90 -CompressRatio 50
    $s.PSObject.Properties.Remove('Id')
    $s | Add-Member -MemberType ScriptProperty -Name Id -Value { throw 'Mock: storage Id unreadable.' }
    $null = New-MockPoint -Id $f.Point -BackupId $ids.BackupShared -StorageId $f.Storage -Name 'vm-app-01' -ObjectId $ids.WlApp `
        -CreationUtc "2026-11-$($f.Day)T22:00:00Z" -ApproxSize (100 * $GB)
}
$null = New-MockPoint -Id $ids.PointNoIdA2 -BackupId $ids.BackupShared -StorageId $ids.StorageNoIdA -Name 'vm-db-01' -ObjectId $ids.WlDb `
    -CreationUtc '2026-11-08T22:00:00Z' -ApproxSize (200 * $GB)

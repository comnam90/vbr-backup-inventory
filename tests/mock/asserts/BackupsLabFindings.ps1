# Lab findings on spec #27 (PR #45), scenario tests/mock/scenarios/LabFindings.ps1.
# Runs inside tests/Test-Collector.ps1 with $run (Get-MockRun) and $ids (MockIds.ps1).

# ---- F1 join contract: every RestorePoints BackupId and PointBackupId has a Backups row, even
# for points another backup's read returned whose own backup Get-VBRBackup doesn't list.
foreach ($col in 'BackupId', 'PointBackupId') {
    foreach ($v in @($run.Rp | ForEach-Object $col | Sort-Object -Unique)) {
        Assert-True ($null -ne (Find-Row $run.Backups 'BackupId' $v)) "RestorePoints.$col $v has a Backups row"
    }
}
# The stray points keep their own backup's identity.
Assert-Row (Find-Row $run.Rp 'RestorePointId' $ids.PointStrayOrphan) ([ordered]@{
    BackupId = $ids.BackupStrayOrphan; PointBackupId = $ids.BackupStrayOrphan; BackupName = 'Stray-Orphan-01'; EnumeratedBackup = 'Job-Foreign-Host' }) 'stray orphan point'
Assert-Row (Find-Row $run.Rp 'RestorePointId' $ids.PointStrayReplVm) ([ordered]@{
    BackupId = $ids.BackupStrayRepl; PointBackupId = $ids.BackupStrayReplVm; JobLinkState = 'JobNotFound' }) 'stray replica point'

# Their backups get rows; a backup whose points were read through another backup reads Yes, so
# its files aren't listed again in StorageFiles. So does the replica parent, reached only as the
# child's GetParentOrThis(): its chain's points were read (PointsRead is never empty).
Assert-Row (Find-Row $run.Backups 'BackupId' $ids.BackupStrayOrphan) ([ordered]@{
    BackupName = 'Stray-Orphan-01'; JobLinkState = 'NoJob'; ParentBackupId = $null; PointsRead = 'Yes'
    StorageFileCount = '1'; BackupSizeBytes = '4294967296'; RetentionSource = 'Unknown' }) 'stray orphaned backup'
Assert-Row (Find-Row $run.Backups 'BackupId' $ids.BackupStrayRepl) ([ordered]@{
    BackupName = 'Stray-Replica-01'; JobLinkState = 'JobNotFound'; ParentBackupId = $null; PointsRead = 'Yes'
    StorageFileCount = '1'; BackupSizeBytes = '3221225472' }) 'stray replica parent covers its child'
Assert-Row (Find-Row $run.Backups 'BackupId' $ids.BackupStrayReplVm) ([ordered]@{
    BackupName = 'Stray-Replica-01 - vm-repl-01'; ParentBackupId = $ids.BackupStrayRepl; PointsRead = 'Yes'
    StorageFileCount = '1'; BackupSizeBytes = '3221225472' }) 'stray replica child'
foreach ($sid in 'e1000000-0000-0000-0000-000000000602', 'e1000000-0000-0000-0000-000000000604') {
    Assert-Equal $null (Find-Row $run.StorageFiles 'StorageId' $sid) "file $sid of a read point isn't in StorageFiles"
}

# A copy parent whose child calls miss its worker: the worker is reached through its points,
# and the parent's storage summary covers its files (6 GiB full + 1 GiB increment).
Assert-Row (Find-Row $run.Backups 'BackupId' $ids.BackupLinkCopyWk) ([ordered]@{
    ParentBackupId = $ids.BackupLinkCopy; ParentJobName = 'Job-Copy-Linked'; PointsRead = 'Yes'
    StorageFileCount = '2'; BackupSizeBytes = '7516192768'; FullFileCount = '1' }) 'copy worker reached through its points'
Assert-Row (Find-Row $run.Backups 'BackupId' $ids.BackupLinkCopy) ([ordered]@{
    ParentBackupId = $null; PointsRead = 'Yes'
    StorageFileCount = '2'; BackupSizeBytes = '7516192768'; FullFileCount = '1'
    OldestFileTime = '2026-11-07T01:00:00Z'; NewestFileTime = '2026-11-08T01:00:00Z' }) 'copy parent covers the worker'
Assert-Equal @($run.Backups | ForEach-Object BackupId | Sort-Object -Unique).Count @($run.Backups).Count 'each backup appears once'

# ---- F2: children take their top-level parent's retention and source, whatever their own
# context reads (Job-VM-Daily's values, as in the default Backups asserts).
$vmRetention = [ordered]@{
    RetentionType = 'Days'; RetentionValue = '14'; GfsWeekly = '4'; GfsMonthly = '12'; GfsYearly = '0'
    DeletedItemsRetentionEnabled = 'True'; DeletedItemsRetentionDays = '30'; LongTermRetentionType = $null; LongTermRetentionValue = $null
    RetentionSource = 'Job'; PolicyName = $null; PolicyId = $null }
foreach ($b in @($ids.BackupQuirkVm, $ids.BackupQuirkSelf, $ids.BackupQuirkImp)) {
    Assert-Row (Find-Row $run.Backups 'BackupId' $b) $vmRetention "parent's retention on $b"
}

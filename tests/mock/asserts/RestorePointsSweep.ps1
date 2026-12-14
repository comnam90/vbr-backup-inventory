# Restore point sweep (spec #27 fix), scenario tests/mock/scenarios/Sweep.ps1: one unscoped
# Get-VBRRestorePoint call. Runs inside tests/Test-Collector.ps1 with $run and $ids.

Assert-True ($run.Probe -match '==== Restore point path: sweep \(15 points\)') 'probe names the sweep path and its point count'
Assert-True (@($run.Log | Where-Object { $_ -match '\[INFO\] Restore points: read every point in one call \(sweep\): 15 points; \d+ backups with files but no points read on their own, 0 points more\.$' }).Count -eq 1) 'log names the sweep path'
Assert-True (@($run.Calls) -contains 'Get-VBRRestorePoint (all)') 'the unscoped call was made'

# 12 default points + the stray point; the 2 tape-held points are left out.
Assert-Equal 13 $run.Rp.Count 'RestorePoints row count'
Assert-Equal @() @($run.Rp | Where-Object { $_.EnumeratedBackup }) 'EnumeratedBackup is empty on the sweep path'

# Each point is labelled from its own backup.
Assert-Row (Find-Row $run.Rp 'RestorePointId' $ids.PointAppFull) ([ordered]@{
    JobName = 'Job-VM-Daily'; BackupName = 'Job-VM-Daily'; BackupId = $ids.BackupVm; PointBackupId = $ids.BackupVmApp
    RepositoryName = 'SOBR-Main'; EnumeratedBackup = $null; JobTypeName = 'VMware Backup' }) 'VM child point'
Assert-Row (Find-Row $run.Rp 'RestorePointId' $ids.PointCopyFull) ([ordered]@{
    BackupName = 'Job-Copy-01'; BackupId = $ids.BackupCopy; RepositoryName = 'Repo-Copy-01'; JobTypeName = 'Backup Copy' }) 'copy point'
Assert-Row (Find-Row $run.Rp 'RestorePointId' $ids.PointAhvFull) ([ordered]@{
    BackupName = 'Job-AHV-01'; BackupId = $ids.BackupAhv; PointBackupId = $ids.BackupAhvVm1; JobTypeName = 'Nutanix AHV Backup' }) 'AHV child point'
Assert-Row (Find-Row $run.Rp 'RestorePointId' $ids.PointNoRepo) ([ordered]@{
    BackupName = 'Stray-NoRepo-01'; BackupId = $ids.BackupNoRepo; PointBackupId = $ids.BackupNoRepo
    RepositoryName = 'Unknown (orphaned/imported?)'; RepositoryIsSobr = 'False' }) 'point of a backup with no resolvable repository'

# Tape-held backups: by the tape job's Id (parent) and by Get-VBRTapeBackup's Id alone.
$tapeBackups = @($ids.BackupTapeVm, $ids.BackupTapeVmKid, $ids.BackupTapePx, $ids.BackupTapePxKid)
Assert-Equal @() @($run.Rp | Where-Object { $tapeBackups -contains $_.BackupId -or $tapeBackups -contains $_.PointBackupId }) 'no RestorePoints rows held on tape'
foreach ($t in $tapeBackups) { Assert-Equal $null (Find-Row $run.Backups 'BackupId' $t) "no Backups row for tape-held $t" }
Assert-Equal @() @($run.StorageFiles | Where-Object { $tapeBackups -contains $_.BackupId }) 'no StorageFiles rows held on tape'
Assert-True (@($run.Log | Where-Object { $_ -match '\[INFO\] Tape: skipped 2 restore points and 5 backups held on tape\.$' }).Count -eq 1) 'log counts the tape points and backups skipped (2 parents, 2 children, Tape-Weekly)'
Assert-True ($run.Probe -match '==== Tape exclusion: Get-VBRTapeBackup=1 tape backups, Get-VBRTapeJob=1 tape jobs') 'probe counts the tape backups and jobs read'

# PointsRead: every backup covered reads Yes, an empty one and a plug-in one included.
foreach ($b in @($ids.BackupVaultEmpty, $ids.BackupSql, $ids.BackupBroken, $ids.BackupAhv, $ids.BackupAhvVm2, $ids.BackupVm, $ids.BackupNoRepo)) {
    Assert-Row (Find-Row $run.Backups 'BackupId' $b) ([ordered]@{ PointsRead = 'Yes' }) "PointsRead Yes on $b"
}
Assert-Row (Find-Row $run.Backups 'BackupId' $ids.BackupVaultEmpty) ([ordered]@{
    BackupName = 'Copy-Vault-Empty'; RepositoryName = 'SOBR-Main'; JobTypeName = 'Backup Copy'; StorageFileCount = '0' }) 'empty backup row'

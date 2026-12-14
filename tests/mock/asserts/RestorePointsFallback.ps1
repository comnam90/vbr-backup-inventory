# Per-backup fallback with an empty backup whose read returns every point (scenario
# EmptyBackupFallback). Runs inside tests/Test-Collector.ps1 with $run and $ids.

Assert-True ($run.Probe -match '==== Restore point path: per-backup fallback \(sweep failed: Mock sweep failed: ') 'probe names the fallback path and the first error'
Assert-True (@($run.Log | Where-Object { $_ -match '\[INFO\] Restore points: the one-call read failed, reading backup by backup instead: Mock sweep failed: ' }).Count -eq 1) 'log names the fallback'

# Nothing is labelled as the empty backup, though every point came back through it.
Assert-Equal @() @($run.Rp | Where-Object { $_.BackupId -eq $ids.BackupVaultEmpty -or $_.PointBackupId -eq $ids.BackupVaultEmpty -or $_.BackupName -eq 'Copy-Vault-Empty' }) 'no row labelled as the empty backup'
Assert-Row (Find-Row $run.Rp 'RestorePointId' $ids.PointAppFull) ([ordered]@{
    BackupName = 'Job-VM-Daily'; BackupId = $ids.BackupVm; RepositoryName = 'SOBR-Main'; EnumeratedBackup = 'Copy-Vault-Empty' }) 'VM point keeps its own backup'
# Its own backup has no resolvable repository: still its own context, never the empty backup's.
Assert-Row (Find-Row $run.Rp 'RestorePointId' $ids.PointNoRepo) ([ordered]@{
    BackupName = 'Stray-NoRepo-01'; BackupId = $ids.BackupNoRepo; PointBackupId = $ids.BackupNoRepo
    RepositoryName = 'Unknown (orphaned/imported?)'; RepositoryIsSobr = 'False'; JobLinkState = 'NoJob'; EnumeratedBackup = 'Copy-Vault-Empty' }) 'unresolvable own backup'
Assert-Equal 13 $run.Rp.Count 'RestorePoints row count (12 + stray, tape points left out)'

# Tape-held backups: left out of every file; the listed one isn't read (no warning).
$tapeBackups = @($ids.BackupTapeVm, $ids.BackupTapeVmKid, $ids.BackupTapePx, $ids.BackupTapePxKid)
Assert-Equal @() @($run.Rp | Where-Object { $tapeBackups -contains $_.BackupId -or $tapeBackups -contains $_.PointBackupId }) 'no RestorePoints rows held on tape'
foreach ($t in $tapeBackups) { Assert-Equal $null (Find-Row $run.Backups 'BackupId' $t) "no Backups row for tape-held $t" }
Assert-Equal $null (Find-Row $run.StorageFiles 'StorageId' $ids.StorageTapeVmOwn) 'no StorageFiles row for the tape-held parent file'
Assert-Equal @() @($run.Log | Where-Object { $_ -match 'Job-VM-Daily on Tape' }) 'the listed tape-held backup is skipped, not logged'
Assert-True (@($run.Log | Where-Object { $_ -match '\[INFO\] Tape: skipped 2 restore points and 4 backups held on tape\.$' }).Count -eq 1) 'log counts the tape points and backups skipped (2 children, the listed parent, Tape-Weekly)'

Assert-Row (Find-Row $run.Backups 'BackupId' $ids.BackupVaultEmpty) ([ordered]@{ PointsRead = 'Yes' }) 'empty backup reads Yes'
# Plug-in behaviour on the fallback path is unchanged.
Assert-Row (Find-Row $run.Backups 'BackupId' $ids.BackupSql) ([ordered]@{ PointsRead = 'RefusedPlugin' }) 'SQL backup still RefusedPlugin'
Assert-Row (Find-Row $run.Backups 'BackupId' $ids.BackupAhvVm2) ([ordered]@{ PointsRead = 'Error' }) 'AHV failing child still Error'

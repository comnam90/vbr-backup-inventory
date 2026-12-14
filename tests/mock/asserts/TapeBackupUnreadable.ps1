# Get-VBRTapeBackup throws (scenario TapeBackup-Unreadable): the run completes and the tape job's
# Id still excludes its backups. The one known only by Get-VBRTapeBackup's Id is now kept.
Assert-True ($run.Probe -match '==== Tape exclusion: Get-VBRTapeBackup=unreadable, Get-VBRTapeJob=1 tape jobs') 'probe says the tape backup list was unreadable'
Assert-Equal $null (Find-Row $run.Rp 'RestorePointId' $ids.PointTapeVm) 'the tape job still excludes its point'
foreach ($t in @($ids.BackupTapeVm, $ids.BackupTapeVmKid)) { Assert-Equal $null (Find-Row $run.Backups 'BackupId' $t) "no Backups row for $t" }
Assert-Row (Find-Row $run.Rp 'RestorePointId' $ids.PointTapePx) ([ordered]@{ PointBackupId = $ids.BackupTapePxKid }) 'without the tape backup list, the other one is kept'

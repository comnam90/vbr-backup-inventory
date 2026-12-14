# The default world, but the unscoped Get-VBRRestorePoint call succeeds and leaves out the
# points of every backup -Backup refuses, as on 13.2.0.193 with application plug-in backups.
$global:MockVbr.SweepOmitsRefused = $true

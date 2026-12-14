# Per-backup fallback (the sweep fails: the default data has refused backups) with the 13.1.2.57
# quirk: Get-VBRRestorePoint -Backup <empty backup> returns every point on the server. The empty
# backup is read first, so every point comes back through it. The tape-held parent known by its
# tape job is listed too here, and its read would fail: it must be skipped, not logged.
. (Join-Path $PSScriptRoot 'SweepWorld.ps1')
$global:MockVbr.ReturnsAllPoints[$ids.BackupVaultEmpty] = $true
$ve = Get-MockBackupById $ids.BackupVaultEmpty
[void]$global:MockVbr.Backups.Remove($ve)
$global:MockVbr.Backups.Insert(0, $ve)
$global:MockVbr.Backups.Add((Get-MockBackupById $ids.BackupTapeVm))
$global:MockVbr.RefusedBackups[$ids.BackupTapeVm] = 'Mock: tape-held backup could not be read.'

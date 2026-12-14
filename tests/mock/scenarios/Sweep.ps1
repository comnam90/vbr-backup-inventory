# Restore point sweep (spec #27 fix): no backup is unreadable, so the one unscoped
# Get-VBRRestorePoint call succeeds and returns every point, tape-held ones included.
. (Join-Path $PSScriptRoot 'SweepWorld.ps1')
$global:MockVbr.RefusedBackups.Clear()

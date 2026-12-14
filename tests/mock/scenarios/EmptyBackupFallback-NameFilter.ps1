# -BackupName on the per-backup fallback path, matching only the empty backup whose read
# returns every point: no other backup's point may leak in.
. (Join-Path $PSScriptRoot 'EmptyBackupFallback.ps1')
$global:MockCollectorArgs = @{ BackupName = @('Copy-Vault-Empty') }

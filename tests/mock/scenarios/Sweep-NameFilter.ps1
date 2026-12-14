# The sweep under -BackupName matching only the empty backup: no other backup's point may leak in.
. (Join-Path $PSScriptRoot 'Sweep.ps1')
$global:MockCollectorArgs = @{ BackupName = @('Copy-Vault-Empty') }

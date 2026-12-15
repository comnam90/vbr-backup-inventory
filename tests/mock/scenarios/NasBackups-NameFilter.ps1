# -BackupName applies to NAS backups (#53): the NAS world, filtered to NAS-Backup-01 only. Its
# share-a is also protected by NAS-Copy-Orphan-01, so the share rows must follow their backup,
# not their share. No listed backup matches, so the first Backups row is a NAS row.
. (Join-Path $PSScriptRoot 'NasBackups.ps1')
$global:MockCollectorArgs = @{ BackupName = @('NAS-Backup-*') }

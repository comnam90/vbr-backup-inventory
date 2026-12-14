# Locked imported backups (#43) under -BackupName, on top of tests/mock/data: Locked rows carry
# the backup's Name, so the filter applies to them like any listed backup.
$global:MockCollectorArgs = @{ BackupName = @('Locked-Import-01', 'Job-VM-*') }

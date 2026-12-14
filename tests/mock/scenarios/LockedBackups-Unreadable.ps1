# Locked imported backups (#43), on top of tests/mock/data: Get-VBREncryptedBackup throws. The
# run completes and Backups has no Locked row.
$global:MockVbr.EncryptedBackupsThrow = $true

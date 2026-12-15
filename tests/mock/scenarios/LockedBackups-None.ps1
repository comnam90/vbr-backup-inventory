# No locked imported backups (S5, #80), on top of tests/mock/data: Get-VBREncryptedBackup returns
# nothing, so the locked backup sample says none were returned.
$global:MockVbr.EncryptedBackups.Clear()

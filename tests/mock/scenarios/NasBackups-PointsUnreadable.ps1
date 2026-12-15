# The NAS world with the unscoped Get-VBRUnstructuredBackupRestorePoint call throwing (#53): the
# shares can't be found, so no backup's size is known, even where its job names a repository.
. (Join-Path $PSScriptRoot 'NasBackups.ps1')
$global:MockVbr.UnstructuredPointsThrow = $true

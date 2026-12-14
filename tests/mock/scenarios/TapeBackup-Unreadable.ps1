# The sweep with Get-VBRTapeBackup throwing (obsolete on 13.1): the tape job's Id still excludes.
. (Join-Path $PSScriptRoot 'Sweep.ps1')
$global:MockVbr.TapeBackupsThrow = $true

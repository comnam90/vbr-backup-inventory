# Get-VBRExternalRepository throws, on top of tests/mock/data: the run completes with no
# ExternalRepository rows.
$global:MockVbr.ExternalRepositoriesThrow = $true

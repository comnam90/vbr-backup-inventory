# CExternalRepository.GetAll and Get-VBRExternalRepository both throw, on top of tests/mock/data:
# the run completes with no ExternalRepository rows.
[MockVbr.Store]::ExternalReposGetAllThrows = $true
$global:MockVbr.ExternalRepositoriesThrow = $true

# CExternalRepository.GetAll throws and Get-VBRExternalRepository lists one, on top of
# tests/mock/data: the cmdlet's list is used. Synthetic shape.
[MockVbr.Store]::ExternalReposGetAllThrows = $true
$global:MockVbr.ExternalRepositories.Add((New-MockObject ([ordered]@{ Id = [guid]$ids.RepoExternal; Name = 'External-Azure-01'; Type = 'VeeamVaultAzureExternal' })))

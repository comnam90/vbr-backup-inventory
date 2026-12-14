# CExternalRepository.GetAll throws (tests/mock/scenarios/ExternalRepository-CmdletFallback.ps1):
# Get-VBRExternalRepository lists the external repository instead.
# Runs inside tests/Test-Collector.ps1 with $run (Get-MockRun) and $ids (MockIds.ps1).
Assert-Equal 1 @($run.Calls | Where-Object { $_ -eq 'Get-VBRExternalRepository' }).Count 'Get-VBRExternalRepository called once'
Assert-Row (Find-Row $run.Repo 'Id' $ids.RepoExternal) ([ordered]@{
    Kind = 'ExternalRepository'; Name = 'External-Azure-01'; Type = 'VeeamVaultAzureExternal'; IsVault = 'True' }) 'external repository row from the cmdlet'
Assert-True ($run.Probe -match '==== External repositories: Get-VBRExternalRepository returned 1') 'probe says the cmdlet listed them'

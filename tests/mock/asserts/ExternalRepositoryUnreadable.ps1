# CExternalRepository.GetAll and Get-VBRExternalRepository both throw
# (tests/mock/scenarios/ExternalRepository-Unreadable.ps1): the run completes, Repositories is
# still written, and it has no ExternalRepository row.
# Runs inside tests/Test-Collector.ps1 with $run (Get-MockRun) and $ids (MockIds.ps1).
Assert-Equal 1 @($run.Calls | Where-Object { $_ -eq 'CExternalRepository::GetAll' }).Count 'CExternalRepository.GetAll tried once'
Assert-Equal 1 @($run.Calls | Where-Object { $_ -eq 'Get-VBRExternalRepository' }).Count 'Get-VBRExternalRepository called once'
Assert-Equal 1 @($run.Log | Where-Object { $_ -match '\[INFO\] External repositories not listed \(Get-VBRExternalRepository\): Mock: external repositories could not be listed\.$' }).Count 'log says why there are no external repositories'
Assert-True ($run.Repo.Count -gt 0) 'Repositories still written'
Assert-Equal 0 @($run.Repo | Where-Object { $_.Kind -eq 'ExternalRepository' }).Count 'no ExternalRepository row when the cmdlet throws'
Assert-True ($run.Probe -match '==== External repositories: CExternalRepository.GetAll returned none; Get-VBRExternalRepository unreadable: Mock: external repositories could not be listed\.') 'probe says the list was unreadable'

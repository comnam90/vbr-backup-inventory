# Get-VBRExternalRepository throws (tests/mock/scenarios/ExternalRepository-Unreadable.ps1): the
# run completes, Repositories is still written, and it has no ExternalRepository row.
# Runs inside tests/Test-Collector.ps1 with $run (Get-MockRun) and $ids (MockIds.ps1).
Assert-True (@($run.Calls) -contains 'Get-VBRExternalRepository') 'Get-VBRExternalRepository was called'
Assert-True ($run.Repo.Count -gt 0) 'Repositories still written'
Assert-Equal 0 @($run.Repo | Where-Object { $_.Kind -eq 'ExternalRepository' }).Count 'no ExternalRepository row when the cmdlet throws'
Assert-True ($run.Probe -match '==== External repositories: Get-VBRExternalRepository returned 0') 'probe section still written'

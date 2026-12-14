# Repositories_*.csv and Jobs_*.csv in the ArchiveRepository scenario: a job target no cmdlet
# lists is looked up by Id and gets a Repositories row.
# Runs inside tests/Test-Collector.ps1 with $run (Get-MockRun) and $ids (MockIds.ps1).

$archiveId = 'a1000000-0000-0000-0000-0000000000a7'
Assert-Row (Find-Row $run.Repo 'Id' $archiveId) ([ordered]@{
    Kind = 'ArchiveRepository'; Name = 'Vault-Archive-01'; Type = 'VeeamVaultAzureArchive'; Sobr = $null; IsVault = 'True' }) 'Vault Archive repository found by Id'
Assert-Row (Find-Row $run.Jobs 'JobId' 'a1000000-0000-0000-0000-0000000000a8') ([ordered]@{
    TargetRepositoryId = $archiveId; TargetRepositoryName = 'Vault-Archive-01' }) 'NAS job targets the Vault Archive repository'
# A listed repository is never looked up again.
Assert-Equal 1 @($run.Repo | Where-Object { $_.Id -eq $archiveId }).Count 'Vault Archive repository listed once'

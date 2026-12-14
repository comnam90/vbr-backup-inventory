# A NAS job that backs up straight to a Veeam Data Cloud Vault Archive repository. Neither
# Get-VBRBackupRepository nor Get-VBRObjectStorageRepository lists such a repository, nor does
# Get-VBRArchiveObjectStorageRepository (13.2.0.193); CBackupRepository.Get(Id) returns it with
# Type VeeamVaultAzureArchive and Group ArchiveRepository.
$archiveId = 'a1000000-0000-0000-0000-0000000000a7'
$archive = New-MockObject ([ordered]@{ Id = [guid]$archiveId; Name = 'Vault-Archive-01'; Type = 'VeeamVaultAzureArchive'; Group = 'ArchiveRepository' })
[MockVbr.Store]::RepoById[$archiveId] = $archive
$null = Add-MockTypedJob 'Get-VBRUnstructuredBackupJob' (New-MockObject ([ordered]@{
    Id = [guid]'a1000000-0000-0000-0000-0000000000a8'; Name = 'Job-NAS-Archive-01'
    ShortTermBackupRepository = $archive
    ShortTermRetentionType = 'Daily'; ShortTermRetentionPeriod = 180
    LongTermRetentionPeriodEnabled = $false; LongTermRetentionType = 'Yearly'; LongTermRetentionPeriod = 3
}))

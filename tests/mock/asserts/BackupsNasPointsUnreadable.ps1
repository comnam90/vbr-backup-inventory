# NAS restore points unreadable (#53), scenario tests/mock/scenarios/NasBackups-PointsUnreadable.ps1:
# each NAS backup keeps its parent row, with PointsRead Error and an empty size (not 0, which would
# pass for an empty backup), and no share rows.
$nas = @($run.Backups | Where-Object { $_.BackupId -like 'e4600000-*' })
Assert-Equal 7 $nas.Count 'one row per NAS backup, no share rows'
Assert-Row (Find-Row $run.Backups 'BackupId' 'e4600000-0000-0000-0000-000000000001') ([ordered]@{
    PointsRead = 'Error'; RepositoryName = 'Repo-Local-01'; BackupSizeBytes = $null; JobLinkState = 'Linked' }) 'NAS-Backup-01: repository from its job, size unknown'
Assert-Row (Find-Row $run.Backups 'BackupId' 'e4600000-0000-0000-0000-000000000032') ([ordered]@{
    PointsRead = 'Error'; RepositoryName = 'Vault-Archive-01'; BackupSizeBytes = $null }) 'NAS-Archive-01: size unknown'
Assert-True (@($run.Log | Where-Object { $_ -match '\[WARNING\] NAS restore points could not be listed' }).Count -eq 1) 'the failed point listing is logged'

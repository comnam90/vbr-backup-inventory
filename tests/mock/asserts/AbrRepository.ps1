# The AbrRepository scenario: the ABR backup gets rows like any backup reached through its points,
# its AbrVirtual repository is found by Id, and the probe dumps the ABR cmdlets.
# Runs inside tests/Test-Collector.ps1 with $run (Get-MockRun) and $ids (MockIds.ps1).

Assert-Row (Find-Row $run.Repo 'Id' 'a1000000-0000-0000-0000-0000000000b1') ([ordered]@{
    Kind = 'Repository'; Name = 'ABR-01'; Type = 'AbrVirtual'; IsVault = 'False' }) 'AbrVirtual repository found by Id'
Assert-Row (Find-Row $run.Backups 'BackupId' 'a1000000-0000-0000-0000-0000000000b3') ([ordered]@{
    JobType = 'ABRRescan'; JobLinkState = 'NoJob'; RepositoryName = 'ABR-01'; PointsRead = 'Yes' }) 'ABR backup'
Assert-Row (Find-Row $run.Rp 'RestorePointId' 'a1000000-0000-0000-0000-0000000000b6') ([ordered]@{
    RepositoryName = 'ABR-01'; BackupSizeBytes = '0' }) 'ABR snapshot point'
Assert-True ($run.Probe -match '==== ABR: Get-VBRApplicationBackupRepository returned 1') 'probe dumps the ABR repository'
Assert-True ($run.Probe -match '==== ABR: Get-VBRApplicationBackupSnapshot returned 1') 'probe dumps the ABR snapshots'
Assert-True ($run.Probe -match '==== ABR: backups with JobType ABRRescan: 1') 'probe dumps the ABR backup'
Assert-True ($run.Probe -notmatch "Probe section '[^']+' failed") 'no probe section failed'

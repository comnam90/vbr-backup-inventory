# The Sweep-OmitsRefusedCopyChild scenario: a refused plug-in copy parent with no files of its
# own is read on its own because its child holds files, so both read RefusedPlugin and the
# child's file is in StorageFiles.
# Runs inside tests/Test-Collector.ps1 with $run (Get-MockRun) and $ids (MockIds.ps1).

Assert-Row (Find-Row $run.Backups 'BackupId' 'a1000000-0000-0000-0000-0000000000c1') ([ordered]@{
    PointsRead = 'RefusedPlugin' }) 'plug-in copy parent with no files of its own: RefusedPlugin'
Assert-Row (Find-Row $run.Backups 'BackupId' 'a1000000-0000-0000-0000-0000000000c2') ([ordered]@{
    PointsRead = 'RefusedPlugin' }) 'its unlisted child: RefusedPlugin'
Assert-Row (Find-Row $run.StorageFiles 'StorageId' 'a1000000-0000-0000-0000-0000000000c3') ([ordered]@{
    BackupId = 'a1000000-0000-0000-0000-0000000000c2'; BackupSizeBytes = '2147483648' }) 'child file in StorageFiles'

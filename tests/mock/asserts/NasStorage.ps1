# NasStorage_*.csv (#54, spec #51), scenario tests/mock/scenarios/NasBackups.ps1: one row per share
# and repository, the repository's roles for that share joined with ';' (Target, LongTerm, Cache,
# Extent). The job's target and long-term repositories always get a row; a cache or extent
# repository only when GetSizeByRepository reads bytes on it. Runs inside tests/Test-Collector.ps1
# with $run and $ids.

$nsColumns = @('VbrServer', 'BackupId', 'ShareBackupId', 'ShareName', 'RepositoryName', 'RepositoryId', 'Role', 'Bytes', 'ExtentDataSizeBytes')
Assert-HeaderStartsWith $run.Files.NasStorage $nsColumns 'NasStorage'

# One row per share and repository: the key never repeats.
$nsKeys = @($run.NasStorage | ForEach-Object { '{0}|{1}' -f $_.ShareBackupId, $_.RepositoryId })
Assert-Equal $nsKeys.Count @($nsKeys | Sort-Object -Unique).Count 'one row per share and repository, never one per role'

function Find-NasStorageRow {
    param([string]$ShareBackupId, [string]$RepositoryId)
    @($run.NasStorage | Where-Object { $_.ShareBackupId -eq $ShareBackupId -and $_.RepositoryId -eq $RepositoryId }) | Select-Object -First 1
}
$cacheRepo = [string]$ids.RepoCopy

# NAS-Backup-01 share-a: the job's target, which an extent names too. The cache repository holds
# nothing for it, so it has no row.
$p1 = 'e4600000-0000-0000-0000-000000000001'
$shareA = 'e4600000-0000-0000-0000-000000000010'
Assert-Row (Find-NasStorageRow $shareA $ids.RepoLocal) ([ordered]@{
    VbrServer = $ids.Server; BackupId = $p1; ShareName = '\\nas-01\share-a'; RepositoryName = 'Repo-Local-01'
    Role = 'Target;Extent'; Bytes = '5120000000'; ExtentDataSizeBytes = '5000000000' }) 'NAS-Backup-01 share-a on its target, with its extent size'
Assert-Equal $null (Find-NasStorageRow $shareA $cacheRepo) 'no row for a cache repository that holds nothing'
Assert-Equal @($ids.RepoLocal) @($run.NasStorage | Where-Object { $_.ShareBackupId -eq $shareA } | ForEach-Object RepositoryId) 'NAS-Backup-01 share-a has its target row only'

# share-b's lookup threw (keyed on its share Id in Backups): it has no rows.
Assert-Equal 0 @($run.NasStorage | Where-Object { $_.ShareBackupId -eq 'e4600000-0000-0000-0000-0000000000a2' -and $_.BackupId -eq $p1 }).Count 'no rows for the share whose lookup threw'
Assert-Equal 1 @($run.NasStorage | Where-Object { $_.BackupId -eq $p1 }).Count 'NAS-Backup-01 has one NasStorage row'

# NAS-Archive-01: the archive target with the extent that holds the data, and the cache repository
# with the metadata. An extent names the cache too, with DataSize 0.
$pa = 'e4600000-0000-0000-0000-000000000032'
$shareC = 'e4600000-0000-0000-0000-000000000033'
$archiveRepo = 'e4600000-0000-0000-0000-000000000030'
Assert-Row (Find-NasStorageRow $shareC $archiveRepo) ([ordered]@{
    BackupId = $pa; ShareName = '\\nas-02\share-c'; RepositoryName = 'Vault-Archive-01'
    Role = 'Target;Extent'; Bytes = '3400000000'; ExtentDataSizeBytes = '3000000000' }) 'NAS-Archive-01 on its archive target'
Assert-Row (Find-NasStorageRow $shareC $cacheRepo) ([ordered]@{
    BackupId = $pa; RepositoryName = 'Repo-Copy-01'; Role = 'Cache;Extent'; Bytes = '60000000'; ExtentDataSizeBytes = '0' }) 'NAS-Archive-01 metadata on the cache repository'

# NAS-Copy-Orphan-01: no job; its repository is found from its extent, and is its cache too.
$po = 'e4600000-0000-0000-0000-000000000041'
$shareOrphan = 'e4600000-0000-0000-0000-000000000042'
Assert-Row (Find-NasStorageRow $shareOrphan $cacheRepo) ([ordered]@{
    BackupId = $po; ShareName = '\\nas-01\share-a'; RepositoryName = 'Repo-Copy-01'
    Role = 'Target;Cache;Extent'; Bytes = '4100000000'; ExtentDataSizeBytes = '4000000000' }) 'NAS-Copy-Orphan-01: Target, Cache and Extent on one repository'
Assert-Equal 1 @($run.NasStorage | Where-Object { $_.BackupId -eq $po }).Count 'NAS-Copy-Orphan-01 has one row'

# NAS-Copy-Orphan-02: no repository, and its cache holds nothing: no rows.
Assert-Equal 0 @($run.NasStorage | Where-Object { $_.BackupId -eq 'e4600000-0000-0000-0000-000000000061' }).Count 'NAS-Copy-Orphan-02 has no rows'

# NAS-LongTerm-01: the long-term repository holds bytes while the backup has no long-term part.
# No extent names it, so its extent size is empty.
$pl = 'e4600000-0000-0000-0000-000000000051'
$shareE = 'e4600000-0000-0000-0000-000000000052'
Assert-Row (Find-NasStorageRow $shareE $ids.RepoLocal) ([ordered]@{
    BackupId = $pl; RepositoryName = 'Repo-Local-01'; Role = 'Target;Extent'; Bytes = '2050000000'; ExtentDataSizeBytes = '2000000000' }) 'NAS-LongTerm-01 on its target'
Assert-Row (Find-NasStorageRow $shareE $ids.VaultAwsRepo) ([ordered]@{
    BackupId = $pl; ShareName = '\\nas-03\share-e'; RepositoryName = 'Vault-Aws-01'; Role = 'LongTerm'; Bytes = '2040000000'; ExtentDataSizeBytes = $null }) 'NAS-LongTerm-01 bytes on its long-term repository'

# NAS-Copy-Gone-01: job gone, repository from its extent.
Assert-Row (Find-NasStorageRow 'e4600000-0000-0000-0000-000000000072' $ids.RepoLocal) ([ordered]@{
    BackupId = 'e4600000-0000-0000-0000-000000000071'; ShareName = '\\nas-01\share-b'; Role = 'Target;Extent'; Bytes = '310000000' }) 'NAS-Copy-Gone-01 on the repository its extent names'

Assert-Equal 7 $run.NasStorage.Count 'NasStorage has a row for each share and repository above, and no other'

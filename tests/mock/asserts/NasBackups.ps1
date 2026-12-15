# The NasBackups scenario (#46): the probe lists every NAS backup with its job and points, reads
# the newest and oldest point of each share through the SDK, and one share that throws doesn't
# stop the section. Runs inside tests/Test-Collector.ps1 with $run (Get-MockRun) and $ids (MockIds.ps1).

$p = $run.Probe
Assert-True ($p -match '==== NAS: Get-VBRUnstructuredBackup returned 3 backups; Get-VBRUnstructuredBackupRestorePoint \(no -Backup\) returned 6 points') 'probe counts NAS backups and points'
Assert-True ($p -match ('== NAS backup Id=e4600000-0000-0000-0000-000000000001 Name=NAS-Backup-01 \[[^\]]*\] JobId={0} inJobs=True JobType=NasBackup JobName=Job-NAS-01 ShortTermRepository=Repo-Local-01 \({1}\) LongTermRepository= \(\) IsEncrypted=False CreationTime=2026-10-01T01:00:00 LastRestorePointCreationTime=2026-11-03T01:00:00 listedByGetVBRBackup=False \| points=4 shares=2' -f $ids.JobNas, $ids.RepoLocal)) 'NAS backup line names its job and counts points and shares'
Assert-True ($p -match '== NAS backup Id=e4600000-0000-0000-0000-000000000002 Name=NAS-Copy-01 \[[^\]]*\] JobId=e4600000-0000-0000-0000-000000000003 inJobs=False JobType= JobName= ShortTermRepository= \(\) LongTermRepository= \(\) IsEncrypted=True CreationTime=2026-10-02T01:00:00 LastRestorePointCreationTime= listedByGetVBRBackup=False \| points=0 shares=0') 'NAS backup with an unknown job and no points'
Assert-True ($p -match [regex]::Escape("share '\\nas-01\share-a': 3 points")) 'share-a line'
Assert-True ($p -match 'newest point e4600000-0000-0000-0000-000000000022 2026-11-03T01:00:00: CNasBackup Id=e4600000-0000-0000-0000-000000000010 \[[^\]]*\] RepositoryId= \| ShortTerm \[[^\]]*\] DataSize=5000000000 MetaSize=120000000 RepositoryId= \| LongTerm <null> \| CNasBackupPoint ProtectedSize=9100000000') 'newest point of share-a read through the SDK'
Assert-True ($p -match 'oldest point e4600000-0000-0000-0000-000000000021 2026-11-01T01:00:00: CNasBackup Id=e4600000-0000-0000-0000-000000000010 \[[^\]]*\] RepositoryId= \| ShortTerm \[[^\]]*\] DataSize=5000000000 MetaSize=120000000 RepositoryId= \| LongTerm <null> \| CNasBackupPoint ProtectedSize=9000000000') 'oldest point of share-a reads the same short-term size'
Assert-True ($p -notmatch 'point e4600000-0000-0000-0000-000000000023') 'a middle point is not read through the SDK'
Assert-True (([regex]::Matches($p, 'newest point e4600000-0000-0000-0000-000000000022 ')).Count -eq 1) 'a sampled point gets one compact line'
Assert-True ($p -match 'newest point e4600000-0000-0000-0000-000000000024 2026-11-03T02:00:00: GetByNasPointId threw: .*Unable to find repository id.* \| ShortTerm <null> \| LongTerm <null> \| CNasBackupPoint ProtectedSize=100') 'a share that throws is reported, not fatal'
Assert-True ($p -match 'CNasBackup\.GetNasBackupShortTerm\(\) = ') 'probe calls the short-term query'
Assert-True ($p -match 'CNasBackup\.GetNasBackupLongTerm\(\) = <null>') 'probe calls the long-term query'
Assert-True ($p -match 'CNasBackup\.GetNasBackupLongTerm\(\) = \[MockVbr\.MockObject\] count=1') 'long-term query on the archive backup'
Assert-True ($p -match '-- ShortTerm\.Info ') 'probe dumps the short-term Info'
Assert-True ($p -match '   point members: .*ServerName') 'probe lists the point members'
Assert-True ($p -match '==== NAS: points read backup by backup: 6 \(no -Backup: 6 points\)') 'probe compares the two point counts'
Assert-True ($p -match '   total, newest point per share: ShortTerm=5120000000 LongTerm= bytes \| over 1 distinct CNasBackup: ShortTerm=5120000000 LongTerm= bytes') 'NAS-Backup-01 total: share-b threw, so only share-a counts'
# The archive case: short-term absent, long-term read with its repository, its own sample dump.
Assert-True ($p -match 'Name=NAS-Archive-01 \[[^\]]*\] JobId=e4600000-0000-0000-0000-000000000031 inJobs=True JobType=NasBackup JobName=Job-NAS-Archive-01 ShortTermRepository=Vault-Archive-01 \(e4600000-0000-0000-0000-000000000030\)') 'archive backup names its job and Vault Archive repository'
Assert-True ($p -match 'newest point e4600000-0000-0000-0000-000000000035 2026-11-04T01:00:00: CNasBackup Id=e4600000-0000-0000-0000-000000000033 \[[^\]]*\] RepositoryId= \| ShortTerm <null> \| LongTerm \[[^\]]*\] DataSize=4000000000 MetaSize=780000000 RepositoryId=e4600000-0000-0000-0000-000000000030 \(Vault-Archive-01\) \| CNasBackupPoint ProtectedSize=6000000000') 'archive point reads its long-term size and repository'
Assert-True ($p -match '   total, newest point per share: ShortTerm= LongTerm=4780000000 bytes \| over 1 distinct CNasBackup: ShortTerm= LongTerm=4780000000 bytes') 'archive backup total'
Assert-True ($p -match '-- sample of kind \[NasBackup\|ShortTerm=True LongTerm=False\]') 'short-term kind sampled'
Assert-True ($p -match '-- sample of kind \[NasBackup\|ShortTerm=False LongTerm=True\]') 'long-term-only kind sampled'
Assert-True ($p -match '-- sample of kind \[\|no points\]') 'backup with no points sampled'
Assert-True ($p -match '-- LongTerm\.Info ') 'probe dumps the long-term Info'
Assert-True ($p -notmatch "Probe section '[^']+' failed") 'no probe section failed'

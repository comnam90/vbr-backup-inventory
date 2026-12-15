# The NasBackups scenario (#46): the probe lists every NAS backup with its job, repositories and
# points, reads the newest and oldest point of each share through the SDK, reads the size per
# repository for each share, and one share that throws doesn't stop the section.
# Runs inside tests/Test-Collector.ps1 with $run (Get-MockRun) and $ids (MockIds.ps1).

$p = $run.Probe
Assert-True ($p -match '==== NAS: Get-VBRUnstructuredBackup returned 7 backups; Get-VBRUnstructuredBackupRestorePoint \(no -Backup\) returned 12 points') 'probe counts NAS backups and points'
Assert-True ($p -match ('== NAS backup Id=e4600000-0000-0000-0000-000000000001 Name=NAS-Backup-01 \[[^\]]*\] JobId={0} inJobs=True JobType=NasBackup JobName=Job-NAS-01 ShortTermRepository=Repo-Local-01 \({1}\) LongTermRepository= \(\) JobTargetRepositoryId=a1000000-0000-0000-0000-0000000000fd \(\) IsEncrypted=False CreationTime=2026-10-01T01:00:00 LastRestorePointCreationTime=2026-11-03T01:00:00 listedByGetVBRBackup=False \| points=4 shares=2' -f $ids.JobNas, $ids.RepoLocal)) 'NAS backup line names its job and repositories and counts points and shares'
Assert-True ($p -match '== NAS backup Id=e4600000-0000-0000-0000-000000000002 Name=NAS-Copy-01 \[[^\]]*\] JobId=e4600000-0000-0000-0000-000000000003 inJobs=False JobType= JobName= ShortTermRepository= \(\) LongTermRepository= \(\) JobTargetRepositoryId= \(\) IsEncrypted=True CreationTime=2026-10-02T01:00:00 LastRestorePointCreationTime= listedByGetVBRBackup=False \| points=0 shares=0') 'NAS backup with an unknown job and no points'
Assert-True ($p -match [regex]::Escape("share '\\nas-01\share-a': 3 points")) 'share-a line'
Assert-True ($p -match 'newest point e4600000-0000-0000-0000-000000000022 2026-11-03T01:00:00: CNasBackup Id=e4600000-0000-0000-0000-000000000010 \[[^\]]*\] RepositoryId= \| ShortTerm \[[^\]]*\] DataSize=5000000000 MetaSize=120000000 RepositoryId= \| LongTerm <null> \| CNasBackupPoint ProtectedSize=9100000000') 'newest point of share-a read through the SDK'
Assert-True ($p -match 'oldest point e4600000-0000-0000-0000-000000000021 2026-11-01T01:00:00: CNasBackup Id=e4600000-0000-0000-0000-000000000010 \[[^\]]*\] RepositoryId= \| ShortTerm \[[^\]]*\] DataSize=5000000000 MetaSize=120000000 RepositoryId= \| LongTerm <null> \| CNasBackupPoint ProtectedSize=9000000000') 'oldest point of share-a reads the same short-term size'
Assert-True ($p -notmatch 'point e4600000-0000-0000-0000-000000000023') 'a middle point is not read through the SDK'
Assert-True (([regex]::Matches($p, 'newest point e4600000-0000-0000-0000-000000000022 ')).Count -eq 1) 'a sampled point gets one compact line'
Assert-True ($p -match ('       GetSizeByRepository: a1000000-0000-0000-0000-0000000000fd \(\)=0; {0} \(Repo-Local-01\)=5120000000; {1} \(Repo-Copy-01\)=0' -f $ids.RepoLocal, $ids.RepoCopy)) 'share-a size per repository: job target, short-term repository, cache'
Assert-True ($p -match 'newest point e4600000-0000-0000-0000-000000000024 2026-11-03T02:00:00: GetByNasPointId threw: .*Unable to find repository id.* \| ShortTerm <null> \| LongTerm <null> \| CNasBackupPoint ProtectedSize=100') 'a share that throws is reported, not fatal'
Assert-True ($p -match 'CNasBackup\.GetNasBackupShortTerm\(\) = ') 'probe calls the short-term query'
Assert-True ($p -match 'CNasBackup\.GetNasBackupLongTerm\(\) = <threw> .*is not found') 'GetNasBackupLongTerm throws where there is no long-term part'
Assert-True ($p -match 'CNasBackup\.FindNasBackupLongTerm\(\) = <null>') 'FindNasBackupLongTerm returns null'
Assert-True ($p -match '-- ShortTerm\.Info ') 'probe dumps the short-term Info'
Assert-True ($p -match '-- ShortTerm\.GetNasBackupTermExtentInfo\(\): 1 items') 'probe dumps the extents of a sampled short-term part'
# The extent's Info gets its own heading (#53): dumped straight after the extent, its DataSize read
# as the extent's own, which reads empty.
Assert-True ($p -match '(?m)^-- extent \(.*\)\r?\n(?:.*\r?\n)+?-- extent\.Info \(') 'the extent Info dump has its own heading'
Assert-True ($p -match '   point members: .*ServerName') 'probe lists the point members'
Assert-True ($p -match '   total, newest point per share: ShortTerm=5120000000 LongTerm= bytes \| over 1 distinct CNasBackup: ShortTerm=5120000000 LongTerm= bytes') 'NAS-Backup-01 total: share-b threw, so only share-a counts'
# The archive case: a short-term part on the archive repository, with two extents.
Assert-True ($p -match 'Name=NAS-Archive-01 \[[^\]]*\] JobId=e4600000-0000-0000-0000-000000000031 inJobs=True JobType=NasBackup JobName=Job-NAS-Archive-01 ShortTermRepository=Vault-Archive-01 \(e4600000-0000-0000-0000-000000000030\)') 'archive backup names its job and Vault Archive repository'
Assert-True ($p -match 'newest point e4600000-0000-0000-0000-000000000035 2026-11-04T01:00:00: CNasBackup Id=e4600000-0000-0000-0000-000000000033 \[[^\]]*\] RepositoryId= \| ShortTerm \[[^\]]*\] DataSize=3000000000 MetaSize=500000000 RepositoryId= \| LongTerm <null> \| CNasBackupPoint ProtectedSize=6000000000') 'archive point reads its short-term size'
Assert-True ($p -match ('       GetSizeByRepository: e4600000-0000-0000-0000-000000000030 \(Vault-Archive-01\)=3400000000; {0} \(Repo-Copy-01\)=60000000' -f $ids.RepoCopy)) 'archive size per repository, with the cache and the extent repositories de-duplicated'
Assert-True ($p -match '   total, newest point per share: ShortTerm=3500000000 LongTerm= bytes \| over 1 distinct CNasBackup: ShortTerm=3500000000 LongTerm= bytes') 'archive backup total'
Assert-True ($p -match '-- sample of kind \[NasBackup\|ShortTerm=True LongTerm=False\]') 'short-term kind sampled'
Assert-True ($p -match '-- sample of kind \[\|no points\]') 'backup with no points sampled'
Assert-True ($p -match '==== NAS: points read backup by backup: 12 \(no -Backup: 12 points\)') 'probe compares the two point counts'
# Every share's extents, one compact line (#53): DataSize and ContainsData read from the extent's
# Info, since on the extent itself DataSize read empty (13.2.0.193).
Assert-True ($p -match ('       extents: {0} \(Repo-Copy-01\) DataSize=4000000000 ContainsData=True' -f $ids.RepoCopy)) 'the orphaned copy extent line reads DataSize and ContainsData from Info'
Assert-True ($p -match ('       extents: e4600000-0000-0000-0000-000000000030 \(Vault-Archive-01\) DataSize=3000000000 ContainsData=True; {0} \(Repo-Copy-01\) DataSize=0 ContainsData=False' -f $ids.RepoCopy)) 'the archive share lists both its extents'
Assert-True ($p -match '       extents: none') 'a share with no extent says so'
Assert-True ($p -notmatch "Probe section '[^']+' failed") 'no probe section failed'
# Info.CreationTimeUtc and its Kind on a sampled point (#55), for the lab run to settle which Kind the SDK returns.
Assert-True ($p -match 'newest point e4600000-0000-0000-0000-000000000022 .*CNasBackupPoint ProtectedSize=9100000000 Info\.CreationTimeUtc=2026-11-03T04:17:00 Kind=Utc') 'the probe shows a point''s Info.CreationTimeUtc and its Kind'
Assert-True ($p -match 'newest point e4600000-0000-0000-0000-000000000035 .*Info\.CreationTimeUtc=2026-11-04T04:17:00 Kind=Unspecified') 'the probe shows an Unspecified Kind'

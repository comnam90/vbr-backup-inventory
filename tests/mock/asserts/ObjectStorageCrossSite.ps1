# ObjectStorageRestorePoints_*.csv when ObjectId + CreationTimeUtc alone can't place a point
# (#100, scenario ObjectStorageCrossSite). Each point takes its SOBR from the object storage
# backup that -Backup returns it under, and its extent from that SOBR's tier.
# Runs inside tests/Test-Collector.ps1 with $run and $ids.

Assert-Equal 4 $run.ObjectStore.Count 'ObjectStorageRestorePoints row count'
# Same ObjectId + time on SOBR-Main and SOBR-Vault, both offloaded: each goes to its own SOBR's row.
Assert-Row (Find-Row $run.ObjectStore 'Id' $ids.OsPointCap) ([ordered]@{
    Tier = 'Capacity'; SobrName = 'SOBR-Main'; RepositoryName = 'Cap-Object-01'; RepositoryId = $ids.CapExtent
    MatchedRestorePointId = $ids.PointAppFull; JobName = 'Job-VM-Daily'
}) 'source point on SOBR-Main'
Assert-Row (Find-Row $run.ObjectStore 'Id' $ids.OsPointCross) ([ordered]@{
    Tier = 'Capacity'; SobrName = 'SOBR-Vault'; RepositoryName = 'Vault-Cap-01'; RepositoryId = $ids.VaultCapExtent
    MatchedRestorePointId = $ids.PointCrossCopy; JobName = (Find-Row $run.Rp 'RestorePointId' $ids.PointCrossCopy).JobName
}) 'its backup copy on SOBR-Vault'
# Held only on object storage: no row to match, but the SOBR and extent still come from its backup.
Assert-Row (Find-Row $run.ObjectStore 'Id' $ids.OsPointOnly) ([ordered]@{
    Tier = 'Capacity'; SobrName = 'SOBR-Main'; RepositoryName = 'Cap-Object-01'; MatchedRestorePointId = ''
}) 'point only on object storage'

# The probe's object storage backup section: per-backup counts add up, no point under two backups.
Assert-True ($run.Probe -match 'Object storage points: 4 unfiltered, 4 under -Backup, 0 under more than one backup, 4 placed by -Backup') 'probe sums the -Backup counts'
Assert-True ($run.Probe -match 'Object storage backup b1000000-0000-0000-0000-000000000a02: RepositoryId a1000000-0000-0000-0000-000000000020 \(SOBR\)') 'probe names the kind of the backup repository'
# The log says why the one unmatched row stayed unmatched.
Assert-True (($run.Log -join "`n") -match '1 capacity/archive tier point left without a MatchedRestorePointId: 1 no RestorePoints row at its ObjectId and time\.') 'log explains the unmatched row'

# The joins tool on this run (#100 retro): every row has a SOBR, and the unmatched row is the point
# held only on object storage. A copy with one SobrName blanked shows the #100 symptom as a miss.
$osJoins = Join-Path $work 'os-joins.console.txt'
Assert-Equal 0 (Invoke-ChildScript (Join-Path $root 'tools/Test-ProbeRunJoins.ps1') @('-Path', $out) $osJoins) 'Test-ProbeRunJoins exits 0 on the object storage run'
$oj = Get-Content $osJoins -Raw
Assert-True ($oj -match 'ObjectStorage rows with no SobrName\s+0 of 4 miss') 'joins tool: every object storage row has a SOBR'
Assert-True ($oj -match 'ObjectStorage SobrName = RP RepositoryName\s+0 of 3 miss') 'joins tool: each matched row''s SOBR is its point''s repository'
Assert-True ($oj -match '(?m)^ObjectStorage rows with no matched point\s+1 of 4\s*$') 'joins tool: one unmatched row'
Assert-True ($oj -match '(?m)^\s+1  no RestorePoints row at its ObjectId and time') 'joins tool: the unmatched row''s reason'
$osMut = Join-Path $work 'os-no-sobr'
Copy-Item -LiteralPath $out -Destination $osMut -Recurse
$osFile = @(Get-ChildItem -LiteralPath $osMut -Filter 'ObjectStorageRestorePoints_*.csv')[0].FullName
$osCsvArgs = @{ Encoding = 'UTF8' }
if ($PSVersionTable.PSVersion.Major -lt 6) { $osCsvArgs.NoTypeInformation = $true }
$osRowsMut = @(Import-Csv -LiteralPath $osFile)
($osRowsMut | Where-Object { $_.Id -eq $ids.OsPointCross }).SobrName = ''
$osRowsMut | Export-Csv -LiteralPath $osFile @osCsvArgs
$osMutOut = Join-Path $work 'os-no-sobr-joins.console.txt'
[void](Invoke-ChildScript (Join-Path $root 'tools/Test-ProbeRunJoins.ps1') @('-Path', $osMut) $osMutOut)
Assert-True ((Get-Content $osMutOut -Raw) -match 'ObjectStorage rows with no SobrName\s+1 of 4 miss') 'joins tool: a row with no SOBR is a miss'

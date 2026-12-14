# Repositories_*.csv: one row per repository, SOBR and extent.
# Runs inside tests/Test-Collector.ps1 with $run (Get-MockRun) and $ids (MockIds.ps1).

Assert-HeaderStartsWith $run.Files.Repo @('Kind', 'Name', 'Id', 'Type', 'Sobr') 'Repositories'
Assert-Equal 6 $run.Repo.Count 'Repositories row count'

Assert-Row (Find-Row $run.Repo 'Id' $ids.RepoLocal) ([ordered]@{ Kind = 'Repository'; Name = 'Repo-Local-01'; Type = 'WinLocal'; Sobr = $null }) 'simple repository'
Assert-Row (Find-Row $run.Repo 'Id' $ids.RepoCopy) ([ordered]@{ Kind = 'Repository'; Name = 'Repo-Copy-01'; Type = 'LinuxHardened'; Sobr = $null }) 'copy target repository'
Assert-Row (Find-Row $run.Repo 'Id' $ids.Sobr) ([ordered]@{ Kind = 'SOBR'; Name = 'SOBR-Main'; Type = 'ScaleOut'; Sobr = 'SOBR-Main' }) 'SOBR'
Assert-Row (Find-Row $run.Repo 'Id' $ids.PerfExtent) ([ordered]@{ Kind = 'PerformanceExtent'; Name = 'Extent-Perf-01'; Type = 'WinLocal'; Sobr = 'SOBR-Main' }) 'performance extent'
Assert-Row (Find-Row $run.Repo 'Id' $ids.CapExtent) ([ordered]@{ Kind = 'CapacityExtent'; Name = 'Cap-Object-01'; Type = 'AmazonS3'; Sobr = 'SOBR-Main' }) 'capacity extent'
Assert-Row (Find-Row $run.Repo 'Id' $ids.ArchExtent) ([ordered]@{ Kind = 'ArchiveExtent'; Name = 'Arch-Glacier-01'; Type = 'AmazonS3Glacier'; Sobr = 'SOBR-Main' }) 'archive extent'

# Repositories_*.csv on VBR 12 (scenario vbr12): the SOBR has no archive copy/move policy
# properties, so ArchiveTierCopy/ArchiveTierMove are empty even with the archive tier on.
# Runs inside tests/Test-Collector.ps1 with $run (Get-MockRun) and $ids (MockIds.ps1).

Assert-Row (Find-Row $run.Repo 'Id' $ids.Sobr) ([ordered]@{
    Kind = 'SOBR'; CapacityTierEnabled = 'True'; CapacityTierCopy = 'True'; CapacityTierMove = 'False'
    ArchiveTierEnabled = 'True'; ArchiveTierCopy = $null; ArchiveTierMove = $null; ArchiveOlderThanDays = '30'
}) 'VBR 12 SOBR with the archive tier on'
Assert-Row (Find-Row $run.Repo 'Id' $ids.SobrVault) ([ordered]@{
    Kind = 'SOBR'; ArchiveTierEnabled = 'False'; ArchiveTierCopy = $null; ArchiveTierMove = $null; ArchiveOlderThanDays = $null
}) 'VBR 12 SOBR with the archive tier off'

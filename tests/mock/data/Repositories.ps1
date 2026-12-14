# Mock data: repositories, the scale-out repository and its extents (Repositories_*.csv).
# SOBR-Main: performance extent Extent-Perf-01, capacity extent Cap-Object-01, archive extent
# Arch-Glacier-01. Capacity and archive extent Ids equal their repository Ids (sdk notes).

function New-MockRepository {
    param([string]$Id, [string]$Name, [string]$Type, [hashtable]$Extra)
    $r = [pscustomobject][ordered]@{ Id = [guid]$Id; Name = $Name; Type = $Type }
    if ($Extra) { foreach ($k in $Extra.Keys) { $r | Add-Member -NotePropertyName $k -NotePropertyValue $Extra[$k] -Force } }
    Add-MockMethod $r 'GetImmutabilitySettings' { [pscustomobject]@{ IsEnabled = $false; IntervalDays = 7; ImmutabilityMode = 'RepositorySettings' } }
    $r
}

$global:MockVbr.Repositories.Add((New-MockRepository $ids.RepoLocal 'Repo-Local-01' 'WinLocal'))
$global:MockVbr.Repositories.Add((New-MockRepository $ids.RepoCopy 'Repo-Copy-01' 'LinuxHardened'))

$perfRepo = New-MockRepository $ids.PerfExtentRepo 'Extent-Perf-01' 'WinLocal'
$perfExtent = [pscustomobject][ordered]@{ Id = [guid]$ids.PerfExtent; Name = 'Extent-Perf-01'; Repository = $perfRepo; Status = 'Normal' }
$sobr = [pscustomobject][ordered]@{
    Id                 = [guid]$ids.Sobr
    Name               = 'SOBR-Main'
    Extent             = @($perfExtent)
    EnableCapacityTier = $true
    ArchiveTierEnabled = $true
}
$global:MockVbr.ScaleOut.Add($sobr)

$capRepo = New-MockRepository $ids.CapExtent 'Cap-Object-01' 'AmazonS3'
$global:MockVbr.CapacityExtents[$ids.Sobr] = @(New-MockObject ([ordered]@{ Id = [guid]$ids.CapExtent; Repository = $capRepo; Status = 'Normal' }))

$archRepo = New-MockRepository $ids.ArchExtent 'Arch-Glacier-01' 'AmazonS3Glacier' @{ ArchiveType = 'AmazonS3Glacier' }
$global:MockVbr.ArchiveExtents[$ids.Sobr] = @(New-MockObject ([ordered]@{ Id = [guid]$ids.ArchExtent; Repository = $archRepo; Status = 'Normal' }))

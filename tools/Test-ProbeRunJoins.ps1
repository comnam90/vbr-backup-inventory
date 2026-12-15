<#
.SYNOPSIS
    Checks that a collector run's files join up, and prints what doesn't, without names.

.DESCRIPTION
    Every join docs/reading-the-export.md lists, checked on one run:
      - RestorePoints PointBackupId and BackupId, StorageFiles BackupId, and Backups
        ParentBackupId each find a Backups row
      - RestorePoints and Backups RepositoryName each find a Repositories row
      - Jobs TargetRepositoryId finds a Repositories row
      - every Jobs row has backups, through Backups JobId, OwnJobId, OwnParentJobId,
        LinkedJobId or PolicyId
    It prints a count for each and, for jobs with no backups, their job types (VBR's own
    labels), which is enough to tell the expected (NAS, tape, snapshot-only policies) from a
    gap. Missing columns of older runs are skipped with a note.

.PARAMETER Path
    A run's zip or folder.

.EXAMPLE
    pwsh -NoProfile -File tools/Test-ProbeRunJoins.ps1 -Path lab-runs/lab-v11.zip
#>
[CmdletBinding()]
param([Parameter(Mandatory = $true)][string]$Path)
$ErrorActionPreference = 'Stop'

$item = Get-Item -LiteralPath $Path
$dir = $item.FullName
if (-not $item.PSIsContainer) {
    $dir = Join-Path ([IO.Path]::GetTempPath()) ('probe-run-' + [IO.Path]::GetFileNameWithoutExtension($item.Name) + '-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
    New-Item -ItemType Directory -Path $dir | Out-Null
    Expand-Archive -LiteralPath $item.FullName -DestinationPath $dir
}
function Csv([string]$Kind) {
    $f = Get-ChildItem -LiteralPath $dir -Recurse -Filter "${Kind}_*.csv" | Select-Object -First 1
    if ($f) { @(Import-Csv -LiteralPath $f.FullName) } else { @() }
}
function Has($rows, [string]$Col) { $rows.Count -gt 0 -and $null -ne $rows[0].PSObject.Properties[$Col] }
function Set-Of($rows, [string[]]$Cols) {
    $h = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    foreach ($c in $Cols) { if (Has $rows $c) { foreach ($r in $rows) { if ($r.$c) { [void]$h.Add([string]$r.$c) } } } }
    , $h
}

$b = Csv 'Backups'; $rp = Csv 'RestorePoints'; $sf = Csv 'StorageFiles'; $j = Csv 'Jobs'; $repo = Csv 'Repositories'
$bkIds = Set-Of $b @('BackupId')
$repoNames = Set-Of $repo @('Name')
$repoIds = Set-Of $repo @('Id')
$gaps = 0

function Report([string]$What, $rows, [string]$Col, $Set) {
    if ($rows.Count -eq 0) { Write-Output ('{0,-46} no rows' -f $What); return }
    if (-not (Has $rows $Col)) { Write-Output ('{0,-46} skipped (no {1} column, an older run)' -f $What, $Col); return }
    $filled = @($rows | Where-Object { $_.$Col })
    $miss = @($filled | Where-Object { -not $Set.Contains([string]$_.$Col) })
    $script:gaps += $miss.Count
    Write-Output ('{0,-46} {1} of {2} miss' -f $What, $miss.Count, $filled.Count)
}
Report 'RestorePoints.PointBackupId -> Backups' $rp 'PointBackupId' $bkIds
Report 'RestorePoints.BackupId -> Backups' $rp 'BackupId' $bkIds
Report 'StorageFiles.BackupId -> Backups' $sf 'BackupId' $bkIds
Report 'Backups.ParentBackupId -> Backups' $b 'ParentBackupId' $bkIds
Report 'RestorePoints.RepositoryName -> Repositories' $rp 'RepositoryName' $repoNames
Report 'Backups.RepositoryName -> Repositories' $b 'RepositoryName' $repoNames
Report 'Jobs.TargetRepositoryId -> Repositories' $j 'TargetRepositoryId' $repoIds

$joinCols = @('JobId', 'OwnJobId', 'OwnParentJobId', 'LinkedJobId', 'PolicyId')
$present = @($joinCols | Where-Object { Has $b $_ })
$jobKeys = Set-Of $b $present
$noBackups = @($j | Where-Object { -not $jobKeys.Contains([string]$_.JobId) })
Write-Output ('{0,-46} {1} of {2} have none (joined on {3})' -f 'Jobs with backups', $noBackups.Count, $j.Count, ($present -join ', '))
foreach ($g in @($noBackups | Group-Object { $t = $_.JobType; if ($_.PSObject.Properties['JobTypeName'] -and $_.JobTypeName) { $t += ' / ' + $_.JobTypeName }; $t } | Sort-Object Count -Descending)) {
    Write-Output ('  {0,3}  {1}' -f $g.Count, $g.Name)
}
Write-Output ''
Write-Output "Test-ProbeRunJoins: $gaps row(s) that don't join; $($noBackups.Count) job(s) with no backups (read their types above)."

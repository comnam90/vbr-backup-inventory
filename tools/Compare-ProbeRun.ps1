<#
.SYNOPSIS
    Diffs two collector runs of the same server, row by row, without printing names.

.DESCRIPTION
    For a rerun after a collector change: which rows each CSV gained, lost or changed, and
    which columns changed and how. Rows are keyed by their Id column (BackupId, RestorePointId,
    JobId, Id, StorageId), or NasStorage's ShareBackupId + RepositoryId, so a reordered file reads
    as unchanged.

    Columns that move between runs on their own (times, ages, sizes and space) are left out
    unless -IncludeVolatile is given; -IncludeSizes brings back only the size and space
    columns, for a quick rerun where sizes should hold and times always move. A column only one run has is reported once, as added or
    removed, and left out of the row diff.

    Name-like values (server, job, backup, workload, repository, host, path), GUIDs and
    quoted strings are masked, so the output can be quoted. Flags, counts, types, states and
    formats print as they are, since they are what a rerun checks. Read the CSVs for the
    names behind a row.

.PARAMETER Before
    The earlier run: a zip or a folder.

.PARAMETER After
    The later run: a zip or a folder.

.PARAMETER IncludeVolatile
    Also compare time, age, size and space columns.

.PARAMETER IncludeSizes
    Also compare size and space columns (BackupSizeBytes, UsedBytes, ...), but not times.

.PARAMETER MaxRows
    The most changed rows printed per CSV. Default 10.

.EXAMPLE
    pwsh -NoProfile -File tools/Compare-ProbeRun.ps1 -Before lab-runs/lab-v9.zip -After lab-runs/lab-v10.zip
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][string]$Before,
    [Parameter(Mandatory = $true)][string]$After,
    [switch]$IncludeVolatile,
    [switch]$IncludeSizes,
    [int]$MaxRows = 10
)
$ErrorActionPreference = 'Stop'

function Open-Run([string]$Path) {
    $item = Get-Item -LiteralPath $Path
    if ($item.PSIsContainer) { return $item.FullName }
    $dir = Join-Path ([IO.Path]::GetTempPath()) ('probe-run-' + [IO.Path]::GetFileNameWithoutExtension($item.Name) + '-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
    New-Item -ItemType Directory -Path $dir | Out-Null
    Expand-Archive -LiteralPath $item.FullName -DestinationPath $dir
    $dir
}
function Get-Csvs([string]$Dir) {
    $map = [ordered]@{}
    foreach ($f in @(Get-ChildItem -LiteralPath $Dir -Recurse -Filter '*.csv' | Sort-Object Name)) {
        $kind = $f.Name -replace '_.*$', ''
        if (-not $map.Contains($kind)) { $map[$kind] = @(Import-Csv -LiteralPath $f.FullName) }
    }
    $map
}

$nameColumn = '(Name|Names|Server|Host|Path|Folder|Fqdn|Dns)$'
$typeColumn = '(TypeName|Type|Kind)$'
$timeColumn = '(Time|Date|Utc|Last|Next|Age)'
$sizeColumn = '(Bytes|Size|Space|Free|Used|Capacity|Gb|GB)'
# Most specific first: an object storage point has both Id and BackupId, and Id is the row's own.
# A key is one or more columns whose values together name one row: a NasStorage row is one share
# on one repository, and its BackupId repeats on every share and repository (#54).
$keyColumns = @(@('RestorePointId'), @('StorageId'), @('Id'), @('ShareBackupId', 'RepositoryId'), @('BackupId'), @('JobId'))

function Hide-Value([string]$Column, [string]$Value) {
    if ([string]::IsNullOrEmpty($Value)) { return '(empty)' }
    if ($Column -match $nameColumn -and $Column -notmatch $typeColumn) { return '<name>' }
    $v = [regex]::Replace($Value, '[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}', '<id>')
    $v = [regex]::Replace($v, "'[^']*'", "'<name>'")
    if ($v.Length -gt 60) { $v = $v.Substring(0, 57) + '...' }
    $v
}

$a = Get-Csvs (Open-Run $Before)
$b = Get-Csvs (Open-Run $After)
$total = 0
foreach ($kind in @(@($a.Keys) + @($b.Keys) | Select-Object -Unique)) {
    $ra = @(if ($a.Contains($kind)) { $a[$kind] })
    $rb = @(if ($b.Contains($kind)) { $b[$kind] })
    $colsA = @(if ($ra.Count) { $ra[0].PSObject.Properties.Name })
    $colsB = @(if ($rb.Count) { $rb[0].PSObject.Properties.Name })
    $common = @($colsB | Where-Object { $colsA -contains $_ })
    $cols = @($common | Where-Object { $IncludeVolatile -or ($_ -notmatch $timeColumn -and ($IncludeSizes -or $_ -notmatch $sizeColumn)) })
    $key = $null
    foreach ($kc in $keyColumns) { if (@($kc | Where-Object { $common -notcontains $_ }).Count -eq 0) { $key = $kc; break } }

    # Rows by key; rows sharing a key (or with no key column) are keyed by their whole content.
    function Index($rows) {
        $h = @{}
        foreach ($r in $rows) {
            $vals = @($cols | ForEach-Object { [string]$r.$_ })
            $kv = @(foreach ($c in @($key)) { if ($c) { [string]$r.$c } })
            $k = if ($key -and @($kv | Where-Object { -not $_ }).Count -eq 0) { $kv -join '|' } else { $vals -join '|' }
            while ($h.ContainsKey($k)) { $k += '+' }
            $h[$k] = $r
        }
        $h
    }
    $ia = Index $ra; $ib = Index $rb
    $added = @($ib.Keys | Where-Object { -not $ia.ContainsKey($_) })
    $removed = @($ia.Keys | Where-Object { -not $ib.ContainsKey($_) })
    $changed = New-Object System.Collections.Generic.List[object]
    foreach ($k in @($ib.Keys | Where-Object { $ia.ContainsKey($_) })) {
        $diffs = @(foreach ($c in $cols) {
            $x = [string]$ia[$k].$c; $y = [string]$ib[$k].$c
            if ($x -cne $y) { '{0}: {1} -> {2}' -f $c, (Hide-Value $c $x), (Hide-Value $c $y) }
        })
        if ($diffs.Count) { $changed.Add($diffs) }
    }
    $total += $added.Count + $removed.Count + $changed.Count
    Write-Output ('{0}: {1} -> {2} rows; {3} changed, {4} added, {5} removed (key {6})' -f $kind, $ra.Count, $rb.Count, $changed.Count, $added.Count, $removed.Count, $(if ($key) { @($key) -join '+' } else { 'whole row' }))
    foreach ($c in @($colsB | Where-Object { $colsA -notcontains $_ })) { Write-Output "  column added: $c" }
    foreach ($c in @($colsA | Where-Object { $colsB -notcontains $_ })) { Write-Output "  column removed: $c" }
    $n = 0
    foreach ($d in $changed) {
        if (++$n -gt $MaxRows) { Write-Output "  ... $($changed.Count - $MaxRows) more changed rows"; break }
        Write-Output ('  changed: ' + ($d -join '; '))
    }
}
Write-Output ''
$leftOut = if ($IncludeVolatile) { '' } elseif ($IncludeSizes) { ', time columns left out' } else { ', time/size/space columns left out' }
Write-Output "Compare-ProbeRun: $total row difference(s)$leftOut."

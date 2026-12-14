<#
.SYNOPSIS
    Summarises one collector run (a zip or a folder) without printing customer names.

.DESCRIPTION
    Reads the files one run of Get-VBRBackupInventory.ps1 writes and prints a short,
    masked summary:
      - the files found and each CSV's row count
      - the VBR build, and the backup server's OS type if the probe recorded it
      - probe sections that failed, with their messages
      - log lines by level, and WARNING/ERROR messages grouped by kind
      - job types and repository kinds, with counts
      - an index of probe sections: line number, count, masked header

    Masking replaces every name the run's own CSVs list (server, job, backup, workload,
    repository, host and path columns), the server name from the file names, GUIDs,
    32-digit hex ids, quoted strings, IPv4 addresses, Windows paths and lower-case DNS
    names with placeholders, so the summary can be quoted in an issue. It is a best effort: read anything quoted from
    the probe file itself before posting it.

    A zip is expanded into a new folder under -Destination (default: the system temp
    folder) and left there for follow-up reads; the summary prints its path.

.PARAMETER Path
    A run's .zip file, or the folder holding its Probe_*/Log_*/*.csv files.

.PARAMETER Destination
    Where a zip is expanded. Defaults to the system temp folder.

.EXAMPLE
    pwsh -NoProfile -File tools/Read-ProbeRun.ps1 -Path lab-runs/VbrBackupInventory_lab.zip
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][string]$Path,
    [string]$Destination = [System.IO.Path]::GetTempPath()
)

$ErrorActionPreference = 'Stop'
$item = Get-Item -LiteralPath $Path

if ($item.PSIsContainer) {
    $runDir = $item.FullName
} else {
    $runDir = Join-Path $Destination ('probe-run-' + [IO.Path]::GetFileNameWithoutExtension($item.Name) + '-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
    New-Item -ItemType Directory -Path $runDir | Out-Null
    Expand-Archive -LiteralPath $item.FullName -DestinationPath $runDir
}

$files = @(Get-ChildItem -LiteralPath $runDir -Recurse -File)
$probeFile = $files | Where-Object { $_.Name -like 'Probe_*.txt' } | Select-Object -First 1
$logFile = $files | Where-Object { $_.Name -like 'Log_*.txt' } | Select-Object -First 1

# Server name as it appears in the file names: <Kind>_<Server>_<yyyyMMdd>_<HHmmss>.<ext>
$serverNames = @($files | ForEach-Object {
    if ($_.BaseName -match '^[A-Za-z]+_(.+)_\d{8}_\d{6}$') { $Matches[1] }
} | Sort-Object -Unique)

# Every value in a name-like CSV column, longest first, as one alternation.
$knownNames = New-Object System.Collections.Generic.HashSet[string]
foreach ($csv in $files | Where-Object { $_.Extension -eq '.csv' }) {
    $rows = @(Import-Csv -LiteralPath $csv.FullName)
    if ($rows.Count -eq 0) { continue }
    $cols = @($rows[0].PSObject.Properties.Name | Where-Object { $_ -match '(Name|Names|Server|Host|Path|Folder|Fqdn|Dns|Sobr)$' })
    foreach ($r in $rows) {
        foreach ($c in $cols) {
            foreach ($v in ([string]$r.$c -split ';')) {
                $v = $v.Trim()
                # Skip flags and numbers that share a column with names (Sobr holds True/False).
                if ($v.Length -ge 3 -and $v -notmatch '^(True|False|None|Unknown|Yes|No|\d+)$') { [void]$knownNames.Add($v) }
            }
        }
    }
}
$namePattern = $null
if ($knownNames.Count -gt 0) {
    # Whole words only, so a name never masks part of a longer token.
    $alternation = (@($knownNames) | Sort-Object Length -Descending | ForEach-Object { [regex]::Escape($_) }) -join '|'
    $namePattern = New-Object regex ('(?<![A-Za-z0-9])(' + $alternation + ')(?![A-Za-z0-9])'), 'IgnoreCase'
}

function Hide-Names {
    param([string]$Text)
    if ($null -eq $Text) { return '' }
    $t = $Text
    foreach ($s in $serverNames) { $t = [regex]::Replace($t, [regex]::Escape($s), '<server>', 'IgnoreCase') }
    if ($namePattern) { $t = $namePattern.Replace($t, '<name>') }
    # VBR's own refusal text names the backup unquoted, and a refused backup has no CSV row.
    $t = [regex]::Replace($t, 'from backup .+?, because', 'from backup <name>, because')
    $t = [regex]::Replace($t, '[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}', '<id>')
    $t = [regex]::Replace($t, '\b[0-9a-fA-F]{32}\b', '<id>')
    $t = [regex]::Replace($t, "'[^']*'", "'<name>'")
    $t = [regex]::Replace($t, '"[^"]*"', '"<name>"')
    $t = [regex]::Replace($t, '\b\d{1,3}(\.\d{1,3}){3}\b', '<ip>')
    $t = [regex]::Replace($t, '\b[A-Za-z]:\\[^\s,;]*', '<path>')
    # Case-sensitive: DNS names are lower case in VBR; .NET type names (Veeam.Backup.Core) are not.
    $t = [regex]::Replace($t, '\b[a-z0-9-]+(\.[a-z0-9-]+)*\.[a-z]{2,}\b', '<host>')
    return $t
}

Write-Output ('Run folder: ' + $runDir)
Write-Output ''
Write-Output '== Files'
foreach ($f in $files | Sort-Object Name) {
    $kind = ($f.Name -split '_')[0]
    if ($f.Extension -eq '.csv') {
        $rows = @(Import-Csv -LiteralPath $f.FullName).Count
        Write-Output ('{0,-32} {1,8} rows' -f ($kind + $f.Extension), $rows)
    } else {
        Write-Output ('{0,-32} {1,8} lines' -f ($kind + $f.Extension), @(Get-Content -LiteralPath $f.FullName).Count)
    }
}

if ($probeFile) {
    $probe = @(Get-Content -LiteralPath $probeFile.FullName)
    Write-Output ''
    Write-Output '== Server'
    $build = $probe | Where-Object { $_ -match '^VBR build:' } | Select-Object -First 1
    Write-Output $(if ($build) { $build } else { 'VBR build: <not in probe file>' })
    $os = @($probe | Where-Object { $_ -match '^OsType\s*:' } | ForEach-Object { ($_ -split ':', 2)[1].Trim() } | Sort-Object -Unique)
    if ($os.Count -gt 0) { Write-Output ('OsType values: ' + ($os -join ', ')) }

    Write-Output ''
    Write-Output '== Failed probe sections'
    $failed = @($probe | Where-Object { $_ -match "^==== Probe section '.*' failed:" })
    if ($failed.Count -eq 0) { Write-Output 'none' } else { $failed | ForEach-Object { Hide-Names $_ } }

    Write-Output ''
    Write-Output '== Probe section index (first line, count, masked header)'
    $index = @{}
    $order = New-Object System.Collections.Generic.List[string]
    for ($i = 0; $i -lt $probe.Count; $i++) {
        if ($probe[$i] -notmatch '^==== ') { continue }
        $key = Hide-Names $probe[$i]
        if (-not $index.ContainsKey($key)) { $index[$key] = @{ First = $i + 1; Count = 0 }; $order.Add($key) }
        $index[$key].Count++
    }
    foreach ($k in $order) { Write-Output ('{0,6} x{1,-3} {2}' -f $index[$k].First, $index[$k].Count, $k) }
}

if ($logFile) {
    $log = @(Get-Content -LiteralPath $logFile.FullName)
    Write-Output ''
    Write-Output '== Log levels'
    $log | ForEach-Object { if ($_ -match '^\S+ \[([A-Z]+)\]') { $Matches[1] } } | Group-Object |
        Sort-Object Name | ForEach-Object { Write-Output ('{0,-8} {1}' -f $_.Name, $_.Count) }
    Write-Output ''
    Write-Output '== WARNING and ERROR lines by kind'
    $log | Where-Object { $_ -match '^\S+ \[(WARNING|ERROR)\] ' } |
        ForEach-Object { Hide-Names ($_ -replace '^\S+ ', '') } | Group-Object |
        Sort-Object Count -Descending | ForEach-Object { Write-Output ('{0,4} x {1}' -f $_.Count, $_.Name) }
}

$jobsCsv = $files | Where-Object { $_.Name -like 'Jobs_*.csv' } | Select-Object -First 1
if ($jobsCsv) {
    Write-Output ''
    Write-Output '== Job types (JobType | Source)'
    Import-Csv -LiteralPath $jobsCsv.FullName | ForEach-Object { '{0} | {1}' -f $_.JobType, $_.Source } |
        Group-Object | Sort-Object Name | ForEach-Object { Write-Output ('{0,4} x {1}' -f $_.Count, $_.Name) }
}
$repoCsv = $files | Where-Object { $_.Name -like 'Repositories_*.csv' } | Select-Object -First 1
if ($repoCsv) {
    Write-Output ''
    Write-Output '== Repository kinds (Kind | Type)'
    Import-Csv -LiteralPath $repoCsv.FullName | ForEach-Object { '{0} | {1}' -f $_.Kind, $_.Type } |
        Group-Object | Sort-Object Name | ForEach-Object { Write-Output ('{0,4} x {1}' -f $_.Count, $_.Name) }
}

<#
.SYNOPSIS
    Summarises one collector run (a zip or a folder) without printing customer names.

.DESCRIPTION
    Reads the files one run of Get-VBRBackupInventory.ps1 writes and prints a short,
    masked summary. When the run's collector isn't the working copy's, a NOTE line says so
    first, before anything is read from it:
      - the files found and each CSV's row count
      - the collector's fingerprint from the log, and which local version of
        scripts/Get-VBRBackupInventory.ps1 it matches: the working copy or a commit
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

    A zip is expanded into a folder under -Destination (default: the system temp
    folder) and left there for follow-up reads; the summary prints its path. The folder
    name comes from the zip's name, size and time, so a second read of the same zip
    reuses it instead of expanding it again.

    With -Section, prints only the probe sections whose header matches the pattern,
    masked like the summary: the way to read one section after the index named it.

.PARAMETER Path
    A run's .zip file, or the folder holding its Probe_*/Log_*/*.csv files. Without it, the
    newest .zip in -LabRuns.

.PARAMETER LabRuns
    Where to find the newest zip when -Path is left out. Defaults to the repo's lab-runs folder.

.PARAMETER Destination
    Where a zip is expanded. Defaults to the system temp folder.

.PARAMETER Section
    A regular expression matched against probe section headers (the '==== ' lines the
    index lists). Prints each matching section, header to the next header, masked,
    instead of the summary.

.PARAMETER MaxLines
    With -Section: the most lines to print. Default 300.

.EXAMPLE
    pwsh -NoProfile -File tools/Read-ProbeRun.ps1

    Reads the newest zip in lab-runs.

.EXAMPLE
    pwsh -NoProfile -File tools/Read-ProbeRun.ps1 -Path lab-runs/VbrBackupInventory_lab.zip

.EXAMPLE
    pwsh -NoProfile -File tools/Read-ProbeRun.ps1 -Path lab-runs/VbrBackupInventory_lab.zip -Section '^==== NAS'
#>
[CmdletBinding()]
param(
    [string]$Path,
    [string]$LabRuns,
    [string]$Destination = [System.IO.Path]::GetTempPath(),
    [string]$Section,
    [int]$MaxLines = 300
)

$ErrorActionPreference = 'Stop'
if ($Path) { $item = Get-Item -LiteralPath $Path }
else {
    # Set here, not as the parameter's default: Windows PowerShell 5.1 leaves $PSScriptRoot empty there.
    if (-not $LabRuns) { $LabRuns = Join-Path (Split-Path -Parent $PSScriptRoot) 'lab-runs' }
    $item = Get-ChildItem -LiteralPath $LabRuns -Filter '*.zip' -File -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 1
    if (-not $item) { Write-Error "No -Path given and no .zip in $LabRuns." }
}

if ($item.PSIsContainer) {
    $runDir = $item.FullName
} else {
    # Same zip (name, size, time) -> same folder, so a follow-up read skips the expand.
    $sha = [System.Security.Cryptography.SHA256]::Create()
    $stampBytes = [System.Text.Encoding]::UTF8.GetBytes(('{0}|{1}|{2}' -f $item.FullName, $item.Length, $item.LastWriteTimeUtc.Ticks))
    $tag = (-join ($sha.ComputeHash($stampBytes) | Select-Object -First 4 | ForEach-Object { $_.ToString('x2') }))
    $runDir = Join-Path $Destination ('probe-run-' + [IO.Path]::GetFileNameWithoutExtension($item.Name) + '-' + $tag)
    if (-not (Test-Path -LiteralPath (Join-Path $runDir '.expanded'))) {
        if (Test-Path -LiteralPath $runDir) { Remove-Item -LiteralPath $runDir -Recurse -Force }
        New-Item -ItemType Directory -Path $runDir | Out-Null
        Expand-Archive -LiteralPath $item.FullName -DestinationPath $runDir
        Set-Content -LiteralPath (Join-Path $runDir '.expanded') -Value $item.FullName
    }
}

$files = @(Get-ChildItem -LiteralPath $runDir -Recurse -File | Where-Object { $_.Name -ne '.expanded' })
$probeFile = $files | Where-Object { $_.Name -like 'Probe_*.txt' } | Select-Object -First 1
$logFile = $files | Where-Object { $_.Name -like 'Log_*.txt' } | Select-Object -First 1

# The collector's fingerprint as the collector computes it: SHA-256 of the text, line endings LF,
# trimmed (a pasted function's body differs from the file only in outer whitespace).
function Get-TextFingerprint([string]$Text) {
    $bytes = [System.Text.Encoding]::UTF8.GetBytes((($Text -replace "`r`n", "`n").Trim()))
    (Get-FileHash -InputStream (New-Object System.IO.MemoryStream (, $bytes)) -Algorithm SHA256).Hash.Substring(0, 12).ToLowerInvariant()
}
# Which local version of the collector wrote the run: the working copy, else the newest of the
# last 200 commits that touched it. Runs from before the fingerprint have no log line.
function Get-CollectorMatch {
    $line = if ($logFile) { @(Get-Content -LiteralPath $logFile.FullName | Where-Object { $_ -match 'Collector fingerprint: ' }) | Select-Object -First 1 } else { $null }
    if (-not $line) { return 'No fingerprint in the log (a run from before it was logged).' }
    $fp = ([regex]::Match($line, 'Collector fingerprint: (\S+) \((.*)\)')).Groups
    $hash = $fp[1].Value; $how = $fp[2].Value
    if ($hash -notmatch '^[0-9a-f]{12}$') { return "Fingerprint: $hash ($how)." }
    $repoRoot = Split-Path -Parent $PSScriptRoot
    $rel = 'scripts/Get-VBRBackupInventory.ps1'
    $local = Join-Path $repoRoot $rel
    if ((Test-Path -LiteralPath $local) -and (Get-TextFingerprint ([IO.File]::ReadAllText($local))) -eq $hash) { return "Fingerprint $hash ($how): matches the working copy of $rel." }
    $commits = @(git -C $repoRoot log -n 200 --format='%h %s' -- $rel 2>$null)
    foreach ($c in $commits) {
        $sha = ($c -split ' ', 2)[0]
        $text = (git -C $repoRoot show "${sha}:$rel" 2>$null) -join "`n"
        if ($text -and (Get-TextFingerprint ($text + "`n")) -eq $hash) { return "Fingerprint $hash ($how): matches commit $c." }
    }
    return "Fingerprint $hash ($how): matches no local version (edited, pasted as a function, or from a branch not here)."
}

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

if (-not $item.PSIsContainer) { Write-Output ('Run: {0}, written {1}' -f $item.Name, $item.LastWriteTime.ToString('yyyy-MM-dd HH:mm')) }
Write-Output ('Run folder: ' + $runDir)
$collectorMatch = Get-CollectorMatch
if ($collectorMatch -notmatch 'matches the working copy') { Write-Output "NOTE: this run is not from the working copy's collector. $collectorMatch" }
Write-Output ''

if ($Section) {
    if (-not $probeFile) { Write-Output 'No Probe_*.txt in this run.'; return }
    $probe = @(Get-Content -LiteralPath $probeFile.FullName)
    $printed = 0
    $hits = 0
    $inside = $false
    for ($i = 0; $i -lt $probe.Count; $i++) {
        if ($probe[$i] -match '^==== ') {
            $inside = $probe[$i] -match $Section
            if ($inside) { $hits++; Write-Output ('-- line {0}' -f ($i + 1)) }
        }
        if (-not $inside) { continue }
        if ($printed -ge $MaxLines) { Write-Output "... stopped at -MaxLines $MaxLines"; break }
        Write-Output (Hide-Names $probe[$i])
        $printed++
    }
    if ($hits -eq 0) { Write-Output "No probe section header matches '$Section'. Run without -Section for the index." }
    return
}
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
    Write-Output '== Collector'
    Write-Output $collectorMatch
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

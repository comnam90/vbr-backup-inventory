<#
.SYNOPSIS
    Fails when text about to be published holds a name or a figure from a lab or customer run.

.DESCRIPTION
    The repo is public: commit messages, PR and issue text are as public as the code. This
    reads every collector run in -LabRuns (zips or folders) and collects the names they hold:
    each value of a name-like CSV column (server, job, backup, workload, repository, host,
    path), every GUID in those CSVs, the server name from the file names, each zip's base name
    (less a trailing -v<N>) and its first two hyphen-separated parts, and the labels of every
    DNS name. Names in tools/lab-names-allow.txt (generic VBR defaults and product names) are
    skipped. It also collects the run's figures of four digits or more, less round multiples of 1024: each value of a size
    column (...Bytes, ...Size...) and each number on a probe line that mentions a size
    (DataSize=1234, GetSizeByRepository: <id> (repo)=1234).

    It then scans the text given and prints each name or figure it finds with its line number,
    masked to its first two characters. A figure counts as a whole number, digit groups with
    commas included, and not when it touches - : . or / (dates, times, versions, file:line).
    A figure rounded or converted (219 GB) isn't caught: CODING_STANDARDS.md leaves those to
    review. Exit code 1 when one is found, 0 otherwise, and 0 with a note
    when there are no runs to read names from.

    Used by the git hooks in .githooks (commit message and staged lines), and by hand before
    publishing PR or issue text:
        gh pr view 45 --json body --jq .body | pwsh -NoProfile -File tools/Test-NoLabNames.ps1

.PARAMETER Path
    A file to scan, such as a commit message file.

.PARAMETER Staged
    Scan the lines added in the staged changes (git diff --cached).

.PARAMETER Range
    Scan the lines added and the commit messages in a git revision range, such as
    origin/main..HEAD.

.PARAMETER LabRuns
    The folder of lab-run zips. Defaults to lab-runs at the repo root.

.PARAMETER Reveal
    Print each matched name in full, with its count, instead of masked per line. For tuning
    tools/lab-names-allow.txt in a local terminal only.

.EXAMPLE
    pwsh -NoProfile -File tools/Test-NoLabNames.ps1 -Range origin/main..HEAD
#>
[CmdletBinding()]
param(
    [string]$Path,
    [switch]$Staged,
    [string]$Range,
    [string]$LabRuns,
    [switch]$Reveal
)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
if (-not $LabRuns) { $LabRuns = Join-Path $root 'lab-runs' }

# ---- The text to scan, as (label, line) pairs.
$lines = New-Object System.Collections.Generic.List[object]
function Add-Lines([string]$Label, [string[]]$Text) {
    $n = 0
    foreach ($t in $Text) { $n++; $lines.Add([pscustomobject]@{ Where = "${Label}:$n"; Text = $t }) }
}
if ($Path) { Add-Lines (Split-Path -Leaf $Path) @(Get-Content -LiteralPath $Path) }
if ($Staged) { Add-Lines 'staged' @(git -C $root diff --cached --unified=0 --no-color | Where-Object { $_ -match '^\+' -and $_ -notmatch '^\+\+\+ ' }) }
if ($Range) {
    Add-Lines "diff $Range" @(git -C $root diff --unified=0 --no-color $Range | Where-Object { $_ -match '^\+' -and $_ -notmatch '^\+\+\+ ' })
    Add-Lines "log $Range" @(git -C $root log --format='%B' $Range)
}
# Text piped in (gh pr view ... | pwsh -File ...) arrives on standard input, not the pipeline.
if (-not $Path -and -not $Staged -and -not $Range -and [Console]::IsInputRedirected) {
    Add-Lines 'input' @([Console]::In.ReadToEnd() -split "`r?`n")
}
if ($lines.Count -eq 0) { Write-Output 'Test-NoLabNames: nothing to scan.'; exit 0 }

# ---- The names, from every run under -LabRuns.
$runs = @()
if (Test-Path -LiteralPath $LabRuns) { $runs = @(Get-ChildItem -LiteralPath $LabRuns | Where-Object { $_.PSIsContainer -or $_.Extension -eq '.zip' }) }
if ($runs.Count -eq 0) { Write-Output "Test-NoLabNames: no lab runs under $LabRuns, nothing to check against."; exit 0 }

$names = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
$guids = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
$figures = New-Object 'System.Collections.Generic.HashSet[string]'
$guidPattern = '[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}'
$sizeColumn = '(Bytes|Size\w*)$'
# A figure of four digits or more, standing alone: not part of a date, time, version or file:line.
$figurePattern = '(?<![\d.:/-])\d{4,}(?![\d.:/-])'
function Add-Figure([string]$Value) {
    $v = $Value.Trim()
    # A multiple of 1024 is a round configured size (a capacity, a limit, 1 GiB) that names no
    # one and that synthetic mocks use too; measured sizes almost never are.
    if ($v -match '^\d{4,}$' -and ([decimal]$v % 1024) -ne 0) { [void]$figures.Add($v) }
}
# Probe lines that mention a size: every number of four digits or more on them.
function Read-Probe([string]$Content) {
    foreach ($line in ($Content -split "`r?`n")) {
        if ($line -notmatch '(?i)size') { continue }
        foreach ($m in [regex]::Matches($line, '[=:]\s*(\d{4,})\b')) { Add-Figure $m.Groups[1].Value }
    }
}
$nameColumn = '(Name|Names|Server|Host|Path|Folder|Fqdn|Dns)$'
$typeColumn = '(TypeName|Type|Kind)$'   # JobTypeName and the like hold VBR's own labels
function Add-Name([string]$Value) {
    $v = $Value.Trim()
    if ($v.Length -lt 4 -or $v -match '^(True|False|None|Unknown|Yes|No|[\d.,]+)$') { return }
    if ($v -match "^$guidPattern$") { if ($v -notmatch '^0{8}-') { [void]$guids.Add($v) }; return }
    [void]$names.Add($v)
    # Every DNS label of a host name (the lab's domain is as telling as its hosts).
    if ($v -match '^[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)+$' -and $v -notmatch '^[\d.]+$') {
        foreach ($label in ($v -split '\.')) {
            # Common suffixes name no one: only the labels that identify a lab or customer.
            if ($label.Length -ge 4 -and $label -notmatch '^(local|test|corp|home|internal|intra|domain)$') { [void]$names.Add($label) }
        }
    }
}
function Read-Csv([string]$Name, [string]$Content) {
    if ($Name -match '^[A-Za-z]+_(.+)_\d{8}_\d{6}\.') { Add-Name $Matches[1] }
    $rows = @($Content | ConvertFrom-Csv)
    if ($rows.Count -eq 0) { return }
    $cols = @($rows[0].PSObject.Properties.Name)
    $nameCols = @($cols | Where-Object { $_ -match $nameColumn -and $_ -notmatch $typeColumn })
    foreach ($r in $rows) {
        foreach ($c in $cols) {
            $cell = [string]$r.$c
            if (-not $cell) { continue }
            if ($nameCols -contains $c) { foreach ($v in ($cell -split ';')) { Add-Name $v } }
            if ($c -match $sizeColumn) { Add-Figure $cell }
            foreach ($m in [regex]::Matches($cell, $guidPattern)) { Add-Name $m.Value }
        }
    }
}
Add-Type -AssemblyName System.IO.Compression.FileSystem
foreach ($run in $runs) {
    $base = [IO.Path]::GetFileNameWithoutExtension($run.Name) -replace '-v\d+$', ''
    Add-Name $base
    $parts = @($base -split '-')
    if ($parts.Count -gt 2) { Add-Name ($parts[0..1] -join '-') }
    if ($run.PSIsContainer) {
        foreach ($f in @(Get-ChildItem -LiteralPath $run.FullName -Recurse -Filter '*.csv')) { Read-Csv $f.Name (Get-Content -LiteralPath $f.FullName -Raw) }
        foreach ($f in @(Get-ChildItem -LiteralPath $run.FullName -Recurse -Filter 'Probe_*.txt')) { Read-Probe (Get-Content -LiteralPath $f.FullName -Raw) }
    } else {
        $zip = [IO.Compression.ZipFile]::OpenRead($run.FullName)
        try {
            foreach ($e in @($zip.Entries | Where-Object { $_.Name -like '*.csv' -or $_.Name -like 'Probe_*.txt' })) {
                $reader = New-Object IO.StreamReader ($e.Open())
                try { if ($e.Name -like '*.csv') { Read-Csv $e.Name $reader.ReadToEnd() } else { Read-Probe $reader.ReadToEnd() } } finally { $reader.Dispose() }
            }
        } finally { $zip.Dispose() }
    }
}
$allowFile = Join-Path $PSScriptRoot 'lab-names-allow.txt'
if (Test-Path -LiteralPath $allowFile) {
    foreach ($a in @(Get-Content -LiteralPath $allowFile | Where-Object { $_ -and $_ -notmatch '^\s*#' })) { [void]$names.Remove($a.Trim()) }
}
if ($names.Count -eq 0 -and $guids.Count -eq 0 -and $figures.Count -eq 0) { Write-Output 'Test-NoLabNames: the lab runs hold no names.'; exit 0 }

# ---- Whole-word, case-insensitive match, longest names first; GUIDs found by pattern and
# looked up, so thousands of them don't slow the match.
$pattern = $null
if ($names.Count -gt 0) {
    $alternation = (@($names) | Sort-Object Length -Descending | ForEach-Object { [regex]::Escape($_) }) -join '|'
    $pattern = New-Object regex ('(?<![A-Za-z0-9])(' + $alternation + ')(?![A-Za-z0-9])'), 'IgnoreCase'
}
$guidRegex = New-Object regex $guidPattern
$figureRegex = New-Object regex $figurePattern
$groupedRegex = New-Object regex '(?<![\d.:/-])\d{1,3}(,\d{3})+(?![\d.:/-])'
$hits = 0
$revealed = @{}
foreach ($l in $lines) {
    $found = @()
    if ($pattern) { $found += @($pattern.Matches([string]$l.Text) | ForEach-Object Value) }
    $found += @($guidRegex.Matches([string]$l.Text) | ForEach-Object Value | Where-Object { $guids.Contains($_) })
    $figs = @($figureRegex.Matches([string]$l.Text) | ForEach-Object Value) + @($groupedRegex.Matches([string]$l.Text) | ForEach-Object { $_.Value -replace ',', '' })
    foreach ($f in @($found) + @($figs | Where-Object { $figures.Contains($_) })) {
        $hits++
        if ($Reveal) { $revealed[$f] = 1 + [int]$revealed[$f]; continue }
        $kind = if ($f -match '^\d+$') { 'figure' } else { 'name' }
        $shown = $f.Substring(0, [Math]::Min(2, $f.Length)) + ('*' * [Math]::Max(0, $f.Length - 2))
        Write-Output "$($l.Where): lab $kind '$shown'"
    }
}
if ($Reveal) { $revealed.GetEnumerator() | Sort-Object Value -Descending | ForEach-Object { '{0,5}  {1}' -f $_.Value, $_.Key } }
if ($hits -gt 0) {
    Write-Output "Test-NoLabNames: $hits lab name(s) or figure(s) found. Reword with generic terms (the VBR build, a repository type, 'over a GB'), or add a generic name to tools/lab-names-allow.txt."
    exit 1
}
Write-Output "Test-NoLabNames: no lab names in $($lines.Count) line(s), checked against $($names.Count + $guids.Count) name(s) and $($figures.Count) figure(s) from $($runs.Count) run(s)."
exit 0

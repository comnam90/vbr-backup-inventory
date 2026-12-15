<#
.SYNOPSIS
    Claude Code hook: blocks a gh issue/pr create, edit, comment or review whose text names
    anything from a lab run (tools/Test-NoLabNames.ps1).

.DESCRIPTION
    Reads the PreToolUse hook input (JSON) on stdin. Checks the command line itself, which holds
    any --body/--title text and heredocs, plus every file a --body-file / -F argument names.
    Exit 0 lets the call run; exit 2 blocks it and tells the agent why (stderr). A --body-file
    path built from a shell variable can't be read here, so it is blocked too: pass a literal path.
    Started by tools/hooks/check-gh-text.sh, which filters out every other Bash call.
#>
$ErrorActionPreference = 'Stop'
$hookInput = [Console]::In.ReadToEnd() | ConvertFrom-Json
$cmd = [string]$hookInput.tool_input.command
$cwd = if ($hookInput.cwd) { [string]$hookInput.cwd } else { (Get-Location).Path }
if ($cmd -notmatch 'gh\s+(issue|pr)\s+(create|edit|comment|review)') { exit 0 }

$texts = [System.Collections.Generic.List[string]]::new()
$texts.Add($cmd)
foreach ($m in [regex]::Matches($cmd, '(?:--body-file|\s-F)(?:\s+|=)("([^"]*)"|''([^'']*)''|(\S+))')) {
    $p = @($m.Groups[2].Value, $m.Groups[3].Value, $m.Groups[4].Value) | Where-Object { $_ } | Select-Object -First 1
    if (-not $p -or $p -eq '-') { continue }
    if ($p -match '[$`]') {
        [Console]::Error.WriteLine("Lab name check: can't read --body-file '$p' (a shell variable). Pass a literal path so the text can be checked before it is published.")
        exit 2
    }
    $full = if ([IO.Path]::IsPathRooted($p)) { $p } else { Join-Path $cwd $p }
    if (Test-Path -LiteralPath $full -PathType Leaf) { $texts.Add((Get-Content -LiteralPath $full -Raw)) }
}

$tmp = [IO.Path]::GetTempFileName()
try {
    Set-Content -LiteralPath $tmp -Value ($texts -join "`n") -Encoding UTF8
    $out = & (Join-Path (Split-Path -Parent $PSScriptRoot) 'Test-NoLabNames.ps1') -Path $tmp 2>&1
    if ($LASTEXITCODE -ne 0) {
        [Console]::Error.WriteLine("Lab name check blocked this gh call: the text names something from lab-runs/. Reword it (describe a lab by its VBR build).")
        $out | ForEach-Object { [Console]::Error.WriteLine([string]$_) }
        exit 2
    }
} finally { Remove-Item -LiteralPath $tmp -ErrorAction SilentlyContinue }
exit 0

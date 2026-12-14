<#
.SYNOPSIS
    Checks the mechanical hard rules from CLAUDE.md against scripts/*.ps1.

.DESCRIPTION
    Every script:
      - parses without errors (run under both Windows PowerShell 5.1 and PowerShell 7 in CI)
      - is pure ASCII

    The collector (Get-VBRBackupInventory.ps1) only:
      - calls VBR cmdlets with the Get- verb, plus Connect-VBRServer
      - imports no module other than Veeam.Backup.PowerShell
      - has no dot-sourcing, no 'using module' and no $script: variables

    Judgement rules (state-changing method calls, Get-Safe coverage, the column
    contract) are for review: see CODING_STANDARDS.md.

    Exits 1 and lists every violation, or exits 0.

.EXAMPLE
    pwsh -NoProfile -File tests/Test-ScriptRules.ps1
#>
[CmdletBinding()]
param(
    [string]$Root = (Split-Path -Parent $PSScriptRoot)
)

$violations = New-Object System.Collections.Generic.List[string]
$scriptsDir = Join-Path $Root 'scripts'
$collectorName = 'Get-VBRBackupInventory.ps1'
$allowedVbrCmdlets = @('Connect-VBRServer')
$allowedModules = @('Veeam.Backup.PowerShell')

$files = Get-ChildItem -Path $scriptsDir -Filter '*.ps1' -File
if (-not $files) {
    Write-Error "No scripts found under $scriptsDir"
    exit 1
}

foreach ($file in $files) {
    $rel = 'scripts/' + $file.Name

    # Pure ASCII
    $bytes = [System.IO.File]::ReadAllBytes($file.FullName)
    $line = 1
    for ($i = 0; $i -lt $bytes.Length; $i++) {
        if ($bytes[$i] -eq 10) { $line++ }
        elseif ($bytes[$i] -gt 127) {
            $violations.Add("${rel}:${line}: non-ASCII byte 0x{0:X2}" -f $bytes[$i])
            # skip the rest of this line so one character reports once
            while ($i + 1 -lt $bytes.Length -and $bytes[$i + 1] -ne 10) { $i++ }
        }
    }

    # Parses cleanly
    $tokens = $null
    $errors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($file.FullName, [ref]$tokens, [ref]$errors)
    foreach ($e in $errors) {
        $violations.Add("${rel}:$($e.Extent.StartLineNumber): parse error: $($e.Message)")
    }

    if ($file.Name -ne $collectorName) { continue }

    # Collector: self-contained
    foreach ($u in $ast.UsingStatements) {
        $violations.Add("${rel}:$($u.Extent.StartLineNumber): 'using' statement makes the collector depend on another file")
    }

    $commands = $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] }, $true)
    foreach ($c in $commands) {
        $ln = $c.Extent.StartLineNumber
        if ($c.InvocationOperator -eq [System.Management.Automation.Language.TokenKind]::Dot) {
            $violations.Add("${rel}:${ln}: dot-sourcing; the collector must be one self-contained file")
        }

        $name = $c.GetCommandName()
        if (-not $name) { continue }

        # Read-only: VBR cmdlets must be Get-*
        if ($name -match '^(\w+)-VBR\w*$' -and $Matches[1] -ne 'Get' -and $allowedVbrCmdlets -notcontains $name) {
            $violations.Add("${rel}:${ln}: '$name' may change VBR state; the collector may only call Get- VBR cmdlets")
        }

        if ($name -eq 'Import-Module') {
            $args1 = @($c.CommandElements | Select-Object -Skip 1 |
                Where-Object { $_ -isnot [System.Management.Automation.Language.CommandParameterAst] })
            $modName = if ($args1.Count -gt 0) { $args1[0].Extent.Text.Trim('''"') } else { '' }
            if ($allowedModules -notcontains $modName) {
                $violations.Add("${rel}:${ln}: Import-Module '$modName'; only $($allowedModules -join ', ') is allowed")
            }
        }
    }

    $vars = $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.VariableExpressionAst] }, $true)
    foreach ($v in $vars) {
        if ($v.VariablePath.IsScript) {
            $violations.Add("${rel}:$($v.Extent.StartLineNumber): `$script: variable; keep shared state in a hashtable changed in place")
        }
    }
}

if ($violations.Count -gt 0) {
    $violations | ForEach-Object { Write-Host $_ }
    Write-Host ("{0} violation(s) in PowerShell {1}" -f $violations.Count, $PSVersionTable.PSVersion)
    exit 1
}
Write-Host ("OK: {0} script(s) checked in PowerShell {1}" -f $files.Count, $PSVersionTable.PSVersion)
exit 0

<#
.SYNOPSIS
    Checks the mechanical hard rules from CLAUDE.md against scripts/*.ps1.

.DESCRIPTION
    Every script under scripts/ and tools/, and every script and module under tests/:
      - parses without errors (run under both Windows PowerShell 5.1 and PowerShell 7 in CI)
      - is pure ASCII
      - assigns no array through a bare if or switch (one with a branch that outputs @(...)),
        which unrolls a one-item array to the lone item; see the rule for why
      - reads no $PSScriptRoot in its own parameter defaults, where Windows PowerShell 5.1
        leaves it empty under -File
      - passes no literal -NoTypeInformation to Export-Csv or ConvertTo-Csv (collector exempt):
        PowerShell 7 warns it is obsolete, so it is set only on 5.1, through a splat

    The collector (Get-VBRBackupInventory.ps1) only:
      - calls VBR cmdlets with the Get- verb, plus Connect-VBRServer
      - calls no method whose name reads as a write (Set..., Update..., Delete..., ...);
        a method named at run time is allowed only inside the $probeCall query helper
      - formats objects with Format-List only inside Format-ProbeDump, which drops
        sensitive properties (credentials, hardware ids, AuxData) from probe dumps
      - writes a heading line before each probe dump, so two dumps never run together:
        an object's nested Info dumped straight after the object reads as the object's own
        properties (#53: an extent's Info.DataSize was read as the extent's DataSize)
      - imports no module other than Veeam.Backup.PowerShell
      - has no dot-sourcing, no 'using module' and no $script: variables

    Judgement rules (property writes on SDK objects, Get-Safe coverage, the column
    contract) are for review: see CODING_STANDARDS.md.

    Exits 1 and lists every violation, or exits 0.

.EXAMPLE
    pwsh -NoProfile -File tests/Test-ScriptRules.ps1
#>
[CmdletBinding()]
param(
    # Default: the repository root, set below ($PSScriptRoot is empty here on 5.1 under -File).
    [string]$Root
)
if (-not $Root) { $Root = Split-Path -Parent $PSScriptRoot }

$violations = New-Object System.Collections.Generic.List[string]
$scriptsDir = Join-Path $Root 'scripts'
$collectorName = 'Get-VBRBackupInventory.ps1'
$allowedVbrCmdlets = @('Connect-VBRServer')
$allowedModules = @('Veeam.Backup.PowerShell')
# A method whose name starts with one of these verbs (then an upper-case letter or the end)
# may change VBR state. Matched case-sensitively, so StartsWith and CopyTo don't trip it.
$writeVerbPattern = '^(Set|Update|Delete|Remove|Start|Stop|Save|Create|Add|Clear|Import|Export|Rescan|Sync|Resync|Enable|Disable|Reset|Retry|Run|Move|Copy|Apply|Commit|Write|Mark|Rename|Attach|Detach|Mount|Unmount|Upgrade|Install|Uninstall|Cancel|Abort|Purge|Clean|Change|Register|Unregister|Lock|Unlock|Encrypt|Decrypt|Restore|Repair|Rebuild|Insert|Execute|Invoke|Send|Edit|Modify|Assign|Release|Truncate|Compact|Merge|Transform|Offload|Evacuate|Seal|Unseal|Rotate|Upload|Download)([A-Z_]|$)'
# Housekeeping on the collector's own List, Hashtable, StringBuilder and array objects.
$collectionMethods = @('Add', 'Clear', 'Remove', 'CopyTo')
$dynamicCallHelper = 'probeCall'
$dumpHelper = 'Format-ProbeDump'

# The probe write nearest before a statement, walking back through its block and out through
# enclosing if/foreach bodies; statements that write nothing to the probe are skipped. $null when
# the walk reaches a function or the top of the file first.
function Get-PreviousProbeWrite {
    param($Statement)
    $cur = $Statement
    while ($null -ne $cur) {
        $block = $cur.Parent
        if ($block -is [System.Management.Automation.Language.NamedBlockAst] -or $block -is [System.Management.Automation.Language.StatementBlockAst]) {
            $siblings = @($block.Statements)
            $i = [array]::IndexOf($siblings, $cur)
            for ($j = $i - 1; $j -ge 0; $j--) {
                if ($siblings[$j].Extent.Text -match '\.AppendLine\(') { return $siblings[$j] }
            }
        }
        # Out of this block to the statement holding it (if, foreach, ...); stop at a function.
        $up = $cur.Parent
        while ($null -ne $up -and -not ($up -is [System.Management.Automation.Language.StatementAst] -and ($up.Parent -is [System.Management.Automation.Language.NamedBlockAst] -or $up.Parent -is [System.Management.Automation.Language.StatementBlockAst]))) {
            if ($up -is [System.Management.Automation.Language.FunctionDefinitionAst] -or $up -is [System.Management.Automation.Language.ScriptBlockExpressionAst]) { return $null }
            $up = $up.Parent
        }
        $cur = $up
    }
    return $null
}

# Walks up from an AST node; returns $true when $Test matches any ancestor.
function Test-AstAncestor {
    param($Node, [scriptblock]$Test)
    $p = $Node.Parent
    while ($null -ne $p) {
        if (& $Test $p) { return $true }
        $p = $p.Parent
    }
    return $false
}

$files = @(Get-ChildItem -Path $scriptsDir -Filter '*.ps1' -File)
$toolsDir = Join-Path $Root 'tools'
if (Test-Path $toolsDir) { $files += @(Get-ChildItem -Path $toolsDir -Filter '*.ps1' -File) }
# The test harness, including the mock VBR module, whose stubs (Connect-VBRServer and the
# like) are not the collector, so only the ASCII and parse checks apply to it.
$testsDir = Join-Path $Root 'tests'
if (Test-Path $testsDir) { $files += @(Get-ChildItem -Path $testsDir -Recurse -File -Include '*.ps1', '*.psm1') }
if (-not $files) {
    Write-Error "No scripts found under $scriptsDir"
    exit 1
}

foreach ($file in $files) {
    $rel = (Split-Path -Leaf (Split-Path -Parent $file.FullName)) + '/' + $file.Name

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

    # No array assigned through a bare if or switch: a branch that outputs @(...) shows an array
    # was meant, but the statement's value unrolls a one-item array to the lone item, and on
    # Windows PowerShell 5.1 a lone [pscustomobject] has no .Count (#62: NAS backups with one
    # share went uncounted). $(...) around the statement unrolls the same way.
    $unrolls = $ast.FindAll({
        param($n)
        if ($n -isnot [System.Management.Automation.Language.AssignmentStatementAst]) { return $false }
        $r = $n.Right
        if ($r -is [System.Management.Automation.Language.PipelineAst] -and $r.PipelineElements.Count -eq 1) { $r = $r.PipelineElements[0] }
        if ($r -is [System.Management.Automation.Language.CommandExpressionAst] -and $r.Expression -is [System.Management.Automation.Language.SubExpressionAst] -and $r.Expression.SubExpression.Statements.Count -eq 1) {
            $r = $r.Expression.SubExpression.Statements[0]
        }
        $branches = @()
        if ($r -is [System.Management.Automation.Language.IfStatementAst]) {
            $branches = @($r.Clauses | ForEach-Object { $_.Item2 }) + @($r.ElseClause)
        } elseif ($r -is [System.Management.Automation.Language.SwitchStatementAst]) {
            $branches = @($r.Clauses | ForEach-Object { $_.Item2 }) + @($r.Default)
        }
        foreach ($block in @($branches | Where-Object { $_ })) {
            foreach ($st in $block.Statements) {
                $e = $st
                if ($e -is [System.Management.Automation.Language.PipelineAst] -and $e.PipelineElements.Count -eq 1) { $e = $e.PipelineElements[0] }
                if ($e -is [System.Management.Automation.Language.CommandExpressionAst] -and $e.Expression -is [System.Management.Automation.Language.ArrayExpressionAst]) { return $true }
            }
        }
        $false
    }, $true)
    foreach ($u in $unrolls) {
        $violations.Add("${rel}:$($u.Extent.StartLineNumber): array assigned through a bare if/switch, which unrolls one item (a lone [pscustomobject] has no .Count on 5.1); wrap it: `$x = @(if ...)")
    }

    # No $PSScriptRoot in the script's own parameter defaults: Windows PowerShell 5.1 leaves it
    # empty there when the script runs with -File (retro on #55: Read-ProbeRun failed every call
    # in CI). Read it in the body, where it is set.
    if ($ast.ParamBlock) {
        foreach ($prm in $ast.ParamBlock.Parameters) {
            if ($prm.DefaultValue -and $prm.DefaultValue.Find({ param($n) $n -is [System.Management.Automation.Language.VariableExpressionAst] -and $n.VariablePath.UserPath -eq 'PSScriptRoot' }, $true)) {
                $violations.Add("${rel}:$($prm.Extent.StartLineNumber): `$PSScriptRoot in a parameter default, which is empty on Windows PowerShell 5.1 under -File; set the default in the body")
            }
        }
    }

    # No literal -NoTypeInformation outside the collector: PowerShell 7 warns it is obsolete, and
    # the warnings fill every test run's output (retro on #56). Set it only on 5.1, as in
    # Compare-VBRBackupInventory.ps1: if ($PSVersionTable.PSVersion.Major -lt 6) { $csvArgs.NoTypeInformation = $true }
    if ($file.Name -ne $collectorName) {
        $noType = $ast.FindAll({
            param($n)
            $n -is [System.Management.Automation.Language.CommandAst] -and $n.GetCommandName() -in @('Export-Csv', 'ConvertTo-Csv') -and
                @($n.CommandElements | Where-Object { $_ -is [System.Management.Automation.Language.CommandParameterAst] -and $_.ParameterName -eq 'NoTypeInformation' }).Count -gt 0
        }, $true)
        foreach ($c in $noType) {
            $violations.Add("${rel}:$($c.Extent.StartLineNumber): literal -NoTypeInformation, which warns as obsolete on PowerShell 7; add it to a splat only when `$PSVersionTable.PSVersion.Major -lt 6")
        }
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

        # Probe dumps: only Format-ProbeDump may list every property of an object.
        if (@('Format-List', 'Format-Custom') -contains $name) {
            $inHelper = Test-AstAncestor $c { param($a) $a -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $a.Name -eq $dumpHelper }
            if (-not $inHelper) {
                $violations.Add("${rel}:${ln}: '$name' outside $dumpHelper; pipe the object to $dumpHelper so sensitive properties are dropped")
            }
        }

        # Probe dumps: each one follows a heading line, not another dump.
        if ($name -eq $dumpHelper) {
            # The statement that writes the dump: the nearest one around it that calls AppendLine
            # (the dump itself often sits inside a Get-Safe { } script block).
            $stmt = $c
            while ($null -ne $stmt -and -not ($stmt -is [System.Management.Automation.Language.StatementAst] -and $stmt.Extent.Text -match '\.AppendLine\(' -and ($stmt.Parent -is [System.Management.Automation.Language.NamedBlockAst] -or $stmt.Parent -is [System.Management.Automation.Language.StatementBlockAst]))) { $stmt = $stmt.Parent }
            $prev = if ($null -ne $stmt) { Get-PreviousProbeWrite $stmt } else { $null }
            if ($null -ne $prev -and $prev.Extent.Text -match [regex]::Escape($dumpHelper)) {
                $violations.Add("${rel}:${ln}: probe dump straight after another dump (line $($prev.Extent.StartLineNumber)); write a '-- <path>' heading line before it")
            }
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

    # Read-only: no method whose name reads as a write.
    $calls = $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.InvokeMemberExpressionAst] }, $true)
    foreach ($m in $calls) {
        $ln = $m.Extent.StartLineNumber
        if ($m.Member -is [System.Management.Automation.Language.StringConstantExpressionAst]) {
            $mName = $m.Member.Value
            if ($mName -cmatch $writeVerbPattern -and $collectionMethods -cnotcontains $mName) {
                $violations.Add("${rel}:${ln}: method '$mName' may change VBR state; the collector may only read")
            }
        } else {
            $inHelper = Test-AstAncestor $m { param($a) $a -is [System.Management.Automation.Language.AssignmentStatementAst] -and $a.Left -is [System.Management.Automation.Language.VariableExpressionAst] -and $a.Left.VariablePath.UserPath -eq $dynamicCallHelper }
            if (-not $inHelper) {
                $violations.Add("${rel}:${ln}: method named at run time ($($m.Member.Extent.Text)); call it through `$$dynamicCallHelper, which only calls Is/Get/Find/Has methods")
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

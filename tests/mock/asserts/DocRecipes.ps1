# The PowerShell recipes in docs/reading-the-export.md (retro on #54): every code block of its
# Recipes section runs, after the section's first block (the setup that reads the CSVs), in a child
# process from the run's folder. On a run with NasStorage rows, Size per repository counts a NAS
# long-term repository's bytes; with the NasStorage file removed (an export from before #54), it
# keeps the NAS backups' Backups sizes. Runs inside tests/Test-Collector.ps1 with $run, $out, $work.

$recipeDoc = [System.IO.File]::ReadAllText((Join-Path $root 'docs/reading-the-export.md'))
$recipeSection = @(($recipeDoc -split '(?m)^## ') | Where-Object { $_ -like 'Recipes*' })[0]
$recipeBlocks = @([regex]::Matches([string]$recipeSection, '(?s)```powershell\r?\n(.*?)```') | ForEach-Object { $_.Groups[1].Value })
Assert-True ($recipeBlocks.Count -ge 2) 'the Recipes section has a setup block and at least one recipe'
$sizeBlock = 'b' + [array]::IndexOf($recipeBlocks, @($recipeBlocks | Where-Object { $_ -match '\$nasIds' })[0])

# Runs every block in one child process from $Folder; returns block key -> { Ok; Rows | Error }.
$runRecipes = {
    param([string]$Folder, [string]$Label)
    $lines = [System.Collections.Generic.List[string]]::new()
    $lines.Add('param([string]$Folder, [string]$OutFile)')
    $lines.Add('$ErrorActionPreference = ''Stop''')
    $lines.Add('Set-Location -LiteralPath $Folder')
    $lines.Add('$recipeResults = [ordered]@{}')
    for ($i = 0; $i -lt $recipeBlocks.Count; $i++) {
        $lines.Add("try { `$recipeRows = @(. {`n$($recipeBlocks[$i])`n}); `$recipeResults['b$i'] = [ordered]@{ Ok = `$true; Rows = `$recipeRows } }")
        $lines.Add("catch { `$recipeResults['b$i'] = [ordered]@{ Ok = `$false; Error = `$_.Exception.Message } }")
    }
    $lines.Add('$recipeResults | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $OutFile -Encoding UTF8')
    $scriptPath = Join-Path $work "recipes-$Label.ps1"
    $jsonPath = Join-Path $work "recipes-$Label.json"
    Set-Content -LiteralPath $scriptPath -Value $lines -Encoding UTF8
    [void](Invoke-ChildScript $scriptPath @('-Folder', $Folder, '-OutFile', $jsonPath) (Join-Path $work "recipes-$Label.console.txt"))
    if (Test-Path -LiteralPath $jsonPath) { Get-Content -LiteralPath $jsonPath -Raw | ConvertFrom-Json } else { $null }
}
# Every block ran without an error.
$checkRecipes = {
    param($Results, [string]$Label)
    Assert-True ($null -ne $Results) "the recipes ran on $Label"
    if ($null -eq $Results) { return }
    for ($i = 0; $i -lt $recipeBlocks.Count; $i++) {
        $res = $Results."b$i"
        $firstLine = ($recipeBlocks[$i] -split "`n")[0].Trim()
        Assert-True ($res -and $res.Ok) ("recipe block {0} runs on {1} ({2}){3}" -f $i, $Label, $firstLine, $(if ($res -and -not $res.Ok) { ": $($res.Error)" } else { '' }))
    }
}
$sizeOf = {
    param($Results, [string]$Repository)
    $r = @(@($Results.$sizeBlock.Rows) | Where-Object { $_.Repository -eq $Repository })[0]
    if ($r) { [string]$r.SizeGB } else { $null }
}

$label = Split-Path -Leaf $out
$results = & $runRecipes $out $label
& $checkRecipes $results $label

if ($run.NasStorage.Count -gt 0) {
    # Vault-Aws-01 holds only a NAS job's long-term bytes, which only NasStorage has.
    $ltRow = @($run.NasStorage | Where-Object { $_.Role -eq 'LongTerm' })[0]
    Assert-Equal ([string][math]::Round([long]$ltRow.Bytes / 1GB, 1)) (& $sizeOf $results $ltRow.RepositoryName) 'Size per repository counts a NAS long-term repository from NasStorage'

    # An export from before NasStorage: NAS backups keep their Backups sizes.
    $preNs = Join-Path $work "$label-no-nasstorage"
    Copy-Item -LiteralPath $out -Destination $preNs -Recurse
    Get-ChildItem -LiteralPath $preNs -Filter 'NasStorage_*.csv' | Remove-Item
    $preResults = & $runRecipes $preNs "$label-no-nasstorage"
    & $checkRecipes $preResults "$label with no NasStorage file"
    $nasRepo = @($run.Backups | Where-Object { -not $_.ParentBackupId -and $_.JobType -like 'Nas*' -and $_.BackupSizeBytes } | ForEach-Object RepositoryName)[0]
    $expected = ($run.Backups | Where-Object { -not $_.ParentBackupId -and $_.PointsRead -ne 'Locked' -and $_.RepositoryName -eq $nasRepo } | ForEach-Object { [decimal]('0' + $_.BackupSizeBytes) } | Measure-Object -Sum).Sum
    Assert-Equal ([string][math]::Round($expected / 1GB, 1)) (& $sizeOf $preResults $nasRepo) 'Size per repository keeps NAS Backups sizes when there is no NasStorage file'
    Assert-Equal $null (& $sizeOf $preResults $ltRow.RepositoryName) 'with no NasStorage file, the long-term repository has no size'
}

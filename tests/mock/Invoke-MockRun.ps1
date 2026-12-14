<#
.SYNOPSIS
    Runs the unchanged collector against the mock VBR, in this (fresh) process. Called by
    tests/Test-Collector.ps1 once per scenario.

.DESCRIPTION
    Loads the fake SDK classes (MockTypes.cs) and the mock data (data/*.ps1, then
    scenarios/<Scenario>.ps1 if it exists), puts the mock Veeam.Backup.PowerShell module first
    on PSModulePath so the collector's own Import-Module loads it, and runs the collector into
    -OutputFolder. Commands the collector called that don't exist are written to
    <OutputFolder>.missing.txt, so the test can fail on them: the collector's Get-Safe helper
    would otherwise swallow the error.
#>
param(
    [Parameter(Mandatory = $true)][string]$OutputFolder,
    [string]$Scenario = 'default'
)

$ErrorActionPreference = 'Stop'
$mockDir = $PSScriptRoot
$root = Split-Path -Parent (Split-Path -Parent $mockDir)

Add-Type -Path (Join-Path $mockDir 'MockTypes.cs')
. (Join-Path $mockDir 'MockIds.ps1')
. (Join-Path $mockDir 'MockHelpers.ps1')
# Data files in a fixed order (each area may use the ones before it).
foreach ($area in 'BackupServer', 'Repositories', 'Jobs', 'Backups', 'RestorePoints', 'StorageFiles') {
    . (Join-Path $mockDir "data/$area.ps1")
}
$scenarioFile = Join-Path $mockDir "scenarios/$Scenario.ps1"
if (Test-Path $scenarioFile) { . $scenarioFile }

$env:PSModulePath = (Join-Path $mockDir 'modules') + [System.IO.Path]::PathSeparator + $env:PSModulePath

$missing = New-Object System.Collections.Generic.List[string]
$ExecutionContext.InvokeCommand.CommandNotFoundAction = {
    param($Name, $EventArgs)
    $missing.Add($Name)
}.GetNewClosure()

$failed = $false
try {
    # A scenario can pass more collector parameters in $global:MockCollectorArgs (e.g. BackupName).
    $collectorArgs = @{}
    if ($global:MockCollectorArgs) { $collectorArgs = $global:MockCollectorArgs }
    & (Join-Path $root 'scripts/Get-VBRBackupInventory.ps1') -Server $ids.Server -OutputFolder $OutputFolder @collectorArgs
} catch {
    Write-Host "Collector threw: $($_.Exception.Message)"
    Write-Host $_.ScriptStackTrace
    $failed = $true
}
Set-Content -Path "$OutputFolder.missing.txt" -Value @($missing | Sort-Object -Unique) -Encoding UTF8
Set-Content -Path "$OutputFolder.calls.txt" -Value (@($global:MockVbr.Calls) + @([MockVbr.Store]::Calls)) -Encoding UTF8
# Errors the collector caught and swallowed (Get-Safe, try/catch), oldest first, so a failing
# assertion can be traced to the exception behind an empty cell.
$errLines = @($Error | ForEach-Object { "$($_.Exception.GetType().FullName): $($_.Exception.Message) | $($_.InvocationInfo.PositionMessage -replace '\s+', ' ')" })
[array]::Reverse($errLines)
Set-Content -Path "$OutputFolder.errors.txt" -Value $errLines -Encoding UTF8
if ($failed) { exit 1 }
exit 0

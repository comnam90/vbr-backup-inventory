# Plain-script assertions for tests/Test-Collector.ps1 (no Pester, so it runs the same on
# Windows PowerShell 5.1 and PowerShell 7). Failures are collected; Complete-Asserts prints
# them and returns $true when any failed.

$assertState = @{ Group = ''; Passed = 0; Failures = (New-Object System.Collections.Generic.List[string]) }

# RestorePoints_*.csv columns in file order (#27, #38 IsEncrypted, spec #27 JobTypeName). The default
# world's header must start with them; a run whose rows are all NAS points (#55) must have exactly them.
$rpColumns = @(
    'VbrServer', 'JobName', 'JobType', 'JobId', 'JobLinkState', 'JobExists', 'JobEnabled', 'BackupIsImported',
    'BackupPolicyTag', 'PolicyTagJobName', 'BackupName', 'BackupId', 'PointBackupId', 'EnumeratedBackup',
    'RepositoryName', 'RepositoryIsSobr', 'WorkloadName', 'ObjectId', 'RestorePointId', 'OriginalOibId',
    'CreationTimeUtc', 'CreationTimeLocal', 'StorageCreationUtc', 'PointType', 'GfsPeriod', 'GfsDates',
    'IsShadowArchive', 'IsImmutable', 'ImmutableTillUtc', 'OnPerformanceTier', 'OnCapacityTier', 'CapacityExtent',
    'OnArchiveTier', 'ArchiveExtent', 'IsAvailable', 'IsCorrupted', 'IsConsistent', 'HealthStatus', 'StorageId',
    'BackupSizeBytes', 'DataSizeBytes', 'DedupRatio', 'CompressRatio', 'SourceSizeBytes', 'StorageFile',
    'IsEncrypted', 'JobTypeName')

function Start-AssertGroup {
    param([string]$Name)
    $assertState.Group = $Name
}

function Add-AssertResult {
    param([bool]$Ok, [string]$Message)
    if ($Ok) { $assertState.Passed++; return }
    $assertState.Failures.Add(('[{0}] {1}' -f $assertState.Group, $Message))
}

function Format-AssertValue {
    param($Value)
    if ($null -eq $Value) { return '<null>' }
    if ($Value -is [array]) { return '@(' + (($Value | ForEach-Object { Format-AssertValue $_ }) -join ', ') + ')' }
    return "'$Value'"
}

function Assert-True {
    param($Condition, [string]$Message)
    Add-AssertResult ([bool]$Condition) $Message
}

# Compares as strings, element by element for arrays, so a CSV cell ('True', '42') can be
# checked against a literal. $null and an empty cell are the same: "no value".
function ConvertTo-AssertList {
    param($Value)
    if ($null -eq $Value) { return , @() }
    $l = @($Value | ForEach-Object { [string]$_ })
    if ($l.Count -eq 1 -and $l[0] -eq '') { return , @() }
    return , $l
}
function Assert-Equal {
    param($Expected, $Actual, [string]$Message)
    $e = ConvertTo-AssertList $Expected
    $a = ConvertTo-AssertList $Actual
    $ok = ($e.Count -eq $a.Count)
    if ($ok) { for ($i = 0; $i -lt $e.Count; $i++) { if ($e[$i] -cne $a[$i]) { $ok = $false; break } } }
    $msg = if ($ok) { $Message } else { '{0}: expected {1}, got {2}' -f $Message, (Format-AssertValue $Expected), (Format-AssertValue $Actual) }
    Add-AssertResult $ok $msg
}

# Expected cells built from parts: the dictionaries merged in order, a later key winning, so
# shared expectations can be combined with one row's own values.
function Join-Expected {
    $o = [ordered]@{}
    foreach ($part in $args) { foreach ($k in $part.Keys) { $o[$k] = $part[$k] } }
    $o
}

# Checks the named cells of one row. A row that is missing fails every check once.
function Assert-Row {
    param($Row, [System.Collections.IDictionary]$Expected, [string]$Label)
    if ($null -eq $Row) { Add-AssertResult $false "$Label`: row not found"; return }
    foreach ($k in $Expected.Keys) {
        if (-not $Row.PSObject.Properties[$k]) { Add-AssertResult $false "$Label`: column $k missing"; continue }
        Assert-Equal $Expected[$k] $Row.$k "$Label`: $k"
    }
}

# First row whose column equals the value, or $null.
function Find-Row {
    param($Rows, [string]$Column, [string]$Value)
    @($Rows | Where-Object { [string]$_.$Column -eq $Value }) | Select-Object -First 1
}

function Get-CsvHeader {
    param([string]$Path)
    $first = Get-Content -Path $Path -TotalCount 1
    if (-not $first) { return @() }
    return @(($first.TrimStart([char]0xFEFF)) -split ',' | ForEach-Object { $_.Trim('"') })
}

# The header must begin with these columns, in this order (columns are a contract: later
# tickets append columns).
function Assert-HeaderStartsWith {
    param([string]$Path, [string[]]$Columns, [string]$Label)
    if (-not $Path) { Add-AssertResult $false "$Label`: file not written"; return }
    $h = @(Get-CsvHeader $Path)
    Assert-Equal $Columns @($h | Select-Object -First $Columns.Count) "$Label header"
}

# Every file one collector run wrote, parsed. Files missing from the run are $null.
function Get-MockRun {
    param([string]$Folder)
    $pick = {
        param($Prefix, $Ext)
        $f = @(Get-ChildItem -Path $Folder -Filter "${Prefix}_*.$Ext" -ErrorAction SilentlyContinue)
        if ($f.Count -eq 1) { $f[0].FullName } else { $null }
    }
    $files = [ordered]@{
        Rp           = & $pick 'RestorePoints' 'csv'
        Repo         = & $pick 'Repositories' 'csv'
        Jobs         = & $pick 'Jobs' 'csv'
        ObjectStore  = & $pick 'ObjectStorageRestorePoints' 'csv'
        Backups      = & $pick 'Backups' 'csv'
        StorageFiles = & $pick 'StorageFiles' 'csv'
        BackupServer = & $pick 'BackupServer' 'csv'
        NasStorage   = & $pick 'NasStorage' 'csv'
        Log          = & $pick 'Log' 'txt'
        Probe        = & $pick 'Probe' 'txt'
    }
    $read = { param($p) if ($p) { @(Import-Csv -Path $p) } else { @() } }
    $missingFile = "$Folder.missing.txt"
    return [pscustomobject]@{
        Files        = $files
        Rp           = & $read $files.Rp
        Repo         = & $read $files.Repo
        # The Repositories_*.csv rows again, under their full name: lab-run name checks match the
        # short property name as a word (tools/Test-NoLabNames.ps1).
        Repositories = & $read (& $pick 'Repositories' 'csv')
        Jobs         = & $read $files.Jobs
        ObjectStore  = & $read $files.ObjectStore
        Backups      = & $read $files.Backups
        StorageFiles = & $read $files.StorageFiles
        BackupServer = & $read $files.BackupServer
        NasStorage   = & $read $files.NasStorage
        Log          = if ($files.Log) { @(Get-Content -Path $files.Log) } else { @() }
        Probe        = if ($files.Probe) { [System.IO.File]::ReadAllText($files.Probe) } else { '' }
        Calls        = if (Test-Path "$Folder.calls.txt") { @(Get-Content -Path "$Folder.calls.txt") } else { @() }
        Missing      = if (Test-Path $missingFile) { @(Get-Content -Path $missingFile | Where-Object { $_ }) } else { @() }
    }
}

# Runs one assert file. Call it dot-sourced (. Invoke-AssertFile <path>) so the file runs in the
# caller's scope and sees $run, $out and the rest. A file that throws (a missing output file, a
# bad path) records one failure naming it, and the run goes on to the next file and scenario.
function Invoke-AssertFile {
    param([string]$AssertFilePath)   # dot-sourced, so this name lands in the caller's scope
    try { . $AssertFilePath }
    catch { Add-AssertResult $false ('{0} threw: {1}' -f (Split-Path -Leaf $AssertFilePath), $_.Exception.Message) }
}

function Complete-Asserts {
    foreach ($f in $assertState.Failures) { Write-Host "FAIL $f" }
    Write-Host ('{0} passed, {1} failed (PowerShell {2})' -f $assertState.Passed, $assertState.Failures.Count, $PSVersionTable.PSVersion)
    return ($assertState.Failures.Count -gt 0)
}

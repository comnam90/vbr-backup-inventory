<#
.SYNOPSIS
    Runs the unchanged collector against a mock VBR and checks the CSVs it writes, then runs
    the offline scripts on that output and on the old-format fixture.

.DESCRIPTION
    No VBR server needed: runs on macOS pwsh, and in CI on Windows PowerShell 5.1 and
    PowerShell 7.

      1. Surface check: every *-VBR* cmdlet the collector calls has a stub in the mock
         Veeam.Backup.PowerShell module, and every [Veeam...] type and static method it
         names exists in the fake SDK classes (tests/mock/MockTypes.cs).
      2. Each scenario runs in a fresh child process (Add-Type classes can't be redefined in
         a session): tests/mock/Invoke-MockRun.ps1 loads the fake classes and the mock data
         (tests/mock/data/*.ps1), puts the mock module on PSModulePath and runs the collector.
      3. The assertion files (tests/mock/asserts/*.ps1), one per output area, check the files
         the run wrote. The log may hold only the warnings a scenario expects, and no command
         may be missing: the collector's Get-Safe helper swallows errors, so a missing stub or
         property otherwise passes silently as an empty cell. An assert file sees $run from
         Get-MockRun (tests/mock/Assert.ps1): $run.Rp, $run.Backups and the like are parsed
         rows, $run.Files.Rp and the like are path strings.
      4. Compare-VBRBackupInventory and Measure-VBRSizingInput run on the mock output and on
         tests/fixtures/old-format, an export from the collector before issue #27. Every
         column of the old-format files must still be in the new files, in the same order.
         tests/mock/asserts/OfflineNas.ps1 runs both offline scripts on the NasBackups output.

    Exits 1 and lists every failure, or exits 0.

.PARAMETER KeepOutput
    Keep the temporary folder with the run's output (its path is printed).

.PARAMETER Scenario
    Run only these scenarios, for a quick red-green loop (names as in $scenarios below,
    wildcards allowed). The offline-script and column-contract checks run only when
    'default' is among them. CI runs every scenario. A comma-joined list works from pwsh -File
    too (-Scenario a,b).

.EXAMPLE
    pwsh -NoProfile -File tests/Test-Collector.ps1

.EXAMPLE
    pwsh -NoProfile -Command "./tests/Test-Collector.ps1 -Scenario PluginChains,default"
#>
[CmdletBinding()]
param(
    [switch]$KeepOutput,
    [string[]]$Scenario
)

$ErrorActionPreference = 'Stop'
# pwsh -File delivers -Scenario a,b as one string: split it, so both ways of calling work.
$Scenario = @($Scenario | ForEach-Object { $_ -split ',' } | Where-Object { $_ })
$root      = Split-Path -Parent $PSScriptRoot
$mockDir   = Join-Path $PSScriptRoot 'mock'
$collector = Join-Path (Join-Path $root 'scripts') 'Get-VBRBackupInventory.ps1'
$shell     = (Get-Process -Id $PID).Path
$work      = Join-Path ([System.IO.Path]::GetTempPath()) ('vbr-mock-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
New-Item -ItemType Directory -Path $work -Force | Out-Null

. (Join-Path $mockDir 'Assert.ps1')
. (Join-Path $mockDir 'MockIds.ps1')   # $ids: names and IDs shared with the mock data

# Runs a script in a fresh process of this same shell (powershell.exe or pwsh), all output to
# $LogPath, and returns its exit code. ErrorActionPreference is relaxed here because Windows
# PowerShell 5.1 turns a child's stderr line into a terminating error under 'Stop'.
function Invoke-ChildScript {
    param([string]$File, [object[]]$Arguments, [string]$LogPath)
    $ErrorActionPreference = 'Continue'
    & $shell -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $File @Arguments *> $LogPath
    return $LASTEXITCODE
}

# Scenarios: each runs in its own child process. 'default' is the world built by
# tests/mock/data/*.ps1; another scenario adds tests/mock/scenarios/<name>.ps1 on top and
# lists the assertion files that apply to it.
$scenarios = @(
    @{ Name = 'default'; Asserts = @('Repositories', 'Jobs', 'Backups', 'RestorePoints', 'StorageFiles', 'BackupServer', 'NasStorageEmpty', 'DocRecipes', 'JobSample', 'RefusedBackupProbeSample', 'BackupServerProbeSample', 'RepositorySample', 'BackupSample', 'ChildBackupSample', 'LockedBackupSample', 'Log') }
    # VBR 12.3 SOBR properties (tests/mock/scenarios/vbr12.ps1).
    @{ Name = 'vbr12'; Asserts = @('RepositoriesVbr12', 'RepositorySample', 'Log') }
    # The repository sample's caps (#79): more repository Types than 12 and more SOBRs than 4.
    @{ Name = 'RepositorySampleCaps'; Asserts = @('RepositorySampleCaps') }
    # An unreadable per-file encryption flag (#38, tests/mock/scenarios/Encryption-Unreadable.ps1).
    @{ Name = 'Encryption-Unreadable'; Asserts = @('EncryptionUnreadable', 'Log') }
    # Backup server host lookup and platform (#30): one world per case.
    @{ Name = 'BackupServer-ApplianceByName'; Asserts = @('BackupServer', 'BackupServerProbeSample') }
    @{ Name = 'BackupServer-LocalhostCmd'; Asserts = @('BackupServer', 'BackupServerProbeSample') }
    @{ Name = 'BackupServer-NoHost12'; Asserts = @('BackupServer') }
    @{ Name = 'BackupServer-NoHost13'; Asserts = @('BackupServer', 'BackupServerProbeSample') }
    @{ Name = 'BackupServer-Unreadable'; Asserts = @('BackupServer', 'BackupServerProbeSample') }
    # Job settings that block a Move (#32): values outside the BackupMethod mapping.
    @{ Name = 'Jobs-MoveUnmapped'; Asserts = @('JobsMoveUnmapped', 'Log') }
    # A sample's top-level read throws (S1 #78, S2 #79): its probe section fails, the rest is written.
    @{ Name = 'JobSample-Unreadable'; Asserts = @('ProbeSampleUnreadable') }
    @{ Name = 'RepositorySample-Unreadable'; Asserts = @('ProbeSampleUnreadable') }
    @{ Name = 'RepositorySample-ScaleOutUnreadable'; Asserts = @('ProbeSampleUnreadable') }
    # Job samples (S1, #78): the cap of 25 JobTypes. Adds jobs, so the Log job count doesn't apply.
    @{ Name = 'JobSampleCap'; Asserts = @('JobSample') }
    # Chain format edge cases (#39): mixed, format 2, unrecognised state, unreadable state.
    @{ Name = 'ChainFormat'; Asserts = @('BackupsChainFormat', 'Log') }
    # Get-VBREncryptedBackup throws (#43): the run completes with no Locked rows.
    @{ Name = 'LockedBackups-Unreadable'; Asserts = @('LockedBackupsUnreadable', 'Log') }
    # -BackupName applies to Locked rows as to any listed backup (#43, lab findings on PR #45).
    @{ Name = 'LockedBackups-NameFilter'; Asserts = @('LockedBackupsNameFilter') }
    # No locked backups (S5, #80): the locked backup sample says none were returned.
    @{ Name = 'LockedBackups-None'; Asserts = @('LockedBackupSample', 'Log') }
    # Application policy matched by name (#42): standalone, no matching policy, case-only
    # difference, no prefix, unreadable IsStandalone. Adds jobs, so the Log job count doesn't apply.
    @{ Name = 'PolicyByName'; Asserts = @('BackupsPolicyByName') }
    # The application policy list can't be read (#42): a failed match proves nothing. The probe's
    # own policy section fails too, so Log doesn't apply.
    @{ Name = 'PolicyList-Unreadable'; Asserts = @('BackupsPolicyListUnreadable') }
    # Child backups (spec #27 review): plug-in parents with no readable child, and a child only
    # GetAllChildBackupsIncludingThis returns. Adds refused backups, so the default Log
    # warnings don't apply.
    @{ Name = 'BackupChildren'; Asserts = @('BackupsChildren') }
    # Lab findings on spec #27 (PR #45): points of backups no listing or child call reaches (F1),
    # children whose own context reads other retention than their parent's (F2). Adds backups,
    # so the default Log counts don't apply.
    @{ Name = 'LabFindings'; Asserts = @('BackupsLabFindings') }
    # Restore point sweep (spec #27 fix): one unscoped Get-VBRRestorePoint call, points labelled
    # from their own backup, tape-held backups left out, JobTypeName. SweepWorld.ps1 is shared
    # by these scenarios, not one itself. They add backups, so the default counts don't apply.
    # A job target no cmdlet lists (a Vault Archive repository), found through
    # CBackupRepository.Get. Adds a job, so the default counts don't apply.
    @{ Name = 'ArchiveRepository'; Asserts = @('RepositoriesArchive', 'RepositorySample') }
    # The sweep succeeds but leaves out refused plug-in backups' points (13.2.0.193): the
    # default world's refused backups and StorageFiles must come out as on the per-backup path.
    @{ Name = 'Sweep-OmitsRefused'; Asserts = @('BackupsSweepOmitsRefused', 'StorageFiles', 'RefusedBackupProbeSample') }
    # A refused plug-in copy whose files sit on an unlisted child (13.2.0.193 Vault copy).
    @{ Name = 'Sweep-OmitsRefusedCopyChild'; Asserts = @('BackupsSweepCopyChild') }
    # An Application Backup Repository (13.2.0.193): rows like any backup, probe dump of the
    # ABR cmdlets. Adds a backup, so the default counts don't apply.
    @{ Name = 'AbrRepository'; Asserts = @('AbrRepository') }
    # NAS backups (#46, spec #51), with one share that throws. The data covers the spec #51 cases
    # (orphaned copies with and without a repository, a long-term repository with bytes).
    # Backups_*.csv rows for them (#53): a parent per backup, a child per share. NasStorage_*.csv
    # (#54): each share's bytes per repository. RestorePoints_*.csv rows for their points (#55).
    # NasRunTools runs the lab-run tools on this run, which has no NAS probe section since #57, and
    # on a copy carrying the section's frozen lines (tests/mock/data/NasProbeSection.txt).
    # DocRecipes runs docs/reading-the-export.md's recipes. OfflineNas runs Measure and Compare on
    # this output (#56).
    @{ Name = 'NasBackups'; Asserts = @('BackupsNas', 'NasStorage', 'RestorePointsNas', 'NasProbeSample', 'NasRunTools', 'DocRecipes', 'OfflineNas') }
    # -BackupName applies to NAS backups, and their share rows (#53) and points (#55) follow them.
    @{ Name = 'NasBackups-NameFilter'; Asserts = @('BackupsNasNameFilter', 'RestorePointsNasNameFilter') }
    # The unscoped NAS restore point call throws (#53): PointsRead Error, sizes unknown, no shares.
    @{ Name = 'NasBackups-PointsUnreadable'; Asserts = @('BackupsNasPointsUnreadable') }
    @{ Name = 'Sweep'; Asserts = @('RestorePointsSweep') }
    @{ Name = 'Sweep-NameFilter'; Asserts = @('RestorePointsSweepNameFilter') }
    @{ Name = 'TapeBackup-Unreadable'; Asserts = @('TapeBackupUnreadable') }
    # Per-backup fallback where an empty backup's read returns every point (13.1.2.57).
    @{ Name = 'EmptyBackupFallback'; Asserts = @('RestorePointsFallback') }
    @{ Name = 'EmptyBackupFallback-NameFilter'; Asserts = @('RestorePointsFallbackNameFilter') }
    # Hypervisor plug-in chain format by structure, Azure IaaS backups linked to their job by
    # policy tag or name, and external repositories (spec #27). Adds backups, so the default counts don't apply.
    @{ Name = 'PluginChains'; Asserts = @('BackupsPluginChains') }
    # CExternalRepository.GetAll and Get-VBRExternalRepository both throw: the run completes
    # with no ExternalRepository rows.
    @{ Name = 'ExternalRepository-Unreadable'; Asserts = @('ExternalRepositoryUnreadable') }
    # CExternalRepository.GetAll throws: Get-VBRExternalRepository's list is used.
    @{ Name = 'ExternalRepository-CmdletFallback'; Asserts = @('ExternalRepositoryCmdletFallback') }
    # Restore points that share a backup file, and files whose Id can't be read (#19): the console
    # summary's BackupSizeGB counts each file once. Adds a backup, so the default counts don't apply.
    @{ Name = 'SharedStorage'; Asserts = @('SummaryBackupSize') }
    # Object storage points ObjectId + time alone can't place (#100): a point and its backup copy
    # both offloaded on two SOBRs, and a point held only on object storage. Adds a backup, so the
    # default counts don't apply.
    @{ Name = 'ObjectStorageCrossSite'; Asserts = @('ObjectStorageCrossSite') }
    # A -Backup read that returns every point, as Get-VBRRestorePoint -Backup does for an empty
    # backup (13.1.2.57): next to a correct read, and as the only readable one. It is set aside.
    @{ Name = 'ObjectStorage-BackupReturnsAll'; Asserts = @('ObjectStorageBackupReturnsAll') }
    @{ Name = 'ObjectStorage-OnlyReadReturnsAll'; Asserts = @('ObjectStorageOnlyReadReturnsAll') }
    # An archived file that reads External, not Frozen, as on a Vault Archive extent (#99,
    # 13.1.2.57): its archive tier object storage point puts it on the archive tier.
    @{ Name = 'ArchiveFlagUnset'; Asserts = @('ArchiveFlagUnset') }
)

if ($Scenario) {
    $picked = @($scenarios | Where-Object { $n = $_.Name; @($Scenario | Where-Object { $n -like $_ }).Count -gt 0 })
    if ($picked.Count -eq 0) { Write-Error ("No scenario matches -Scenario " + ($Scenario -join ', ') + '. Names: ' + (($scenarios | ForEach-Object Name) -join ', ')) }
    $scenarios = $picked
}
$runOffline = @($scenarios | Where-Object { $_.Name -eq 'default' }).Count -gt 0

#region 1. Surface check
Start-AssertGroup 'Surface'
$tokens = $null; $errs = $null
$ast = [System.Management.Automation.Language.Parser]::ParseFile($collector, [ref]$tokens, [ref]$errs)
$psm1 = Join-Path $mockDir 'modules/Veeam.Backup.PowerShell/Veeam.Backup.PowerShell.psm1'
$stubAst = [System.Management.Automation.Language.Parser]::ParseFile($psm1, [ref]$tokens, [ref]$errs)
$stubs = @($stubAst.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true) | ForEach-Object { $_.Name })
$vbrCmds = @($ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] }, $true) |
    ForEach-Object { $_.GetCommandName() } | Where-Object { $_ -match '^\w+-VBR\w*$' } | Sort-Object -Unique)
Assert-True ($vbrCmds.Count -gt 10) "collector calls more than 10 VBR cmdlets (found $($vbrCmds.Count))"
foreach ($c in $vbrCmds) { Assert-True ($stubs -contains $c) "mock module stubs $c" }

Add-Type -Path (Join-Path $mockDir 'MockTypes.cs')
$typeRefs = @($ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.TypeExpressionAst] -or $n -is [System.Management.Automation.Language.TypeConstraintAst] }, $true) |
    ForEach-Object { $_.TypeName.FullName } | Where-Object { $_ -like 'Veeam.*' } | Sort-Object -Unique)
Assert-True ($typeRefs.Count -gt 0) 'collector names at least one Veeam SDK type'
foreach ($t in $typeRefs) { Assert-True ($null -ne ($t -as [type])) "fake SDK class $t exists" }
$staticCalls = @($ast.FindAll({ param($n)
        $n -is [System.Management.Automation.Language.InvokeMemberExpressionAst] -and $n.Static -and
        $n.Expression -is [System.Management.Automation.Language.TypeExpressionAst] -and $n.Expression.TypeName.FullName -like 'Veeam.*' }, $true) |
    ForEach-Object { '{0}::{1}' -f $_.Expression.TypeName.FullName, $_.Member.Value } | Sort-Object -Unique)
foreach ($s in $staticCalls) {
    $tn, $mn = $s -split '::'
    $ty = $tn -as [type]
    Assert-True ($null -ne $ty -and $null -ne $ty.GetMethod($mn)) "fake SDK static method $s exists"
}
#endregion

#region Assert harness: an assert file that throws fails, and the run goes on
Start-AssertGroup 'Assert harness'
$throwing = Join-Path $work 'throwing-assert.ps1'
Set-Content -Path $throwing -Value "`$harnessReached = `$true`nthrow 'synthetic assert failure'"
$harnessReached = $false
$failuresBefore = $assertState.Failures.Count
. Invoke-AssertFile $throwing
$harnessAdded = @($assertState.Failures | Select-Object -Skip $failuresBefore)
while ($assertState.Failures.Count -gt $failuresBefore) { $assertState.Failures.RemoveAt($assertState.Failures.Count - 1) }
Assert-True $harnessReached 'an assert file runs in the caller''s scope up to its throw'
Assert-Equal 1 $harnessAdded.Count 'an assert file that throws records one failure'
Assert-True (@($harnessAdded | Where-Object { $_ -match 'throwing-assert\.ps1 threw: synthetic assert failure' }).Count -eq 1) 'the failure names the file and the error'
#endregion

#region 2-3. Scenarios
foreach ($sc in $scenarios) {
    $out = Join-Path $work $sc.Name
    New-Item -ItemType Directory -Path $out -Force | Out-Null
    $console = Join-Path $work "$($sc.Name).console.txt"
    $exit = Invoke-ChildScript (Join-Path $mockDir 'Invoke-MockRun.ps1') @('-OutputFolder', $out, '-Scenario', $sc.Name) $console

    Start-AssertGroup "$($sc.Name): run"
    Assert-Equal 0 $exit 'collector run exits 0'
    $run = Get-MockRun -Folder $out
    Assert-Equal @() @($run.Missing) 'no command the collector called was missing'
    if ($exit -ne 0 -or -not $run.Files.Rp) {
        Write-Host "---- console output of scenario '$($sc.Name)'"
        Get-Content $console | Write-Host
    }
    foreach ($a in $sc.Asserts) {
        Start-AssertGroup "$($sc.Name): $a"
        . Invoke-AssertFile (Join-Path $mockDir "asserts/$a.ps1")
    }
}
#endregion

#region 4. Offline scripts and old-format compatibility
if ($runOffline) {
$fixture = Join-Path $PSScriptRoot 'fixtures/old-format'
$defaultOut = Join-Path $work 'default'
foreach ($set in @(@{ Name = 'mock output'; Path = $defaultOut }, @{ Name = 'old-format fixture'; Path = $fixture })) {
    Start-AssertGroup "Offline scripts on $($set.Name)"
    $cmpOut = Join-Path $work ('compare-' + [guid]::NewGuid().ToString('N').Substring(0, 6))
    $exit = Invoke-ChildScript (Join-Path $root 'scripts/Compare-VBRBackupInventory.ps1') @('-InventoryPath', $set.Path,
        '-SourceRepository', 'SOBR-Main', '-TargetRepository', 'Repo-Copy-01', '-OutputFolder', $cmpOut) (Join-Path $work 'compare.console.txt')
    Assert-Equal 0 $exit 'Compare-VBRBackupInventory exits 0'
    $detail = @(Get-ChildItem -Path $cmpOut -Filter 'Comparison_Detail_*.csv' -ErrorAction SilentlyContinue)
    Assert-Equal 1 $detail.Count 'Compare-VBRBackupInventory writes Comparison_Detail'
    if ($detail.Count -eq 1) {
        $d = @(Import-Csv $detail[0].FullName)
        Assert-Equal 'Exact' (@($d | Where-Object { $_.SourceRestorePointId -eq $ids.PointAppFull })[0].Coverage) 'the copied full reads Coverage Exact'
    } else { Get-Content (Join-Path $work 'compare.console.txt') | Write-Host }

    $sizeOut = Join-Path $work ('sizing-' + [guid]::NewGuid().ToString('N').Substring(0, 6))
    $exit = Invoke-ChildScript (Join-Path $root 'scripts/Measure-VBRSizingInput.ps1') @('-InventoryPath', $set.Path,
        '-Repository', 'SOBR-Main', '-OutputFolder', $sizeOut) (Join-Path $work 'sizing.console.txt')
    Assert-Equal 0 $exit 'Measure-VBRSizingInput exits 0'
    $sizing = @(Get-ChildItem -Path $sizeOut -Filter 'Sizing_ByJob_*.csv' -ErrorAction SilentlyContinue)
    Assert-Equal 1 $sizing.Count 'Measure-VBRSizingInput writes Sizing_ByJob'
    if ($sizing.Count -eq 1) {
        $s = @(Import-Csv $sizing[0].FullName)
        Assert-Equal @('Job-VM-Daily', 'Total') @($s | ForEach-Object Job) 'Sizing_ByJob has the SOBR job and a Total row'
    } else { Get-Content (Join-Path $work 'sizing.console.txt') | Write-Host }
}

Start-AssertGroup 'Columns are a contract'
$fixtureCsvs = @(Get-ChildItem -Path $fixture -Filter '*.csv')
Assert-True ($fixtureCsvs.Count -ge 4) 'old-format fixture holds the collector CSVs'
foreach ($f in $fixtureCsvs) {
    $prefix = $f.Name -replace '_.*$', ''
    $new = @(Get-ChildItem -Path $defaultOut -Filter "${prefix}_*.csv")
    Assert-Equal 1 $new.Count "the mock run writes $prefix"
    if ($new.Count -ne 1) { continue }
    $oldCols = @(Get-CsvHeader $f.FullName)
    $newCols = @(Get-CsvHeader $new[0].FullName)
    Assert-Equal $oldCols @($newCols | Select-Object -First $oldCols.Count) "$prefix keeps every old column, in order"
}

Start-AssertGroup 'Lab-run tools on mock output'
$joins = Join-Path $work 'joins.console.txt'
$exit = Invoke-ChildScript (Join-Path $root 'tools/Test-ProbeRunJoins.ps1') @('-Path', $defaultOut) $joins
Assert-Equal 0 $exit 'Test-ProbeRunJoins exits 0'
Assert-True ((Get-Content $joins -Raw) -match 'RestorePoints\.PointBackupId -> Backups\s+0 of \d+ miss') 'every mock point joins to a backup'
Assert-True ((Get-Content $joins -Raw) -match 'ObjectStorage rows with no SobrName\s+0 of 2 miss') 'every mock object storage row has a SOBR'
Assert-True ((Get-Content $joins -Raw) -match 'ObjectStorage points placed by -Backup\s+0 of 2 miss') 'the joins tool reads the probe''s -Backup line'
# The server's UTC offset, read as CreationTimeLocal - CreationTimeUtc: the mock server is UTC+10.
Assert-True ((Get-Content $joins -Raw) -match 'RestorePoints local - UTC = a UTC offset\s+0 of \d+ miss') 'every mock point''s local time is its UTC time plus a UTC offset'
Assert-True ((Get-Content $joins -Raw) -match '(?m)^  \d{4}-\d{2}\s+\+10:00 x\d+') 'the offsets are listed by month'
foreach ($nsJoin in @('NasStorage\.BackupId -> Backups', 'NasStorage\.ShareBackupId -> Backups', 'NasStorage\.RepositoryId -> Repositories')) {
    Assert-True ((Get-Content $joins -Raw) -match "$nsJoin\s+no rows") "a run with no NAS backups has no rows for $nsJoin"
}
# A run from before #54 has no NasStorage file at all: the joins tool still runs and says so.
$joinsOld = Join-Path $work 'joins-old-format.console.txt'
Assert-Equal 0 (Invoke-ChildScript (Join-Path $root 'tools/Test-ProbeRunJoins.ps1') @('-Path', $fixture) $joinsOld) 'Test-ProbeRunJoins exits 0 on a run with no NasStorage file'
Assert-True ((Get-Content $joinsOld -Raw) -match 'NasStorage\.RepositoryId -> Repositories\s+no rows') 'a run with no NasStorage file reports no rows'
$cmp = Join-Path $work 'compare-run.console.txt'
$exit = Invoke-ChildScript (Join-Path $root 'tools/Compare-ProbeRun.ps1') @('-Before', $defaultOut, '-After', $defaultOut) $cmp
Assert-Equal 0 $exit 'Compare-ProbeRun exits 0'
Assert-True ((Get-Content $cmp -Raw) -match 'Compare-ProbeRun: 0 row difference') 'a run compared with itself has no differences'
$readSec = Join-Path $work 'read-section.console.txt'
$exit = Invoke-ChildScript (Join-Path $root 'tools/Read-ProbeRun.ps1') @('-Path', $defaultOut, '-Section', '^==== ', '-MaxLines', '5') $readSec
Assert-Equal 0 $exit 'Read-ProbeRun -Section exits 0'
Assert-True ((Get-Content $readSec -Raw) -match '-- line \d+\s+==== ') 'Read-ProbeRun -Section prints a matching section from its header'
$readNone = Join-Path $work 'read-section-none.console.txt'
$exit = Invoke-ChildScript (Join-Path $root 'tools/Read-ProbeRun.ps1') @('-Path', $defaultOut, '-Section', 'no-such-section-xyz') $readNone
Assert-True ((Get-Content $readNone -Raw) -match 'No probe section header matches') 'Read-ProbeRun -Section says when nothing matches'
$readFp = Join-Path $work 'read-fingerprint.console.txt'
[void](Invoke-ChildScript (Join-Path $root 'tools/Read-ProbeRun.ps1') @('-Path', $defaultOut) $readFp)
Assert-True ((Get-Content $readFp -Raw) -match 'Fingerprint [0-9a-f]{12} \(script file\): matches the working copy') 'Read-ProbeRun matches the run to the working copy'
# With no -Path, Read-ProbeRun reads the newest zip in -LabRuns (retro on #55), and says when the run
# isn't from the working copy's collector before anything else.
$fakeLab = Join-Path $work 'fake-lab-runs-read'
New-Item -ItemType Directory -Path $fakeLab -Force | Out-Null
$olderZip = Join-Path $fakeLab 'synth-run-v1.zip'; $newerZip = Join-Path $fakeLab 'synth-run-v2.zip'
Compress-Archive -Path (Join-Path $defaultOut '*') -DestinationPath $olderZip
$otherRun = Join-Path $work 'other-collector-run'
Copy-Item -LiteralPath $defaultOut -Destination $otherRun -Recurse
$otherLog = @(Get-ChildItem -LiteralPath $otherRun -Filter 'Log_*.txt')[0].FullName
(Get-Content -LiteralPath $otherLog) -replace 'Collector fingerprint: [0-9a-f]{12}', 'Collector fingerprint: 000000000000' | Set-Content -LiteralPath $otherLog
Compress-Archive -Path (Join-Path $otherRun '*') -DestinationPath $newerZip
(Get-Item -LiteralPath $olderZip).LastWriteTime = (Get-Date).AddHours(-2)
$readNewest = Join-Path $work 'read-newest.console.txt'
Assert-Equal 0 (Invoke-ChildScript (Join-Path $root 'tools/Read-ProbeRun.ps1') @('-LabRuns', $fakeLab, '-Destination', $work) $readNewest) 'Read-ProbeRun with no -Path exits 0'
$rn = @(Get-Content $readNewest)
Assert-True (($rn -join "`n") -match 'Run: synth-run-v2\.zip, written \d{4}-\d{2}-\d{2} \d{2}:\d{2}') 'Read-ProbeRun with no -Path reads the newest zip and says when it was written'
Assert-True (@($rn | Select-Object -First 3) -match '^NOTE: this run is not from the working copy''s collector').Count -eq 1 'a run from another collector is flagged at the top'
$readSame = Join-Path $work 'read-same.console.txt'
[void](Invoke-ChildScript (Join-Path $root 'tools/Read-ProbeRun.ps1') @('-Path', $olderZip, '-Destination', $work) $readSame)
Assert-True ((Get-Content $readSame -Raw) -notmatch 'NOTE: this run is not from') 'a run from the working copy carries no such note'
# Pasted in as a function, the collector hashes its Definition: once LF and trimmed, that is the file.
$collectorText = [System.IO.File]::ReadAllText((Join-Path $root 'scripts/Get-VBRBackupInventory.ps1'))
$pasted = [scriptblock]::Create("function Get-PastedCollector {`n$collectorText`n}")
. $pasted
$definition = (Get-Command Get-PastedCollector).Definition
Assert-Equal (($collectorText -replace "`r`n", "`n").Trim()) (($definition -replace "`r`n", "`n").Trim()) 'a pasted collector fingerprints the same as the file'
} else { Write-Host "Offline scripts and column contract skipped: 'default' isn't among -Scenario." }
#endregion

#region 5. Lab name check (tools/Test-NoLabNames.ps1) on a synthetic run
Start-AssertGroup 'Lab name check'
$fakeRuns = Join-Path $work 'fake-lab-runs'
$fakeRun = Join-Path $fakeRuns 'synthlab-alpha-srv01-v3'
New-Item -ItemType Directory -Path $fakeRun -Force | Out-Null
Set-Content -Path (Join-Path $fakeRun 'Backups_SYNTHSRV01_20260101_000000.csv') -Value @(
    '"VbrServer","BackupName","JobTypeName","BackupId","BackupSizeBytes"'
    '"synthsrv01.synth-corp.test","Synth-Payroll-Backup","VMware Backup","9e3a1f00-1111-2222-3333-444455556666","318273645091"')
# Figures from the probe (#53): a size on a size line; the 2026 there must not catch a date.
Set-Content -Path (Join-Path $fakeRun 'Probe_SYNTHSRV01_20260101_000000.txt') -Value @(
    '       extents: <id> (repo) DataSize=1907 ContainsData=True'
    'DataSize        : 2026'
    'Count=5555 on a line with no s-i-z-e word'
    'CapacityBytes : 1073741824')
$checks = @(
    @{ Text = 'fix: rerun of synthlab-alpha shows it'; Exit = 1; Why = 'run name prefix' }
    @{ Text = 'docs: Synth-Payroll-Backup reads PerMachine'; Exit = 1; Why = 'backup name' }
    @{ Text = 'the server synth-corp is fine'; Exit = 1; Why = 'DNS label' }
    @{ Text = 'job 9E3A1F00-1111-2222-3333-444455556666'; Exit = 1; Why = 'GUID, any case' }
    @{ Text = 'feat: VMware Backup rows read PerMachine'; Exit = 0; Why = 'type label is not a name' }
    @{ Text = 'feat: add OwnJobId'; Exit = 0; Why = 'clean text' }
    @{ Text = 'a copy extent read 1907 bytes'; Exit = 1; Why = 'figure from a probe size line' }
    @{ Text = 'it held 318,273,645,091 bytes'; Exit = 1; Why = 'figure from a size column, comma-grouped' }
    @{ Text = 'points from 2026-11-01 at line foo.ps1:1907, v13.2.1907'; Exit = 0; Why = 'a date, file:line and version are not figures' }
    @{ Text = 'one point read 5555 items'; Exit = 0; Why = 'a number from a probe line with no size' }
    @{ Text = 'a mock capacity of 1073741824 bytes'; Exit = 0; Why = 'a round multiple of 1024' }
)
foreach ($c in $checks) {
    $msg = Join-Path $work 'msg.txt'
    Set-Content -Path $msg -Value $c.Text
    $exit = Invoke-ChildScript (Join-Path $root 'tools/Test-NoLabNames.ps1') @('-Path', $msg, '-LabRuns', $fakeRuns) (Join-Path $work 'names.console.txt')
    Assert-Equal $c.Exit $exit "lab name check: $($c.Why)"
}
Assert-True ((Get-Content (Join-Path $work 'names.console.txt') -Raw) -notmatch 'Synth-Payroll') 'the check never prints a name in full'
#endregion

#region 6. Rules check (tests/Test-ScriptRules.ps1) on a synthetic tree
Start-AssertGroup 'Rules check'
$fakeRoot = Join-Path $work 'fake-rules-root'
New-Item -ItemType Directory -Path (Join-Path $fakeRoot 'scripts'), (Join-Path $fakeRoot 'tools') -Force | Out-Null
Set-Content -Path (Join-Path $fakeRoot 'scripts/Clean.ps1') -Value '$ok = @(if ($a) { $b })'
Set-Content -Path (Join-Path $fakeRoot 'tools/Unroll.ps1') -Value @(
    '$kids = $(if ($a) { @($b) } else { @() })'
    '$rows = if ($a) { $h[$k] } else { @() }'
    '$pick = switch ($a) { 1 { @() } default { $b } }'
    '$fine = @(if ($a) { $b })'
    '$word = if ($a) { ''yes'' } else { ''no'' }'
    '$arg = $(Get-Thing @(1, 2))'
    '$some = $(Get-Thing | Where-Object { @($_.a).Count -gt 0 })')
$rulesOut = Join-Path $work 'rules.console.txt'
Assert-Equal 1 (Invoke-ChildScript (Join-Path $root 'tests/Test-ScriptRules.ps1') @('-Root', $fakeRoot) $rulesOut) 'the rules check exits 1 on an array assigned through a bare if'
$rulesText = Get-Content $rulesOut -Raw
$flagged = @([regex]::Matches($rulesText, 'tools/Unroll\.ps1:(\d+): array assigned through') | ForEach-Object { [int]$_.Groups[1].Value })
Assert-Equal @(1, 2, 3) $flagged 'it flags $(if ...), a bare if and a switch whose branch outputs @()'
# $PSScriptRoot in a script's parameter default reads empty on Windows PowerShell 5.1 under -File
# (retro on #55: Read-ProbeRun failed every call there); the body is where to read it.
$rootRules = Join-Path $work 'fake-rules-root-psscriptroot'
New-Item -ItemType Directory -Path (Join-Path $rootRules 'scripts'), (Join-Path $rootRules 'tools') -Force | Out-Null
Set-Content -Path (Join-Path $rootRules 'tools/Default.ps1') -Value @(
    'param([string]$Dir = (Join-Path $PSScriptRoot ''x''), [string]$Other)'
    'if (-not $Other) { $Other = $PSScriptRoot }'
    'function F { param([string]$P = $PSScriptRoot) $P }')
$rootOut = Join-Path $work 'rules-psscriptroot.console.txt'
Assert-Equal 1 (Invoke-ChildScript (Join-Path $root 'tests/Test-ScriptRules.ps1') @('-Root', $rootRules) $rootOut) 'the rules check exits 1 on $PSScriptRoot in a script parameter default'
$rootFlagged = @([regex]::Matches((Get-Content $rootOut -Raw), 'tools/Default\.ps1:(\d+): \$PSScriptRoot in a parameter default') | ForEach-Object { [int]$_.Groups[1].Value })
Assert-Equal @(1) $rootFlagged 'it flags the script parameter default only, not the body or a function''s parameter'
# A literal -NoTypeInformation warns as obsolete on PowerShell 7 (retro on #56); a 5.1-only splat doesn't.
$noTypeRules = Join-Path $work 'fake-rules-root-notype'
New-Item -ItemType Directory -Path (Join-Path $noTypeRules 'scripts'), (Join-Path $noTypeRules 'tools') -Force | Out-Null
Set-Content -Path (Join-Path $noTypeRules 'tools/Csv.ps1') -Value @(
    '$rows | Export-Csv -Path a.csv -NoTypeInformation'
    '$text = $rows | ConvertTo-Csv -NoTypeInformation'
    '$csvArgs = @{ Encoding = ''UTF8'' }; if ($PSVersionTable.PSVersion.Major -lt 6) { $csvArgs.NoTypeInformation = $true }'
    '$rows | Export-Csv -Path b.csv @csvArgs')
$noTypeOut = Join-Path $work 'rules-notype.console.txt'
Assert-Equal 1 (Invoke-ChildScript (Join-Path $root 'tests/Test-ScriptRules.ps1') @('-Root', $noTypeRules) $noTypeOut) 'the rules check exits 1 on a literal -NoTypeInformation'
$noTypeFlagged = @([regex]::Matches((Get-Content $noTypeOut -Raw), 'tools/Csv\.ps1:(\d+): literal -NoTypeInformation') | ForEach-Object { [int]$_.Groups[1].Value })
Assert-Equal @(1, 2) $noTypeFlagged 'it flags Export-Csv and ConvertTo-Csv, not a 5.1-only splat'
#endregion

$failed = Complete-Asserts
if ($failed) {
    # Caught errors are the usual cause of an unexpected empty cell; show them.
    foreach ($errFile in @(Get-ChildItem -Path $work -Filter '*.errors.txt' -ErrorAction SilentlyContinue)) {
        Write-Host "---- errors the collector caught ($($errFile.Name))"
        Get-Content $errFile.FullName | Select-Object -Unique | Write-Host
    }
}
if ($KeepOutput) { Write-Host "Output kept in $work" } else { Remove-Item -Recurse -Force $work -ErrorAction SilentlyContinue }
if ($failed) { exit 1 }
exit 0

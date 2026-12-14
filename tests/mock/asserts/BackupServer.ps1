# BackupServer_*.csv: one row describing the backup server (build and platform), per scenario.
# Runs inside tests/Test-Collector.ps1 with $run (Get-MockRun), $ids (MockIds.ps1) and $sc
# (the scenario). Scenario data: tests/mock/data/BackupServer.ps1 and
# tests/mock/scenarios/BackupServer-*.ps1. Expected values are literals.

$expected = @{
    # Windows backup server, host found under the fixed Id.
    'default' = [ordered]@{ VbrServer = 'vbr-mock-01'; Build = '13.2.0.193'; PatchLevel = $null; Platform = 'Windows'
        OsName = 'WinServer2025_24H2'; OsVersion = $null; PlatformSource = 'HostRecord' }
    # Appliance, host found by a case-insensitive name match; the Linux proxy listed first is ignored.
    'BackupServer-ApplianceByName' = [ordered]@{ VbrServer = 'vbr-mock-01'; Build = '13.2.0.193'; PatchLevel = 'P1'; Platform = 'Appliance'
        OsName = 'Rocky'; OsVersion = '9.6.0.0'; PlatformSource = 'HostRecord' }
    # Get-VBRServer throws; Get-VBRLocalhost finds the host.
    'BackupServer-LocalhostCmd' = [ordered]@{ VbrServer = 'vbr-mock-01'; Build = '13.2.0.193'; Platform = 'Windows'
        OsName = 'WinServer2019_1809'; OsVersion = $null; PlatformSource = 'HostRecord' }
    # No host record on 12: Windows from the build.
    'BackupServer-NoHost12' = [ordered]@{ VbrServer = 'vbr-mock-01'; Build = '12.3.2.3617'; Platform = 'Windows'
        OsName = $null; OsVersion = $null; PlatformSource = 'BuildFallback' }
    # No host record on 13 (the 'localhost' name match is skipped): unknown. VbrServer isn't
    # checked: with a 'localhost' server name the file names fall back to the machine's name.
    'BackupServer-NoHost13' = [ordered]@{ Build = '13.1.0.411'; Platform = $null
        OsName = $null; OsVersion = $null; PlatformSource = $null }
    # Host found but GetPhysicalHost() throws: empty cells, the build still read.
    'BackupServer-Unreadable' = [ordered]@{ VbrServer = 'vbr-mock-01'; Build = '13.2.0.193'; Platform = $null
        OsName = $null; OsVersion = $null; PlatformSource = $null }
}

Assert-HeaderStartsWith $run.Files.BackupServer @('VbrServer', 'Build', 'PatchLevel', 'Platform', 'OsName', 'OsVersion', 'PlatformSource') 'BackupServer'
Assert-Equal 1 @($run.BackupServer).Count 'BackupServer has one row'
Assert-True ($expected.Contains($sc.Name)) "BackupServer expectations exist for scenario $($sc.Name)"
if ($expected.Contains($sc.Name)) {
    Assert-Row (@($run.BackupServer) | Select-Object -First 1) $expected[$sc.Name] "backup server ($($sc.Name))"
}

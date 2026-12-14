# Mock data: the backup server and the session (BackupServer_*.csv, file names, log).
# Loaded by tests/mock/Invoke-MockRun.ps1 after MockIds.ps1 and MockHelpers.ps1.
# Scenarios in tests/mock/scenarios/BackupServer-*.ps1 change this world for the other cases.

# Not connected at start, so the collector takes its Connect-VBRServer path.
$global:MockVbr.Session = [pscustomobject]@{ Server = $ids.Server; Port = 9392 }
$global:MockVbr.ServerInfo = [pscustomobject]@{ Name = $ids.Server; Build = [version]$ids.Build; PatchLevel = '' }

# The backup server's own host record under its fixed Id, as on a Windows backup server.
# GetPhysicalHost() as on 13.2: the OS is only in the OsType name, UnixBasedOsInfo is Unknown.
$bsHost = New-MockServerHost $ids.HostBackupServer $ids.Server 'Local' (New-MockPhysicalHost 'WinServer2025_24H2' 'Unknown' '0.0')
$global:MockVbr.Servers.Add($bsHost)
$global:MockVbr.Localhost = $bsHost

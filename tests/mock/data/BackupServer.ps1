# Mock data: the backup server and the session (BackupServer_*.csv, file names, log).
# Loaded by tests/mock/Invoke-MockRun.ps1 after MockIds.ps1 and MockHelpers.ps1.

# Not connected at start, so the collector takes its Connect-VBRServer path.
$global:MockVbr.Session = [pscustomobject]@{ Server = $ids.Server; Port = 9392 }
$global:MockVbr.ServerInfo = [pscustomobject]@{ Name = $ids.Server; Build = [version]$ids.Build; PatchLevel = '' }

# The backup server's own host record, as on a Windows backup server (Type Local).
$bsHost = [pscustomobject][ordered]@{
    Id              = [guid]'6745a759-2205-4cd2-b172-8ec8f7e60ef8'
    Name            = $ids.Server
    Type            = 'Local'
    TypeDescription = 'Microsoft Windows server'
}
Add-MockMethod $bsHost 'GetPhysicalHost' { [pscustomobject]@{ OsType = 'Windows2022'; UnixBasedOsInfo = $null; OsWindowsVersion = $null } }
$global:MockVbr.Servers.Add($bsHost)
$global:MockVbr.Localhost = $bsHost

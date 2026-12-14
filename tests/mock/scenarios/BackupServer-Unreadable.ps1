# The backup server's host record is found under the fixed Id, but GetPhysicalHost() throws.
# Platform, OsName, OsVersion and PlatformSource stay empty on 13; the run completes.
$global:MockVbr.Servers.Clear()
$unreadable = New-MockServerHost $ids.HostBackupServer $ids.Server 'Windows' $null 'Mock: GetPhysicalHost failed'
$global:MockVbr.Servers.Add($unreadable)
$global:MockVbr.Localhost = $unreadable

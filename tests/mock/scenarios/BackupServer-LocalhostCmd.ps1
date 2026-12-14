# Get-VBRServer can't be read (it throws); Get-VBRLocalhost still returns the backup server's
# host, a Windows Server 2019 machine. The run completes and the platform comes from that host.
$global:MockVbr.ServersError = 'Mock: Get-VBRServer failed'
$global:MockVbr.Localhost = New-MockServerHost $ids.HostOther $ids.Server 'Windows' (New-MockPhysicalHost 'WinServer2019_1809' 'Unknown' '0.0')

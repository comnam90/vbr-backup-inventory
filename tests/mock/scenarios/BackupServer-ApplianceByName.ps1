# The Veeam Software Appliance, found only by a case-insensitive name match: no host under
# the fixed Id, Get-VBRLocalhost returns nothing, and the host name differs in case from
# Get-VBRBackupServerInfo.Name (as on 13.2.0.193). A Linux proxy listed first must not be
# taken for it (never pick the host by Type).
$global:MockVbr.ServerInfo.PatchLevel = 'P1'
$global:MockVbr.Servers.Clear()
$global:MockVbr.Servers.Add((New-MockServerHost $ids.HostProxy 'proxy-mock-01' 'Linux' (New-MockPhysicalHost 'Linux' 'Ubuntu' '24.4.0.0')))
$global:MockVbr.Servers.Add((New-MockServerHost $ids.HostOther $ids.Server.ToUpperInvariant() 'Linux' (New-MockPhysicalHost 'Linux' 'Rocky' '9.6.0.0')))
$global:MockVbr.Localhost = $null

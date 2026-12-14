# VBR 13 run on the server itself: Get-VBRBackupServerInfo.Name is 'localhost', so the name
# match is skipped, and no other lookup finds the host. A host record named 'localhost' (an
# appliance) is listed and must not be matched. Platform stays empty: on 13 it can't be guessed.
$global:MockVbr.ServerInfo.Build = [version]'13.1.0.411'
$global:MockVbr.ServerInfo.Name = 'localhost'
$global:MockVbr.Servers.Clear()
$global:MockVbr.Servers.Add((New-MockServerHost $ids.HostOther 'localhost' 'Linux' (New-MockPhysicalHost 'Linux' 'Rocky' '9.6.0.0')))
$global:MockVbr.Localhost = $null

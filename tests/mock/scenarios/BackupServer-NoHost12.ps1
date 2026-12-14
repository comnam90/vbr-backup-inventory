# VBR 12: no lookup finds the backup server's host record. The appliance exists only from
# v13, so the build alone says Windows.
$global:MockVbr.ServerInfo.Build = [version]'12.3.2.3617'
$global:MockVbr.Servers.Clear()
$global:MockVbr.Localhost = $null

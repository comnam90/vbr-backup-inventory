# Probe_*.txt backup server sample (S6, #81): Get-VBRBackupServerInfo, the host record the collector
# chose for BackupServer_*.csv, and that host's GetPhysicalHost() with its UnixBasedOsInfo, each
# under its own heading. A host that wasn't found, or whose GetPhysicalHost() throws, is named.
# Runs inside tests/Test-Collector.ps1 with $run, $ids and $sc.

$bsText = [regex]::Match($run.Probe, '(?s)==== Backup server sample\r?\n.*?(?=\r?\n==== |\z)').Value
Assert-True ($bsText -ne '') 'the probe has a backup server sample'
Assert-True ($run.Probe -notmatch "Probe section 'Backup server sample' failed") 'the backup server sample section did not fail'
Assert-True ($bsText -match '(?m)^-- Get-VBRBackupServerInfo\s+\S') 'the sample dumps Get-VBRBackupServerInfo'

switch ($sc.Name) {
    'BackupServer-NoHost13' {
        Assert-True ($bsText.Contains('-- Get-VBRServer, Get-VBRLocalhost: no backup server host found (fixed host Id, Get-VBRLocalhost, name match on Get-VBRBackupServerInfo.Name)')) 'a host that was not found is named'
        Assert-True (-not $bsText.Contains('GetPhysicalHost()')) 'no physical host is read without a host'
    }
    'BackupServer-Unreadable' {
        Assert-True ($bsText -match '(?m)^-- Get-VBRServer\[Id = [0-9a-f-]+\]\s+\S') 'the chosen host is dumped under the SDK path it was read from'
        Assert-True ($bsText -match '(?m)^-- Get-VBRServer\[Id = [0-9a-f-]+\]\.GetPhysicalHost\(\) threw: .*Mock: GetPhysicalHost failed') 'a GetPhysicalHost() that throws is named, with its message'
    }
    # The heading names the lookup that found the host: Get-VBRLocalhost, or the name match.
    'BackupServer-LocalhostCmd' {
        Assert-True ($bsText -match '(?m)^-- Get-VBRLocalhost\s+\S') 'a host from Get-VBRLocalhost is dumped under that path'
        Assert-True ($bsText -match '(?m)^-- Get-VBRLocalhost\.GetPhysicalHost\(\)\s+\S') 'its physical host is dumped under that path'
    }
    'BackupServer-ApplianceByName' {
        Assert-True ($bsText -match '(?m)^-- Get-VBRServer\[Name = Get-VBRBackupServerInfo\.Name\]\s+\S') 'a host found by name is dumped under that path'
        Assert-True ($bsText -match '(?m)^-- Get-VBRServer\[Name = Get-VBRBackupServerInfo\.Name\]\.GetPhysicalHost\(\)\.UnixBasedOsInfo\s+\S') 'its UnixBasedOsInfo is dumped under that path'
    }
    default {
        Assert-True ($bsText -match '(?m)^-- Get-VBRServer\[Id = [0-9a-f-]+\]\s+\S') 'the chosen host is dumped under the SDK path it was read from'
        Assert-True ($bsText -match [regex]::Escape([string]$ids.HostBackupServer)) 'the host dumped is the one the collector chose'
        Assert-True ($bsText -match '(?m)^-- Get-VBRServer\[Id = [0-9a-f-]+\]\.GetPhysicalHost\(\)\s+\S') 'its physical host is dumped'
        Assert-True ($bsText -match '(?m)^-- Get-VBRServer\[Id = [0-9a-f-]+\]\.GetPhysicalHost\(\)\.UnixBasedOsInfo\s+\S') 'the physical host''s UnixBasedOsInfo is dumped'
    }
}

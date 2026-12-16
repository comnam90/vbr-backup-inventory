# Probe_*.txt repository sample (S2, #79): the raw objects behind the Repositories rows. One
# repository per Type (cap 12) across standalone repositories, extents' repositories and archive
# repositories, each with its container, cached sizes, immutability settings and Options; up to 4
# SOBRs, each with its extents and their repositories, and the standalone encryption flag only.
# Checks the shape, not the mock's values. Runs inside tests/Test-Collector.ps1 with $run.

$s2Text = [regex]::Match($run.Probe, '(?s)==== Repository samples: .*?(?=\r?\n==== (?!Repository sample |SOBR sample)|\z)').Value
Assert-True ($s2Text -ne '') 'the probe has a repository samples part'
Assert-True ($run.Probe -notmatch "Probe section 'Repository samples' failed") 'the repository sample section did not fail'

# One sample per repository Type: the Types of the Repositories rows that come from a repository
# (not a SOBR or an external repository), each sampled once.
$repoTypes = @($run.Repositories | Where-Object { @('SOBR', 'ExternalRepository') -notcontains $_.Kind -and [string]$_.Type } | ForEach-Object { [string]$_.Type } | Sort-Object -Unique)
$sampleBlocks = @([regex]::Matches($s2Text, '(?s)==== Repository sample \[Type\] = (\S+)  \(([^,]+), .*?(?=\r?\n==== |\z)') | ForEach-Object { $_ })
$sampledTypes = @($sampleBlocks | ForEach-Object { $_.Groups[1].Value })
Assert-True ($sampledTypes.Count -gt 0) 'the repository samples part has samples'
Assert-Equal $repoTypes ($sampledTypes | Sort-Object -Unique) 'one repository sample per repository Type in the Repositories rows'
Assert-Equal (@($sampledTypes | Sort-Object -Unique).Count) $sampledTypes.Count 'no repository Type is sampled twice'

# Each sample: the repository, its container with both cached sizes (where it reads), and its
# immutability settings or a line saying the object has no such method.
foreach ($b in $sampleBlocks) {
    $t = $b.Groups[1].Value
    $text = $b.Value
    Assert-True ($text -match ('(?m)^-- ' + [regex]::Escape($b.Groups[2].Value) + '\s*\r?\n(\s*\r?\n)*\w+\s*:')) "sample $t dumps the repository under its own heading"
    Assert-True ($text -match '(?m)^-- .*GetContainer\(\)') "sample $t has a GetContainer() heading"
    if ($text -match '(?m)^-- .*GetContainer\(\)\s*$') {
        Assert-True ($text -match '(?m)^-- .*GetContainer\(\)\.CachedTotalSpace\s*$') "sample $t dumps CachedTotalSpace under its own heading"
        Assert-True ($text -match '(?m)^-- .*GetContainer\(\)\.CachedFreeSpace\s*$') "sample $t dumps CachedFreeSpace under its own heading"
    }
    Assert-True ($text -match '(?m)^-- .*GetImmutabilitySettings\(\)') "sample $t has a GetImmutabilitySettings() line"
}
# The repository's Options (Uncompress, the storage tier, the Vault edition) under its
# own heading where the object has the property, and no heading where it doesn't.
$withOptions = @($sampleBlocks | Where-Object { $_.Value -match ('(?m)^-- ' + [regex]::Escape($_.Groups[2].Value) + '\.Options\r?\n\s*\r?\nOneBackupFilePerVm\s*:') })
Assert-True ($withOptions.Count -gt 0) 'a repository''s Options are dumped under their own heading'
Assert-True (@($sampleBlocks | Where-Object { $_.Value -notmatch '(?m)^-- \S+\.Options\r?$' }).Count -gt 0) 'a repository without Options has no Options heading'
# Object storage identifiers in a repository's Options are left out of every dump (13.2.0.193),
# while its other settings, such as Uncompress, stay.
foreach ($name in 'ClientId', 'ServicePoint', 'IamEndpoint', 'StsEndpoint', 'BucketName', 'ContainerName', 'FolderName', 'VaultId', 'VaultName') {
    Assert-True ($run.Probe -notmatch "(?m)^\s*$name\s*:") "no $name property is dumped"
}
Assert-True (@($withOptions | Where-Object { $_.Value -match '(?m)^Uncompress\s*:' }).Count -gt 0) 'a repository''s Options keep Uncompress'

# The shapes the mock world holds: a readable container, a container read through
# CBackupRepository.Get (a capacity extent's repository has no GetContainer()), a dumped
# GetImmutabilitySettings(), an object with no such method, and reads that throw.
Assert-True ($s2Text -match '(?m)^-- .*GetContainer\(\)\.CachedTotalSpace\s*$') 'a container''s cached sizes are dumped'
Assert-True ($s2Text -match '(?m)^-- CBackupRepository\.Get\(.*\)\.GetContainer\(\)\s*$') 'a container is read through CBackupRepository.Get where the object has no GetContainer()'
Assert-True ($s2Text -match '(?m)^-- .*GetImmutabilitySettings\(\)\s*\r?\n\s*\r?\n?IsEnabled\s*:') 'GetImmutabilitySettings() is dumped where it exists'
Assert-True ($s2Text -match '(?m)^-- .*GetImmutabilitySettings\(\): not on this object') 'an object with no GetImmutabilitySettings() says so'
Assert-True ($s2Text -match '(?m)^-- .*GetContainer\(\) threw: ') 'a container read that throws is noted, and the section goes on'

# SOBRs: each dumped whole with its extents and their repositories, at most 4.
$sobrCount = @($run.Repositories | Where-Object { $_.Kind -eq 'SOBR' }).Count
$sobrBlocks = @([regex]::Matches($s2Text, "(?s)==== SOBR sample '[^']*'.*?(?=\r?\n==== |\z)") | ForEach-Object { $_.Value })
Assert-Equal ([math]::Min($sobrCount, 4)) $sobrBlocks.Count 'one SOBR sample per SOBR, up to 4'
foreach ($sb in $sobrBlocks) {
    Assert-True ($sb -match '(?m)^-- Get-VBRBackupRepository -ScaleOut\s*$') 'a SOBR sample dumps the SOBR'
    Assert-True ($sb -match '(?m)^-- Get-VBREPPermission -Repository <SOBR>: IsEncryptionEnabled = ') 'a SOBR sample prints the standalone encryption flag'
}
$extentTotals = @{ Perf = 0; Cap = 0; Arch = 0 }
foreach ($sb in $sobrBlocks) {
    foreach ($pair in @(@('Perf', 'VBRScaleOutBackupRepository\.Extent'), @('Cap', 'Get-VBRCapacityExtent'), @('Arch', 'Get-VBRArchiveExtent'))) {
        $n = ([regex]::Matches($sb, "(?m)^-- $($pair[1])\[\d+\]\s*$")).Count
        $nr = ([regex]::Matches($sb, "(?m)^-- $($pair[1])\[\d+\]\.Repository\s*$")).Count
        Assert-Equal $n $nr "each $($pair[0]) extent of a SOBR sample has its repository dumped"
        $extentTotals[$pair[0]] += $n
    }
}
foreach ($k in 'Perf', 'Cap', 'Arch') {
    $kind = @{ Perf = 'PerformanceExtent'; Cap = 'CapacityExtent'; Arch = 'ArchiveExtent' }[$k]
    if ($sobrCount -le 4) {
        Assert-Equal (@($run.Repositories | Where-Object { $_.Kind -eq $kind }).Count) $extentTotals[$k] "the SOBR samples dump every $kind"
    }
}

# The permission read prints only IsEncryptionEnabled: never its users, permission type or key.
Assert-True ($s2Text -notmatch '(?m)^\s*(Users|PermissionType|EncryptionKey)\s*:') 'no permission property but IsEncryptionEnabled is dumped'
Assert-True ($s2Text -notmatch 'PermissionType|EncryptionKey|Everyone|MOCK\\') 'no permission users, type or key appear in the repository samples'
Assert-True ($run.Probe -notmatch 'mock-key|mock-sobr-key') 'no permission key appears in the probe file'

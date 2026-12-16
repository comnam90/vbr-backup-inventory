# Probe_*.txt repository sample caps (#79), scenario tests/mock/scenarios/RepositorySampleCaps.ps1:
# more than 12 repository Types and more than 4 SOBRs. Runs inside tests/Test-Collector.ps1 with $run.

$s2Text = [regex]::Match($run.Probe, '(?s)==== Repository samples: .*?(?=\r?\n==== (?!Repository sample |SOBR sample)|\z)').Value
$repoTypes = @($run.Repositories | Where-Object { @('SOBR', 'ExternalRepository') -notcontains $_.Kind -and [string]$_.Type } | ForEach-Object { [string]$_.Type } | Sort-Object -Unique)
Assert-True ($repoTypes.Count -gt 12) 'the scenario has more than 12 repository Types'
Assert-True (@($run.Repositories | Where-Object { $_.Kind -eq 'SOBR' }).Count -gt 4) 'the scenario has more than 4 SOBRs'
Assert-Equal 12 ([regex]::Matches($s2Text, '(?m)^==== Repository sample \[Type\] = ')).Count 'repository samples stop at 12 Types'
Assert-Equal 4 ([regex]::Matches($s2Text, "(?m)^==== SOBR sample '")).Count 'SOBR samples stop at 4'

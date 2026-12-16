# Get-VBREncryptedBackup throws (tests/mock/scenarios/LockedBackups-Unreadable.ps1): the run
# completes, Backups is still written, and it has no Locked row.
# Runs inside tests/Test-Collector.ps1 with $run (Get-MockRun) and $ids (MockIds.ps1).
Assert-True (@($run.Calls) -contains 'Get-VBREncryptedBackup') 'Get-VBREncryptedBackup was called'
Assert-True ($null -ne (Find-Row $run.Backups 'BackupId' $ids.BackupVm)) 'Backups still written'
Assert-Equal 0 @($run.Backups | Where-Object { $_.PointsRead -eq 'Locked' }).Count 'no Locked row when the cmdlet throws'
# The locked backup sample's read throws too: logged as a failed probe section (S5, #80), and the
# probe file is still written past it.
Assert-True ($run.Probe -match "==== Probe section 'Locked backup sample' failed: ") 'the locked backup sample is noted as a failed probe section'
Assert-Equal 1 @($run.Log | Where-Object { $_ -match "\[WARNING\] Probe section 'Locked backup sample' failed: " }).Count 'the failed section is logged once'
Assert-True (@($run.Log | Where-Object { $_ -match '\[INFO\] Done\.' }).Count -eq 1) 'the run still finishes'
Assert-True ($run.Probe.Length -gt 1000) 'the probe file is still written'

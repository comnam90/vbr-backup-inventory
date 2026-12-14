# Backups_*.csv chain format edge cases (#39), scenario tests/mock/scenarios/ChainFormat.ps1.
# Runs inside tests/Test-Collector.ps1 with $run (Get-MockRun) and $ids (MockIds.ps1).

# Unrecognised state: ChainFormat empty, the SDK's text kept; the children copy both.
foreach ($e in @($ids.BackupVm, $ids.BackupVmApp, $ids.BackupVmDb)) {
    Assert-Row (Find-Row $run.Backups 'BackupId' $e) ([ordered]@{
        ChainFormat = $null; PerVmStateRaw = 'FuturePerVm (synthetic unrecognised state)'
    }) "unrecognised chain format on backup $e"
}

# GetPerVmState() unreadable on a per-machine container: PerMachine, nothing raw to show.
Assert-Row (Find-Row $run.Backups 'BackupId' $ids.BackupCopy) ([ordered]@{ ChainFormat = 'PerMachine'; PerVmStateRaw = $null }) 'unreadable state, per-machine container'

# Legacy with another split state: PerMachineSingleMetadata (provisional).
Assert-Row (Find-Row $run.Backups 'BackupId' $ids.BackupOrphan) ([ordered]@{
    ChainFormat = 'PerMachineSingleMetadata'; PerVmStateRaw = 'Legacy (JobLvl backup is not TruePerVm container); SplitPerVm (synthetic split state)'
}) 'format 2 chain'

# The mixed check wins over a Legacy / SingleStorage state.
Assert-Row (Find-Row $run.Backups 'BackupId' $ids.BackupBroken) ([ordered]@{
    ChainFormat = 'Mixed'; PerVmStateRaw = 'Legacy (JobLvl backup is not TruePerVm container); SingleStorage (SplitState by actual backup)'
}) 'mixed chain'

# Not applicable stays empty whatever the state reads.
Assert-Row (Find-Row $run.Backups 'BackupId' $ids.BackupAgent) ([ordered]@{ ChainFormat = $null; PerVmStateRaw = $null }) 'agent backup'

# Legacy with SplitState Undefined: the format can't be told, so ChainFormat is empty and the
# SDK's text is kept.
Assert-Row (Find-Row $run.Backups 'BackupId' $ids.BackupDetached) ([ordered]@{
    ChainFormat = $null; PerVmStateRaw = 'Legacy (JobLvl backup is true per vm, but worker backups is not); Undefined (SplitState by actual backup)'
}) 'undefined split state'

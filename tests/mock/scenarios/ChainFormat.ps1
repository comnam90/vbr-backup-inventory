# Chain format edge cases (#39), on top of tests/mock/data: GetPerVmState() and
# IsMixedSplitVmSingleStorageBackup() rewired on existing top-level backups. State texts that
# no lab has shown yet are synthetic.

# Job-VM-Daily: a PerVmState this collector doesn't know.
Add-MockMethod (Get-MockBackupById $ids.BackupVm) 'GetPerVmState' { [pscustomobject]@{ PerVmState = 'FuturePerVm (synthetic unrecognised state)' } }

# Job-Copy-01: GetPerVmState() throws; the parent is a per-machine container.
Add-MockMethod (Get-MockBackupById $ids.BackupCopy) 'GetPerVmState' { throw 'Per-VM state unavailable.' }

# Orphan-VM-Old: Legacy with a split state other than SingleStorage (format 2, provisional).
Add-MockMethod (Get-MockBackupById $ids.BackupOrphan) 'GetPerVmState' {
    [pscustomobject]@{ PerVmState = 'Legacy (JobLvl backup is not TruePerVm container)'; SplitState = 'SplitPerVm (synthetic split state)' }
}

# Broken-Files-01: the mixed check reads True while GetPerVmState reads Legacy / SingleStorage.
$cfBroken = Get-MockBackupById $ids.BackupBroken
Add-MockMethod $cfBroken 'GetPerVmState' {
    [pscustomobject]@{ PerVmState = 'Legacy (JobLvl backup is not TruePerVm container)'; SplitState = 'SingleStorage (SplitState by actual backup)' }
}
Add-MockMethod $cfBroken 'IsMixedSplitVmSingleStorageBackup' { $true }

# Job-Copy-01 (detached): Legacy with SplitState Undefined, as VBR reports an empty, jobless copy
# backup with no files to judge by (13.2.0.193). The format can't be told: ChainFormat empty.
Add-MockMethod (Get-MockBackupById $ids.BackupDetached) 'GetPerVmState' {
    [pscustomobject]@{ PerVmState = 'Legacy (JobLvl backup is true per vm, but worker backups is not)'; SplitState = 'Undefined (SplitState by actual backup)' }
}

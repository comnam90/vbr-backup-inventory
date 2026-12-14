# Job settings that block a Move (#32): values the BackupMethod mapping doesn't cover, and an
# unreadable compact full switch. Applied on top of tests/mock/data.
$vm  = [MockVbr.Store]::JobById[$ids.JobVm.ToLowerInvariant()]
$ahv = [MockVbr.Store]::JobById[$ids.JobAhv.ToLowerInvariant()]
# An Algorithm value no lab has shown on a job: method left empty, synthetic still read.
$vm.Options.BackupTargetOptions.Algorithm = 'Syntethic'
# GenerationPolicy missing: compact full unreadable.
$vm.Options.PSObject.Properties.Remove('GenerationPolicy')
# Active full on, synthetic off: not in the sources' mapping, left empty.
$ahv.Options.BackupStorageOptions.EnableFullBackup = $true

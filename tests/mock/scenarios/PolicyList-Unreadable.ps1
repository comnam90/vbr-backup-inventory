# Get-VBRApplicationBackupJob throws (#42), on top of tests/mock/data: the managed SQL backup's
# per-host job is still listed, but no policy list was read to match its name against.
$global:MockVbr.TypedJobsError['Get-VBRApplicationBackupJob'] = 'Mock application policy list failure.'

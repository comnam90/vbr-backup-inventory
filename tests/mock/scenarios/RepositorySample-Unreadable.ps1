# Get-VBRBackupRepository (without -ScaleOut) throws (S2, #79), on top of tests/mock/data: the
# repository samples section fails, logged as a failed probe section, and the rest of the probe
# file is still written.
$global:MockVbr.RepositoriesThrow = 'Plain'

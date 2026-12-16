# CBackupJob.GetAll() throws (S1, #78), on top of tests/mock/data: the job samples section fails,
# logged as a failed probe section, and the rest of the probe file is still written.
[MockVbr.Store]::JobsGetAllThrows = $true

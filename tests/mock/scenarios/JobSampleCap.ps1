# Job samples cap (S1, #78): 22 more jobs, each of its own JobType, on top of tests/mock/data's 8
# JobTypes, so CBackupJob.GetAll() returns 30 JobTypes and the job samples stop at 25.
for ($i = 1; $i -le 22; $i++) {
    $null = Add-MockJob (New-MockCBackupJob ('a7800000-0000-0000-0000-{0:d12}' -f $i) ('Job-Cap-{0:d2}' -f $i) ('MockJobType{0:d2}' -f $i))
}

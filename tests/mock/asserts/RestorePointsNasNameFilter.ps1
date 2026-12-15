# -BackupName on NAS restore points (#55), scenario tests/mock/scenarios/NasBackups-NameFilter.ps1:
# only NAS-Backup-01's points have rows. NAS-Copy-Orphan-01 protects the same share-a, so its
# points must follow their backup, not their share.
Assert-Equal @('e4600000-0000-0000-0000-000000000021', 'e4600000-0000-0000-0000-000000000022', 'e4600000-0000-0000-0000-000000000023', 'e4600000-0000-0000-0000-000000000024') `
    @($run.Rp | ForEach-Object RestorePointId | Sort-Object) 'only the matching NAS backup''s points have rows'
Assert-Equal @('e4600000-0000-0000-0000-000000000001') @($run.Rp | ForEach-Object BackupId | Sort-Object -Unique) 'every row names the matching backup'
# Every row is a NAS row, so the header comes from one: it must still be the full header, in order.
Assert-Equal $rpColumns @(Get-CsvHeader $run.Files.Rp) 'RestorePoints header is complete with only NAS rows'

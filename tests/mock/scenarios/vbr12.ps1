# VBR 12.3: the SOBR has no ArchiveTierCopyPolicyEnabled / ArchiveTierMovePolicyEnabled
# (docs/vbr-sdk-notes.md, Scale-Out Tiers, 12.3.2.3617). Applied on top of tests/mock/data.
foreach ($s in $global:MockVbr.ScaleOut) {
    $s.PSObject.Properties.Remove('ArchiveTierCopyPolicyEnabled')
    $s.PSObject.Properties.Remove('ArchiveTierMovePolicyEnabled')
}

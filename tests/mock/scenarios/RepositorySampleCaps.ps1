# The repository sample's caps (#79): 13 more repositories, each of its own synthetic Type, and 3
# more SOBRs with no extents, so the world holds more than 12 repository Types and more than 4
# SOBRs. Applied on top of tests/mock/data.
for ($i = 1; $i -le 13; $i++) {
    $global:MockVbr.Repositories.Add((New-MockObject ([ordered]@{
        Id = [guid]('c7000000-0000-0000-0000-0000000000{0:d2}' -f $i); Name = ('Repository-Cap-{0:d2}' -f $i); Type = ('MockType{0:d2}' -f $i) })))
}
for ($i = 1; $i -le 3; $i++) {
    $global:MockVbr.ScaleOut.Add([pscustomobject][ordered]@{
        Id = [guid]('c7100000-0000-0000-0000-0000000000{0:d2}' -f $i); Name = ('SOBR-Cap-{0:d2}' -f $i); Extent = @() })
}

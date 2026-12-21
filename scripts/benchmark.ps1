param([ValidateRange(1, 25)][int]$Trials = 6)
. "$PSScriptRoot/common.ps1"
Build-PixyProgram examples/echo_server.goose echo_server '-O2'
Build-PixyProgram bench/ffi.goose ffi '-O2'
Build-PixyProgram bench/client.goose client '-O2'
Build-PixyProgram bench/baseline.goose baseline '-O2'
Build-PixyProgram bench/direct.goose direct '-O2'
Invoke-PixyProcess python.exe '-I -B tests/peers.py corruption' 100
Invoke-PixyProcess "$build/ffi.exe" '' 30
$records = foreach ($i in 1..$Trials) {
    $order = switch ($i % 3) {
        1 { 'client','baseline','direct' }
        2 { 'baseline','direct','client' }
        0 { 'direct','client','baseline' }
    }
    foreach ($mode in $order) {
        $line = Invoke-PixyPair $mode
        if ($line -notmatch '^([0-9]+) ([0-9]+)$') { throw "Bad measurement $line" }
        $small = [int64]$Matches[1]
        $large = [int64]$Matches[2]
        [pscustomobject]@{
            Trial = $i
            Mode = $mode
            SmallNs = $small
            LargeNs = $large
            MeanRTTus = [math]::Round($small / 5000000.0, 3)
            PayloadMiBs = [math]::Round(32e9 / $large, 2)
        }
    }
}
$records | Export-Csv -NoTypeInformation -Path "$build/loopback.csv"
$records | Format-Table -AutoSize

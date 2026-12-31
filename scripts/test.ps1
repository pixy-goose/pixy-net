param([switch]$Optimized, [switch]$Stress)
. "$PSScriptRoot/common.ps1"
$flags = if ($Optimized) { '-O2' } else { '--debug' }
Invoke-PixyProcess goose.exe '--version'
Invoke-PixyProcess goose.exe 'format --check pixy_net.goose udp.goose dns.goose native tests bench examples'
foreach ($name in 'native','smoke','errors','transfers','udp','udp_lifetime','dns') {
    Build-PixyProgram "tests/$name.goose" $name $flags
    Invoke-PixyProcess "$build/$name.exe" '' 30
}
Build-PixyProgram tests/async_probe.goose async_probe $flags
Invoke-PixyProcess "$build/async_probe.exe" '' 15
Build-PixyProgram examples/udp_echo.goose udp_echo $flags
Invoke-PixyProcess python.exe '-I -B tests/peers.py udp' 40
Build-PixyProgram examples/echo_server.goose echo_server $flags
Build-PixyProgram examples/echo_client.goose echo_client $flags
$echo = Invoke-PixyPair echo_client
if ($echo -ne 'Echo: Hello from PIXY Net') { throw "Unexpected echo $echo" }
Write-Output $echo
Invoke-PixyProcess python.exe '-I -B tests/peers.py shutdown' 80
if ($Stress) {
    foreach ($iteration in 1..5) {
        Write-Output "Stress pass $iteration of 5"
        foreach ($name in 'smoke','errors','transfers','udp','udp_lifetime','dns') {
            Invoke-PixyProcess "$build/$name.exe" '' 30
        }
        Invoke-PixyProcess python.exe '-I -B tests/peers.py shutdown' 80
    }
}

param([ValidateRange(1, 25)][int]$Trials = 6)
. "$PSScriptRoot/common.ps1"
Build-PixyProgram examples/udp_echo.goose udp_echo '-O2'
Build-PixyProgram bench/udp_bench.goose udp_bench '-O2'
Invoke-PixyProcess python.exe "-I -B bench/udp.py $Trials" (60 + 60 * $Trials)

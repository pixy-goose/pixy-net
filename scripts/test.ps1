param([switch]$Optimized)
. "$PSScriptRoot/common.ps1"
$flags = if ($Optimized) { '-O2' } else { '--debug' }
Invoke-PixyProcess goose.exe '--version'
Invoke-PixyProcess goose.exe 'format --check pixy_net.goose native tests bench'
foreach ($name in 'smoke','errors') {
    Build-PixyProgram "tests/$name.goose" $name $flags
    Invoke-PixyProcess "$build/$name.exe" '' 30
}

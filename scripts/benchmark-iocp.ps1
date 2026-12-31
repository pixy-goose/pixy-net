param([ValidateRange(1, 32)][int]$Trials = 8, [switch]$Supplemental)
. "$PSScriptRoot/common.ps1"
Build-PixyProgram bench/io_bench.goose io_bench '-O2'
$flags = "-I -B bench/io_bench.py --trials $Trials"
if ($Supplemental) {
    Push-Location -LiteralPath $root
    try {
        & cl.exe /nologo /O2 /W4 /WX /c /Fobuild/ native/windows_common.c native/windows_iocp.c
        if ($LASTEXITCODE) { throw 'Native driver build failed' }
        & cl.exe /nologo /wd4505 /std:c++17 /EHsc /O2 /W4 /WX /Fobuild/ /Febuild/io_cpp.exe /Tpbench/io_bench.c /link build/windows_common.obj build/windows_iocp.obj ws2_32.lib
        if ($LASTEXITCODE) { throw 'C++ build failed' }
        & rustc.exe --edition 2024 --target x86_64-pc-windows-msvc -C opt-level=3 -C link-arg=build/windows_common.obj -C link-arg=build/windows_iocp.obj -C link-arg=ws2_32.lib bench/io_bench.rs -o build/io_rust.exe
        if ($LASTEXITCODE) { throw 'Rust build failed' }
        $flags += ' --supplemental'
    } finally { Pop-Location }
}
Invoke-PixyProcess python.exe $flags (60 + 15 * $Trials)

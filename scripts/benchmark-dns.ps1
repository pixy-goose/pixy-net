param([ValidateRange(1, 30)][int]$Trials = 6, [switch]$Supplemental)
. "$PSScriptRoot/common.ps1"
Build-PixyProgram bench/dns_bench.goose dns_live '-O2'
Build-PixyProgram bench/dns_bench.goose dns_replay '-O2 -Dpx_resolve=px_replay'
$liveArgs = "$Trials 0"
if ($Supplemental) {
    # MSVC x64 Developer PowerShell provides cl.exe, link.exe and SDK paths.
    Push-Location -LiteralPath $root
    try {
        & cl.exe /nologo /Bv /TP /std:c++17 /O2 /EHsc /LD /Fobuild/ /Febuild/pixy_dns_cpp.dll bench/dns_cpp.cpp native/windows_common.c /link ws2_32.lib
        if ($LASTEXITCODE) { throw 'C++ benchmark build failed' }
        & rustc.exe --version --verbose
        if ($LASTEXITCODE) { throw 'Rust compiler unavailable' }
        & rustc.exe --edition 2024 --target x86_64-pc-windows-msvc --crate-type cdylib -C opt-level=3 -o build/pixy_dns_rust.dll bench/dns_rust.rs
        if ($LASTEXITCODE) { throw 'Rust benchmark build failed' }
    } finally { Pop-Location }
    $liveArgs += ' --supplemental'
}
$csv = @(
    'Path,Family,Addresses,Trial,Method,Calls,ElapsedUs'
    Invoke-PixyProcess "$build/dns_live.exe" $liveArgs (60 + $Trials * 10)
    Invoke-PixyProcess "$build/dns_replay.exe" "$Trials 1" 60
)
$rows = @($csv -split '\r?\n' | ConvertFrom-Csv)
$liveMethods = @('PIXY','C','Winsock')
if ($Supplemental) { $liveMethods += @('C++','Rust') }
$expected = @(
    foreach ($family in 0,4,6) {
        foreach ($trial in 1..$Trials) {
            foreach ($method in $liveMethods) { "Live,$family,$trial,$method" }
            foreach ($method in 'PIXY','C') { "Replay,$family,$trial,$method" }
        }
    }
)
$actual = foreach ($row in $rows) {
    $calls = if ($row.Path -eq 'Live') { 1000 } else { 200000 }
    if ([long]$row.Calls -ne $calls -or [long]$row.ElapsedUs -le 0 -or [long]$row.Addresses -notin (1..16)) {
        throw "Invalid measurement $row"
    }
    "$($row.Path),$($row.Family),$($row.Trial),$($row.Method)"
}
if ((($expected | Sort-Object) -join "`n") -cne (($actual | Sort-Object) -join "`n")) {
    throw 'Unexpected or incomplete DNS run'
}
$file = if ($Supplemental) { 'dns-supplemental.csv' } else { 'dns.csv' }
Set-Content -LiteralPath (Join-Path $build $file) -Value $csv -Encoding ascii
$summary = foreach ($group in ($rows | Group-Object Path,Family,Method)) {
    if ($group.Count -ne $Trials) { throw "Incomplete series $($group.Name)" }
    # Preserve exact midpoints when rounding replay measurements.
    $ns = @($group.Group | ForEach-Object { [decimal]1000 * [long]$_.ElapsedUs / [long]$_.Calls } | Sort-Object)
    $mid = [math]::Floor($Trials / 2)
    $median = ($ns[$mid] + $ns[$Trials - 1 - $mid]) / 2
    [pscustomobject]@{
        Series = $group.Name
        MedianNs = [math]::Round($median, 2)
        MinNs = [math]::Round($ns[0], 2)
        MaxNs = [math]::Round($ns[-1], 2)
    }
}
$summary | Format-Table -AutoSize

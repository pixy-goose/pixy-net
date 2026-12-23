param([ValidateRange(1, 30)][int]$Trials = 6)
. "$PSScriptRoot/common.ps1"
Build-PixyProgram bench/dns_bench.goose dns_live '-O2'
Build-PixyProgram bench/dns_bench.goose dns_replay '-O2 -Dpx_resolve=px_replay'
$csv = @(
    'Path,Family,Addresses,Trial,Method,Calls,ElapsedUs'
    Invoke-PixyProcess "$build/dns_live.exe" "$Trials 0" (60 + $Trials * 10)
    Invoke-PixyProcess "$build/dns_replay.exe" "$Trials 1" 60
)
$rows = @($csv -split '\r?\n' | ConvertFrom-Csv)
if ($rows.Count -ne 15 * $Trials) { throw 'Incomplete DNS run' }
Set-Content -LiteralPath "$build/dns.csv" -Value $csv -Encoding ascii
$summary = foreach ($group in ($rows | Group-Object Path,Family,Method)) {
    if ($group.Count -ne $Trials) { throw "Incomplete series $($group.Name)" }
    $ns = @($group.Group | ForEach-Object { 1000.0 * [long]$_.ElapsedUs / [long]$_.Calls } | Sort-Object)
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

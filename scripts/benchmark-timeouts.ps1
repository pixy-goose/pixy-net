param([ValidateRange(1, 2000)][int]$Samples = 200)
. "$PSScriptRoot/common.ps1"
Build-PixyProgram bench/timeouts.goose timeouts '-O2'
$csv = Invoke-PixyProcess "$build/timeouts.exe" "$Samples" (30 + $Samples)
$rows = @($csv -split '\r?\n' | ConvertFrom-Csv)
if ($rows.Count -ne 2 * $Samples) { throw 'Incomplete timeout run' }

# Nearest rank, including the maximum observed sample. Times are in microseconds.
$summary = foreach ($ms in 1,5) {
    $group = @($rows | Where-Object { $_.BudgetMs -eq "$ms" })
    if ($group.Count -ne $Samples) { throw "Missing samples for $ms ms" }
    foreach ($method in 'PIXYUs','selectUs','WSAPollUs') {
        $times = @($group | ForEach-Object { [long]$_.$method } | Sort-Object)
        if ($times[0] -le 0) { throw "Invalid time for $method" }
        [pscustomobject]@{
            BudgetMs = $ms
            Method = $method.Substring(0, $method.Length - 2)
            Samples = $Samples
            P50us = $times[[math]::Ceiling(50 * $Samples / 100) - 1]
            P95us = $times[[math]::Ceiling(95 * $Samples / 100) - 1]
            P99us = $times[[math]::Ceiling(99 * $Samples / 100) - 1]
            MaxUs = $times[-1]
        }
    }
}
Set-Content -LiteralPath "$build/timeouts.csv" -Value $csv -Encoding ascii
$summary | Export-Csv -NoTypeInformation -Path "$build/timeout-summary.csv"
$summary | Format-Table -AutoSize

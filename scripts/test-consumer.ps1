# Run explicitly with Git, Goose v2026.6 and MSVC on PATH.
$ErrorActionPreference = 'Stop'
$work = Join-Path ([IO.Path]::GetTempPath()) ("pixy-consumer-" + [guid]::NewGuid())
New-Item -Type Directory $work | Out-Null
$previous = $env:GOOSE_HOME
Push-Location $work
try {
    $env:GOOSE_HOME = Join-Path $work 'cache'
    Copy-Item "$PSScriptRoot/../tests/consumer.goose" app.goose
    Write-Output "Consumer project $work"
    & goose.exe fetch app.goose
    if ($LASTEXITCODE) { throw 'Package download failed' }
    $entry = @(Get-ChildItem "$env:GOOSE_HOME/pkg" -Recurse -Filter pixy_net.goose)
    if ($entry.Count -ne 1) { throw 'Expected one downloaded package' }
    $head = git -C $entry[0].DirectoryName rev-parse HEAD
    if ($LASTEXITCODE -or !(Select-String -LiteralPath app.goose -SimpleMatch -Pattern "@$head`"")) {
        throw "Unexpected downloaded commit $head"
    }
    Write-Output "Downloaded $head"
    & goose.exe check app.goose --offline
    if ($LASTEXITCODE) { throw 'Offline check failed' }
    foreach ($mode in '--debug','-O2') {
        & goose.exe build app.goose --offline --cc msvc $mode -o app.exe
        if ($LASTEXITCODE) { throw "Build failed $mode" }
        & ./app.exe
        if ($LASTEXITCODE) { throw "Consumer failed $mode" }
    }
} finally {
    Pop-Location
    $env:GOOSE_HOME = $previous
}

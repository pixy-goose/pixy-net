$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$build = Join-Path $root 'build'
New-Item -ItemType Directory -Force -Path $build | Out-Null
# Goose v2026.6 can reuse cached objects when an included C file or header
# changes. Give the package, fault tests and C benchmark the same input key.
function Get-PixyNativeKey([string]$SourceRoot) {
    $inputs = @(
        Get-ChildItem -LiteralPath $SourceRoot -File
        foreach ($dir in 'native','tests','bench','examples') {
            Get-ChildItem -LiteralPath (Join-Path $SourceRoot $dir) -File -Recurse
        }
    ) | Where-Object { $_.Extension -in '.c','.h','.build' } | Sort-Object FullName
    $manifest = foreach ($file in $inputs) {
        $path = $file.FullName.Substring($SourceRoot.Length + 1).Replace('\', '/')
        $hash = (Get-FileHash -LiteralPath $file.FullName -Algorithm SHA256).Hash
        "$hash $path"
    }
    $stream = [IO.MemoryStream]::new([Text.Encoding]::UTF8.GetBytes(($manifest -join "`n")))
    try { return (Get-FileHash -InputStream $stream -Algorithm SHA256).Hash }
    finally { $stream.Dispose() }
}

$env:GOOSE_HOME = Join-Path $build ("home-" + (Get-PixyNativeKey $root).Substring(0, 32))
$env:GOOSE_PROGRESS = 'plain'

function Invoke-PixyProcess {
    param([string]$File, [string]$Arguments, [int]$Seconds = 60)
    $p = New-Object System.Diagnostics.Process
    $p.StartInfo.FileName = $File
    $p.StartInfo.WorkingDirectory = $root
    $p.StartInfo.Arguments = $Arguments
    $p.StartInfo.UseShellExecute = $false
    $p.StartInfo.CreateNoWindow = $true
    $p.StartInfo.RedirectStandardOutput = $true
    $p.StartInfo.RedirectStandardError = $true
    try {
        if (!$p.Start()) { throw "Cannot start $File" }
        $stdout = $p.StandardOutput.ReadToEndAsync()
        $stderr = $p.StandardError.ReadToEndAsync()
        if (!$p.WaitForExit($Seconds * 1000)) {
            $p.Kill()
            throw "Timed out after $Seconds seconds running $File $Arguments"
        }
        $result = $stdout.GetAwaiter().GetResult().Trim()
        $log = $stderr.GetAwaiter().GetResult().Trim()
        if ($log) { Write-Host $log }
        if ($p.ExitCode -ne 0) { throw "$File $Arguments failed ($($p.ExitCode)) $result" }
        if ($result) { Write-Output $result }
    } finally { $p.Dispose() }
}

function Build-PixyProgram {
    param([string]$Source, [string]$Name, [string]$Flags = '')
    Invoke-PixyProcess goose.exe "check $Source --offline"
    Invoke-PixyProcess goose.exe "build $Source --offline --cc msvc $Flags -o build/$Name.exe" 120
}

# Wait for the child's actual bound port instead of guessing or sleeping.
function Invoke-PixyPair([string]$Client) {
    $server = New-Object System.Diagnostics.Process
    $server.StartInfo.FileName = Join-Path $build 'echo_server.exe'
    $server.StartInfo.UseShellExecute = $false
    $server.StartInfo.CreateNoWindow = $true
    $server.StartInfo.RedirectStandardOutput = $true
    $server.StartInfo.RedirectStandardError = $true
    if (!$server.Start()) { throw 'Cannot start echo server' }
    try {
        $line = $server.StandardOutput.ReadLineAsync()
        if (!$line.Wait(5000)) { throw 'No echo server startup response' }
        if ($line.Result -notmatch '^READY ([0-9]+)$') { throw "Server startup failed $($line.Result)" }
        $port = $Matches[1]
        $response = Invoke-PixyProcess "$build/$Client.exe" $port 45
        if (!$server.WaitForExit(12000)) { throw 'Server did not exit after client disconnected' }
        if ($server.ExitCode -ne 0) {
            throw "Server failed $($server.StandardOutput.ReadToEnd()) $($server.StandardError.ReadToEnd())"
        }
        return $response
    } finally {
        if (!$server.HasExited) { $server.Kill() }
        $server.Dispose()
    }
}

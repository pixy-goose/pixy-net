$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$build = Join-Path $root 'build'
New-Item -ItemType Directory -Force -Path $build | Out-Null
$env:GOOSE_HOME = Join-Path $build 'home'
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

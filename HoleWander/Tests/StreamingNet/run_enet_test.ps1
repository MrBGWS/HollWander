[CmdletBinding()]
param(
    [string]$Godot = 'C:\Godot\Godot_v4.7.2-stable_win64.exe\Godot_v4.7.2-stable_win64_console.exe',
    [ValidateRange(1, 65535)][int]$Port = 28735,
    [ValidateRange(1, 300)][int]$TimeoutSeconds = 75,
    [switch]$Fungus
)

$ErrorActionPreference = 'Stop'
$Godot = (Resolve-Path -LiteralPath $Godot).Path
$project = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..\..')).Path
$runDir = Join-Path ([IO.Path]::GetTempPath()) ('streaming-net-enet-' + [guid]::NewGuid().ToString('N'))
$null = New-Item -ItemType Directory -Path $runDir
Write-Host "StreamingNet ENet integration: localhost UDP $Port; logs and test barriers: $runDir"

$roles = @('host', 'guest')
$children = @{}
$offsets = @{}
function Show-ProgressLogs {
    foreach ($role in $roles) {
        $file = Join-Path $runDir "$role.stdout.log"
        if (Test-Path -LiteralPath $file) {
            $lines = @(Get-Content -LiteralPath $file)
            for ($i = $offsets[$role]; $i -lt $lines.Count; $i++) { Write-Host $lines[$i] }
            $offsets[$role] = $lines.Count
        }
    }
}

$status = 1
try {
    foreach ($role in $roles) {
        $offsets[$role] = 0
        $arguments = @('--headless', '--fixed-fps', '1000', '--path', ('"{0}"' -f $project),
            'res://Tests/StreamingNet/streaming_net_enet_test.tscn', '--', $role, $Port, ('"{0}"' -f $runDir))
        if ($Fungus) { $arguments += 'fungus' }
        $children[$role] = Start-Process -PassThru -FilePath $Godot -ArgumentList $arguments `
            -RedirectStandardOutput (Join-Path $runDir "$role.stdout.log") `
            -RedirectStandardError (Join-Path $runDir "$role.stderr.log")
        # Cache the process handle before it can exit on Windows PowerShell.
        $null = $children[$role].Handle
    }
    $timer = [Diagnostics.Stopwatch]::StartNew()
    while ($true) {
        Show-ProgressLogs
        $exited = @($children.Values | Where-Object HasExited)
        if (@($exited | Where-Object { $_.ExitCode -ne 0 }).Count -gt 0 -or $exited.Count -eq 2) { break }
        if ($timer.Elapsed.TotalSeconds -ge $TimeoutSeconds) {
            Write-Warning "StreamingNet ENet exceeded launcher timeout ($TimeoutSeconds seconds)"
            break
        }
        Start-Sleep -Milliseconds 100
    }
    $status = 0
    foreach ($role in $roles) {
        $child = $children[$role]
        if (-not $child.HasExited) {
            $status = 1
            continue
        }
        $child.WaitForExit()
        $code = $child.ExitCode
        Write-Host "$role Godot exit code: $code"
        $pass = "[StreamingNet ENet $role] PASS"
        if ($code -ne 0 -or @(Get-Content -LiteralPath (Join-Path $runDir "$role.stdout.log")) -cnotcontains $pass) {
            Write-Warning "$role did not exit cleanly with its PASS marker"
            $status = 1
        }
    }
}
finally {
    foreach ($child in $children.Values) {
        if (-not $child.HasExited) {
            try { $child.Kill() }
            catch {
                # Godot may exit between the check and Kill.
                if (-not $child.HasExited) { Write-Warning "Could not stop Godot PID $($child.Id): $_" }
            }
            $null = $child.WaitForExit(2000)
        }
    }
    Show-ProgressLogs
    foreach ($role in $roles) {
        $file = Join-Path $runDir "$role.stderr.log"
        if ((Test-Path -LiteralPath $file) -and (Get-Item -LiteralPath $file).Length -gt 0) {
            Write-Host "${role} stderr:"
            Get-Content -LiteralPath $file | Write-Host
        }
    }
}
exit $status

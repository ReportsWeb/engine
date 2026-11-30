param(
    [Parameter(Mandatory = $true)][string]$Runtime,
    [Parameter(Mandatory = $true)][string]$Server,
    [string]$Version = '1.3.2',
    [ValidateSet('linux/amd64','linux/arm64')][string]$Platform = 'linux/amd64',
    [string]$Tag,
    [switch]$Push
)
$ErrorActionPreference = 'Stop'
(Get-Process -Id $PID).PriorityClass = 'BelowNormal'
$here = $PSScriptRoot
$Runtime = (Resolve-Path -LiteralPath $Runtime).Path
$Server = (Resolve-Path -LiteralPath $Server).Path
foreach ($f in 'server.mjs', 'pao-reports.wasm', 'NotoSansCJKjp-Regular.otf', 'package.json') {
    if (-not (Test-Path -LiteralPath (Join-Path $Server $f))) { throw "missing $f in $Server" }
}
$ctx = [IO.Path]::GetFullPath((Join-Path $here 'context'))
if ($ctx -ne ([IO.Path]::GetFullPath($here).TrimEnd('\') + '\context')) { throw 'Unsafe context path' }
if (Test-Path -LiteralPath $ctx) { Remove-Item -LiteralPath $ctx -Recurse -Force }
New-Item -ItemType Directory "$ctx\reports.web", "$ctx\server" | Out-Null
Get-ChildItem -LiteralPath $Server -Force | Where-Object Name -ne 'node_modules' | ForEach-Object { Copy-Item -LiteralPath $_.FullName -Destination "$ctx\server\" -Recurse }
Get-ChildItem -LiteralPath $Runtime -Force | Where-Object Name -ne 'server' | ForEach-Object { Copy-Item -LiteralPath $_.FullName -Destination "$ctx\reports.web\" -Recurse }
# Measure the machine-wide average immediately before every build. Retry after five minutes.
do {
    $samples = 1..3 | ForEach-Object { (Get-CimInstance Win32_Processor | Measure-Object -Property LoadPercentage -Average).Average; Start-Sleep -Seconds 5 }
    $cpu = ($samples | Measure-Object -Average).Average
    Write-Host "CPU average: $cpu %"
    if ($cpu -gt 60) { Start-Sleep -Seconds 300 }
} while ($cpu -gt 60)
$image = 'ghcr.io/reportsweb/engine'
$argsList = @('buildx', 'build', '--build-arg', "VERSION=$Version")
if ($Push) {
    if ($Tag) { throw '-Tag cannot be combined with -Push' }
    $argsList += @('--platform', 'linux/amd64,linux/arm64', '-t', "${image}:$Version", '-t', "${image}:$($Version -replace '^(\d+\.\d+)\..*$','$1')", '-t', "${image}:latest", '--push')
} else {
    if (-not $Tag) { $Tag = "${image}:$Version" }
    $argsList += @('--platform', $Platform, '-t', $Tag, '--load')
}
$argsList += $here
# Paths are passed as quoted native arguments. Logs remain in the staging directory.
$stdout = Join-Path $ctx 'build.stdout.log'
$stderr = Join-Path $ctx 'build.stderr.log'
$nativeArgs = $argsList | ForEach-Object { '"' + $_.Replace('"', '\"') + '"' }
$process = Start-Process -FilePath docker -ArgumentList $nativeArgs -PassThru -WindowStyle Hidden -RedirectStandardOutput $stdout -RedirectStandardError $stderr
try {
    $null = $process.Handle
    $process.PriorityClass = 'BelowNormal'
    if (-not $process.WaitForExit(1800000)) {
        & taskkill.exe /PID $process.Id /T /F | Out-Null
        throw 'docker build timed out after 1800 seconds'
    }
    Get-Content -LiteralPath $stdout, $stderr
    if ($process.ExitCode -ne 0) { throw "docker build failed: $($process.ExitCode)" }
} finally { $process.Dispose() }

<#
.SYNOPSIS
  Kiem tra va khoi dong cac host bridge cho donor iPhone (ban Windows cua
  loat run_*.sh trong vphone-icloud). S9 noi toi PC qua Wi-Fi LAN, khong
  can reverse tunnel nhu VM.

.DESCRIPTION
  Thanh phan mac dinh (dang nhap iCloud, legacy): mint :6972 + NAC :6973.
  Tuy chon: baa :6974 (strong), mescal :6975 (App Store Get), fpdi :6977
  (FPDI sign cho buyProduct doi iOS moi).

  Script chi in log kich thuoc/ma loi nhu cac bridge goc; khong in token.
  Log chi tiet ghi vao build\donor-logs\ (da gitignore).
  Noi dung chay dung ASCII de PowerShell 5.1 doc khong can BOM.
#>
[CmdletBinding()]
param(
    [string]$PhoneFrida = "",
    [string]$LanIp = "",
    [ValidateSet("mint", "nac", "baa", "mescal", "fpdi")]
    [string[]]$Components = @("mint", "nac"),
    [string]$Python = "python",
    [switch]$CheckOnly,
    [switch]$Stop
)

$ErrorActionPreference = "Stop"
$Here = Split-Path -Parent $MyInvocation.MyCommand.Path
$LogDir = Join-Path $Here "build\donor-logs"
$PidFile = Join-Path $Here "build\donor-bridge-pids.json"

$Bridges = @{
    mint   = @{ Script = "mint_bridge.py";          Port = 6972; Argv = @() }
    nac    = @{ Script = "absinthe_http_bridge.py"; Port = 6973; Argv = @("--phone", $PhoneFrida) }
    baa    = @{ Script = "baa_sign_bridge.py";      Port = 6974; Argv = @("--phone", $PhoneFrida) }
    mescal = @{ Script = "mescal_http_bridge.py";   Port = 6975; Argv = @("--phone", $PhoneFrida) }
    fpdi   = @{ Script = "fpdi_sign_bridge.py";     Port = 6977; Argv = @("--phone", $PhoneFrida) }
}
$NeedsFrida = @("nac", "baa", "mescal", "fpdi")

function Test-FridaImport {
    & $Python -c "import frida" 2>$null
    return ($LASTEXITCODE -eq 0)
}

function Test-Tcp([string]$HostName, [int]$Port, [int]$TimeoutMs = 3000) {
    $client = New-Object System.Net.Sockets.TcpClient
    try {
        $async = $client.BeginConnect($HostName, $Port, $null, $null)
        if (-not $async.AsyncWaitHandle.WaitOne($TimeoutMs)) { return $false }
        $client.EndConnect($async)
        return $true
    } catch { return $false } finally { $client.Close() }
}

if ($Stop) {
    if (Test-Path $PidFile) {
        $pids = Get-Content $PidFile -Raw | ConvertFrom-Json
        foreach ($entry in $pids) {
            $proc = Get-Process -Id $entry.Pid -ErrorAction SilentlyContinue
            if ($proc) { Stop-Process -Id $entry.Pid -Force; Write-Host "stopped $($entry.Name) (pid $($entry.Pid))" }
        }
        Remove-Item $PidFile -Force
    } else { Write-Host "no pidfile - no bridge started by this script is running." }
    return
}

Write-Host "== donor bridges: $($Components -join ', ') =="
& $Python --version
if ($Components | Where-Object { $_ -in $NeedsFrida }) {
    if (-not $PhoneFrida) { throw "missing -PhoneFrida (donor frida-server ip:27042)" }
    if (-not (Test-FridaImport)) { throw "missing Python package 'frida' matching donor frida-server: $Python -m pip install frida" }
    $phoneHost, $phonePort = $PhoneFrida.Split(":")
    if (-not (Test-Tcp $phoneHost ([int]$phonePort))) {
        throw "cannot reach donor frida-server at $PhoneFrida (donor must be unlocked, screen on, same LAN)"
    }
    Write-Host "donor frida OK: $PhoneFrida"
}
if ($Components -contains "mint") {
    if (Test-Tcp "127.0.0.1" 6971) { Write-Host "AnisetteMiddleware :6971 OK" }
    else { Write-Warning "AnisetteMiddleware not listening on 127.0.0.1:6971 yet - mint bridge will start but /v1/get_headers fails until it runs (dotnet, iCloudKitExtractor repo)." }
}
foreach ($name in $Components) {
    $port = $Bridges[$name].Port
    if ((Test-Tcp "127.0.0.1" $port 500)) { throw "port $port already in use - bridge $name may already be running; stop it or run -Stop first." }
}
if (-not $LanIp) {
    $LanIp = (Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue |
        Where-Object { $_.IPAddress -notmatch "^(127\.|169\.254\.)" -and $_.PrefixOrigin -ne "WellKnown" } |
        Select-Object -First 1 -ExpandProperty IPAddress)
    if (-not $LanIp) { throw "cannot auto-detect PC LAN IP - pass -LanIp <ip>" }
    Write-Warning "auto-detected LAN IP: $LanIp (verify it is the adapter the S9 uses)"
}

Write-Host ""
Write-Host "== S9 config plist (write to BOTH paths with a root shell, see docs/icloud-donor.md) =="
$mode = if ($Components -contains "baa") { "strong" } else { "legacy" }
Write-Host @"
bridgeURL        http://${LanIp}:6972
nacBridgeURL     http://${LanIp}:6973
attestationMode  $mode
mescalRelay      $($Components -contains "mescal")
"@

if ($CheckOnly) { Write-Host "`n-CheckOnly: no processes started."; return }

New-Item -ItemType Directory -Force $LogDir | Out-Null
# Upstream bridges print unicode (arrows etc.): on Windows/cp1252 that is a
# UnicodeEncodeError as soon as stdout is redirected to a file.
$env:PYTHONIOENCODING = "utf-8"
$env:PYTHONUTF8 = "1"
$started = @()
foreach ($name in $Components) {
    $b = $Bridges[$name]
    $scriptPath = Join-Path $Here $b.Script
    $log = Join-Path $LogDir "$name.log"
    $argv = @("-u", $scriptPath) + $b.Argv
    $proc = Start-Process -FilePath $Python -ArgumentList $argv -WorkingDirectory $Here `
        -RedirectStandardOutput $log -RedirectStandardError "$log.err" -PassThru -WindowStyle Hidden
    $started += @{ Name = $name; Pid = $proc.Id; Port = $b.Port }
    Write-Host "started $name (pid $($proc.Id), :$($b.Port)) - log: $log"
}
$started | ConvertTo-Json | Set-Content -Path $PidFile -Encoding ASCII
foreach ($entry in $started) {
    # Bridges probe their upstream before listening, so poll a few seconds.
    # Any HTTP status counts as listening: mint /health proxies the upstream
    # middleware health and legitimately reports it unhealthy while down.
    $state = "NOT LISTENING - see log"
    for ($try = 0; $try -lt 8; $try++) {
        try {
            $r = Invoke-WebRequest -UseBasicParsing -TimeoutSec 3 "http://127.0.0.1:$($entry.Port)/health"
            $state = "OK (HTTP $($r.StatusCode))"; break
        } catch {
            if ($_.Exception.Response -and $_.Exception.Response.StatusCode) {
                $state = "listening (HTTP $([int]$_.Exception.Response.StatusCode))"; break
            }
            Start-Sleep -Seconds 1
        }
    }
    Write-Host "$($entry.Name) /health: $state"
}
Write-Host "Stop all: .\start-donor-bridges.ps1 -Stop"

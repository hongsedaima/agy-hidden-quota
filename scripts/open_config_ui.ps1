param(
  [int]$Port = 18765,
  [switch]$NoBrowser
)

$ErrorActionPreference = "Stop"
$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$PyScript = Join-Path $ScriptDir "config_server.py"
if (-not (Test-Path -LiteralPath $PyScript)) {
  throw "未找到 config_server.py: $PyScript"
}

# 检查是否已有实例在跑，若在跑直接打开页面秒退；若未跑则脱离当前会话后台常驻拉起并打开浏览器
$healthUrl = "http://127.0.0.1:$Port/api/health"
$alreadyUp = $false
try {
  $resp = & curl.exe --noproxy "*" -sS -m 1 $healthUrl 2>$null
  if ($LASTEXITCODE -eq 0 -and $resp -match '"agy-hidden-quota-config"') {
    $alreadyUp = $true
  }
} catch {}

if (-not $alreadyUp) {
  $pyCmd = Get-Command python -ErrorAction SilentlyContinue
  $pyExe = if ($pyCmd -and $pyCmd.Source) { $pyCmd.Source } else { "python" }
  $cmdLine = "`"$pyExe`" -B -X utf8 `"$PyScript`" --port $Port"
  $launched = $false
  try {
    $si = New-CimInstance -ClassName Win32_ProcessStartup -Property @{ ShowWindow = [uint16]0 } -ClientOnly
    $res = Invoke-CimMethod -ClassName Win32_Process -MethodName Create -Arguments @{
      CommandLine               = $cmdLine
      ProcessStartupInformation = $si
    }
    if ($res -and $res.ReturnValue -eq 0) { $launched = $true }
  } catch {}
  if (-not $launched) {
    Start-Process -FilePath $pyExe -ArgumentList @("-B", "-X", "utf8", $PyScript, "--port", "$Port") -WindowStyle Hidden | Out-Null
  }
  for ($i = 0; $i -lt 15; $i++) {
    Start-Sleep -Milliseconds 200
    $chk = & curl.exe --noproxy "*" -sS -m 1 $healthUrl 2>$null
    if ($LASTEXITCODE -eq 0 -and $chk -match '"agy-hidden-quota-config"') { break }
  }
}

$uiUrl = "http://127.0.0.1:$Port/"
if (-not $NoBrowser) {
  Start-Process $uiUrl | Out-Null
}
Write-Output "AGY_CONFIG_UI_READY=$uiUrl"

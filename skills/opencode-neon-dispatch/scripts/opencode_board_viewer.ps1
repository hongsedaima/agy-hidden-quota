param(
  [Parameter(Mandatory = $true)]
  [string]$BoardLogPath,

  [string]$PidFilePath = "",

  [string]$TabTitle = "OpenCode 执行看板",

  [string]$HeaderSubtitle = "本会话专属独立标签页 · 顺序 · 计划 · 结果"
)

[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
$OutputEncoding = [System.Text.Encoding]::UTF8

if ($PSVersionTable.PSVersion.Major -lt 7) {
  throw "OpenCode 看板窗口必须使用 PowerShell 7 (pwsh.exe) 运行，禁止使用 PowerShell 5。"
}

$Host.UI.RawUI.WindowTitle = $TabTitle

$dir = Split-Path -Parent $BoardLogPath
if (-not (Test-Path -LiteralPath $dir)) {
  New-Item -ItemType Directory -Force -Path $dir | Out-Null
}
if ([string]::IsNullOrWhiteSpace($PidFilePath)) {
  $PidFilePath = Join-Path $dir "board-viewer.pid"
}
Set-Content -LiteralPath $PidFilePath -Value "$PID" -Encoding UTF8

if (-not (Test-Path -LiteralPath $BoardLogPath)) {
  Set-Content -LiteralPath $BoardLogPath -Value "" -Encoding UTF8
}

Clear-Host
Write-Host "====================================================================" -ForegroundColor Cyan
Write-Host ("  " + $TabTitle) -ForegroundColor Cyan
Write-Host ("  " + $HeaderSubtitle) -ForegroundColor DarkCyan
Write-Host "====================================================================" -ForegroundColor Cyan
Write-Host ""

Get-Content -LiteralPath $BoardLogPath -Encoding UTF8 -Tail 80 -Wait | ForEach-Object {
  $line = $_
  if ($line -match "^─") {
    Write-Host $line -ForegroundColor DarkCyan
  } elseif ($line -match "^【顺序】") {
    Write-Host $line -ForegroundColor Cyan
  } elseif ($line -match "^【计划】") {
    Write-Host $line -ForegroundColor White
  } elseif ($line -match "^【结果】\s*✅" -or $line -match "^✅" -or $line -match "^🎉" -or $line -match "^═") {
    Write-Host $line -ForegroundColor Green
  } elseif ($line -match "^【结果】\s*(⚠️|❌)" -or $line -match "^(⚠️|❌)" -or $line -match "^📌") {
    Write-Host $line -ForegroundColor Yellow
  } elseif ($line -match "^【结果】\s*🔄") {
    Write-Host $line -ForegroundColor Cyan
  } elseif ($line -match "^【进度】") {
    Write-Host $line -ForegroundColor DarkGray
  } else {
    Write-Host $line
  }
}

[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
$OutputEncoding = [System.Text.Encoding]::UTF8
$Host.UI.RawUI.WindowTitle = "📌 OpenCode 请重新登录"

$loginCmd = "opencode auth login --standalone google-ai-plan"
$copiedOk = $false
try {
  $clipExe = Join-Path $env:SystemRoot "System32\clip.exe"
  if (Test-Path -LiteralPath $clipExe) {
    & cmd.exe /c "echo|set /p=`"$loginCmd`"| `"$clipExe`"" 2>$null
    if ($LASTEXITCODE -eq 0) { $copiedOk = $true }
  }
  if (-not $copiedOk) {
    Set-Clipboard -Value $loginCmd -ErrorAction Stop
    $copiedOk = $true
  }
} catch {}

try { [System.Media.SystemSounds]::Asterisk.Play() } catch {}

Clear-Host
Write-Host "====================================================================" -ForegroundColor Yellow
Write-Host "  📌 OpenCode 第三方登录尚未授权或满 7 天已到期" -ForegroundColor Yellow
Write-Host "====================================================================" -ForegroundColor Yellow
Write-Host ""
Write-Host "  · 当前任务已 0 打断无缝切回下一顺位继续执行；" -ForegroundColor Gray
if ($copiedOk) {
  Write-Host "  · 下方重登命令已自动复制到剪贴板，在下方直接粘贴（Ctrl+V / 右键）回车即可执行：" -ForegroundColor Cyan
} else {
  Write-Host "  · 请直接复制下方命令并在当前窗口粘贴回车执行：" -ForegroundColor Cyan
}
Write-Host ""
Write-Host "    $loginCmd" -ForegroundColor Green
Write-Host ""

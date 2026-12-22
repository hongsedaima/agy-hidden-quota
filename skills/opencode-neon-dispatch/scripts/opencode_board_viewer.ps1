param(
  [Parameter(Mandatory = $true)]
  [string]$BoardLogPath,

  [string]$PidFilePath = "",

  [string]$ActiveRunsDir = "",

  [string]$TabTitle = "OpenCode 执行看板",

  [string]$HeaderSubtitle = "本会话独立进度标签页 · 任务完成后自动关闭本标签"
)

[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
$OutputEncoding = [System.Text.Encoding]::UTF8

if ($PSVersionTable.PSVersion.Major -lt 7) {
  throw "OpenCode 看板窗口必须使用 PowerShell 7 (pwsh.exe) 运行。"
}

$Host.UI.RawUI.WindowTitle = $TabTitle

$dir = Split-Path -Parent $BoardLogPath
if (-not (Test-Path -LiteralPath $dir)) {
  New-Item -ItemType Directory -Force -Path $dir | Out-Null
}
if ([string]::IsNullOrWhiteSpace($PidFilePath)) {
  $PidFilePath = Join-Path $dir "viewer.pid"
}
if ([string]::IsNullOrWhiteSpace($ActiveRunsDir)) {
  $ActiveRunsDir = Join-Path $dir "active"
}
Set-Content -LiteralPath $PidFilePath -Value "$PID" -Encoding UTF8

if (-not (Test-Path -LiteralPath $BoardLogPath)) {
  Set-Content -LiteralPath $BoardLogPath -Value "" -Encoding UTF8
}

function Write-StyledBoardLine {
  param([string]$line)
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

function Test-HasLiveSessionRuns {
  if (-not (Test-Path -LiteralPath $ActiveRunsDir)) { return $false }
  $files = @(Get-ChildItem -LiteralPath $ActiveRunsDir -Filter "*.json" -File -ErrorAction SilentlyContinue)
  foreach ($f in $files) {
    try {
      $info = (Get-Content -LiteralPath $f.FullName -Raw -Encoding UTF8) | ConvertFrom-Json
      if ($info -and $info.pid) {
        $p = Get-Process -Id ([int]$info.pid) -ErrorAction SilentlyContinue
        if ($p -and $p.ProcessName -match '^(pwsh|powershell)$') {
          return $true
        }
      }
    } catch {}
    Remove-Item -LiteralPath $f.FullName -Force -ErrorAction SilentlyContinue
  }
  return $false
}

Clear-Host
Write-Host "====================================================================" -ForegroundColor Cyan
Write-Host ("  " + $TabTitle) -ForegroundColor Cyan
Write-Host ("  " + $HeaderSubtitle) -ForegroundColor DarkCyan
Write-Host "====================================================================" -ForegroundColor Cyan
Write-Host ""

$offset = [int64]0
$sawAnyActivity = $false
$idleTicksAfterFinish = 0

try {
  while ($true) {
    if (Test-Path -LiteralPath $BoardLogPath) {
      $fs = [System.IO.FileStream]::new($BoardLogPath, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
      try {
        if ($fs.Length -lt $offset) { $offset = 0 }
        if ($fs.Length -gt $offset) {
          $null = $fs.Seek($offset, [System.IO.SeekOrigin]::Begin)
          $sr = [System.IO.StreamReader]::new($fs, [System.Text.Encoding]::UTF8, $true, 4096, $true)
          try {
            $chunk = $sr.ReadToEnd()
            $offset = $fs.Position
          } finally {
            $sr.Dispose()
          }
          if (-not [string]::IsNullOrEmpty($chunk)) {
            $sawAnyActivity = $true
            $lines = $chunk -split "\r?\n"
            for ($i = 0; $i -lt $lines.Count; $i++) {
              if ($i -eq ($lines.Count - 1) -and $lines[$i] -eq "") { continue }
              Write-StyledBoardLine -line $lines[$i]
            }
          }
        }
      } finally {
        $fs.Dispose()
      }
    }

    $closeSig = Join-Path $dir "close.signal"
    if (Test-Path -LiteralPath $closeSig) {
      Remove-Item -LiteralPath $closeSig -Force -ErrorAction SilentlyContinue
      break
    }

    $hasLive = Test-HasLiveSessionRuns
    if ($hasLive) {
      $sawAnyActivity = $true
      $idleTicksAfterFinish = 0
    } elseif ($sawAnyActivity) {
      $idleTicksAfterFinish++
      # 任务收尾展示约 2.2 秒结果后自动退出当前标签页；当最后一个标签页退出时，该专属终端窗口自动一并关闭
      if ($idleTicksAfterFinish -ge 9) {
        Write-Host "  ✓ 本会话当前批次已执行完毕，正在自动关闭标签页..." -ForegroundColor DarkGray
        Start-Sleep -Milliseconds 350
        break
      }
    } else {
      $idleTicksAfterFinish++
      if ($idleTicksAfterFinish -ge 40) { break }
    }

    Start-Sleep -Milliseconds 250
  }
} catch {
  # 吞掉任何收尾竞争异常，确保永远以退出码 0 干净结束，避免触发终端非零退出码驻留提示
} finally {
  Remove-Item -LiteralPath $PidFilePath -Force -ErrorAction SilentlyContinue
}
[Environment]::Exit(0)

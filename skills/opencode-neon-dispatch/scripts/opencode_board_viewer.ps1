param(
  [Parameter(Mandatory = $true)]
  [string]$BoardLogPath,

  [string]$PidFilePath = "",

  [string]$ActiveRunsDir = "",

  [string]$StatusFilePath = "",

  [string]$TabTitle = "OpenCode 执行看板",

  [string]$HeaderSubtitle = "独立任务标签页 · 实时关键进展 · 完成后 5 秒自动关闭",

  [int]$CloseCountdownSeconds = 5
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
if ([string]::IsNullOrWhiteSpace($StatusFilePath)) {
  $StatusFilePath = Join-Path $dir "status.txt"
}
Set-Content -LiteralPath $PidFilePath -Value "$PID" -Encoding UTF8

if (-not (Test-Path -LiteralPath $BoardLogPath)) {
  Set-Content -LiteralPath $BoardLogPath -Value "" -Encoding UTF8
}

function Write-StyledBoardLine {
  param([string]$line)
  if ($line -match "^─") {
    Write-Host $line -ForegroundColor DarkCyan
  } elseif ($line -match "^(【任务】|【顺序】)") {
    Write-Host $line -ForegroundColor Cyan
  } elseif ($line -match "^(【资源】|【切换】)") {
    Write-Host $line -ForegroundColor DarkYellow
  } elseif ($line -match "^【计划】") {
    Write-Host $line -ForegroundColor White
  } elseif ($line -match "^【进展】") {
    Write-Host $line -ForegroundColor Cyan
  } elseif ($line -match "^\s*•\s*\[") {
    Write-Host $line -ForegroundColor Gray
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

function Read-LiveStatusText {
  if (-not (Test-Path -LiteralPath $StatusFilePath)) { return "正在执行任务" }
  try {
    $fs = [System.IO.FileStream]::new($StatusFilePath, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
    try {
      $sr = [System.IO.StreamReader]::new($fs, [System.Text.Encoding]::UTF8, $true)
      try {
        $raw = $sr.ReadToEnd()
      } finally {
        $sr.Dispose()
      }
    } finally {
      $fs.Dispose()
    }
    $first = (($raw -split "\r?\n") | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | Select-Object -First 1)
    if ([string]::IsNullOrWhiteSpace($first)) { return "正在执行任务" }
    return ($first.Trim() -replace '\s{2,}', ' ')
  } catch {
    return "正在执行任务"
  }
}

function Format-ElapsedText {
  param([int]$TotalSeconds)
  if ($TotalSeconds -lt 0) { $TotalSeconds = 0 }
  $m = [int][math]::Floor($TotalSeconds / 60)
  $s = $TotalSeconds % 60
  if ($m -gt 0) {
    return ("{0:D2}分{1:D2}秒" -f $m, $s)
  }
  return ("{0}秒" -f $s)
}

$script:statusLineRendered = $false
$script:lastStatusSec = -1
$script:lastStatusText = ""
$viewerStart = Get-Date

function Clear-LiveStatusLine {
  if ($script:statusLineRendered) {
    Write-Host -NoNewline ("`r" + (" " * 96) + "`r")
    $script:statusLineRendered = $false
  }
}

function Render-LiveStatusLine {
  $elapsedSec = [int]((Get-Date) - $viewerStart).TotalSeconds
  if ($elapsedSec -eq $script:lastStatusSec) { return }
  $script:lastStatusSec = $elapsedSec
  $statusMsg = Read-LiveStatusText
  $dur = Format-ElapsedText -TotalSeconds $elapsedSec
  $composed = ("{0} · 已用时 {1}" -f $statusMsg, $dur)
  if ($composed.Length -gt 88) {
    $composed = $composed.Substring(0, 87) + "…"
  }
  $padLen = [Math]::Max(0, $script:lastStatusText.Length - $composed.Length)
  Write-Host -NoNewline ("`r  ⏳ " + $composed + (" " * $padLen)) -ForegroundColor DarkGray
  $script:lastStatusText = $composed
  $script:statusLineRendered = $true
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
            Clear-LiveStatusLine
            $sawAnyActivity = $true
            $lines = $chunk -split "\r?\n"
            for ($i = 0; $i -lt $lines.Count; $i++) {
              if ($i -eq ($lines.Count - 1) -and $lines[$i] -eq "") { continue }
              Write-StyledBoardLine -line $lines[$i]
            }
            $script:lastStatusSec = -1
          }
        }
      } finally {
        $fs.Dispose()
      }
    }

    $closeSig = Join-Path $dir "close.signal"
    if (Test-Path -LiteralPath $closeSig) {
      Remove-Item -LiteralPath $closeSig -Force -ErrorAction SilentlyContinue
      Clear-LiveStatusLine
      break
    }

    $hasLive = Test-HasLiveSessionRuns
    if ($hasLive) {
      $sawAnyActivity = $true
      $idleTicksAfterFinish = 0
      Render-LiveStatusLine
    } elseif ($sawAnyActivity) {
      $idleTicksAfterFinish++
      # 先多等 1 个轮询周期确保最后一行结果完整刷出，再执行 5 秒可见倒计时后自动关闭标签/窗口
      if ($idleTicksAfterFinish -ge 2) {
        Clear-LiveStatusLine
        $resumed = $false
        $totalSec = [Math]::Max(1, $CloseCountdownSeconds)
        Write-Host ""
        for ($sec = $totalSec; $sec -ge 1; $sec--) {
          Write-Host -NoNewline ("`r  ⏳ 任务已结束，本标签页将在 {0} 秒后自动关闭...   " -f $sec) -ForegroundColor DarkGray
          for ($sub = 0; $sub -lt 4; $sub++) {
            Start-Sleep -Milliseconds 250
            if (Test-HasLiveSessionRuns) {
              $resumed = $true
              break
            }
          }
          if ($resumed) { break }
        }
        if ($resumed) {
          Write-Host ("`r" + (" " * 64) + "`r") -NoNewline
          $idleTicksAfterFinish = 0
          $script:lastStatusSec = -1
          continue
        }
        Write-Host ""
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
  Clear-LiveStatusLine
  Remove-Item -LiteralPath $PidFilePath -Force -ErrorAction SilentlyContinue
}
[Environment]::Exit(0)

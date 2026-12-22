param(
  [Parameter(Mandatory = $true)]
  [string]$ProjectRoot,

  [string]$OrderLabel = "",

  [Parameter(Mandatory = $true)]
  [string]$StageTitle,

  [Parameter(Mandatory = $true)]
  [Alias("CoreSteps")]
  [string]$PlanSteps,

  [string]$BriefPath = "",

  [string]$Model = "google-ai-plan/gemini-4-neon#high",

  [string]$ApiFallbackModel = "",

  [switch]$EnableApiFallback,

  [double]$Rolling30dUsdCap = 0,

  [string]$SessionTag = "",

  [string]$SessionKey = "",

  [int]$TimeoutSeconds = 900,

  [string]$BoardDirOverride = "",

  [int]$SelfTestMockSleepMs = 0,

  [switch]$ResetCooldown
)

$ErrorActionPreference = "Stop"
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
$OutputEncoding = [System.Text.Encoding]::UTF8

if ($PSVersionTable.PSVersion.Major -lt 7) {
  throw "必须使用 PowerShell 7 (pwsh) 调用 run_opencode_visible.ps1，禁止使用 PowerShell 5 (powershell.exe)。"
}

$ResolvedRoot = (Resolve-Path -LiteralPath $ProjectRoot).Path

function Resolve-Pwsh7Path {
  $candidates = @("C:\Program Files\PowerShell\7\pwsh.exe")
  $cmd = Get-Command pwsh -ErrorAction SilentlyContinue
  if ($cmd -and $cmd.Source) {
    $candidates = @($cmd.Source) + $candidates
  }
  foreach ($p in $candidates) {
    if (-not [string]::IsNullOrWhiteSpace($p) -and (Test-Path $p)) {
      return $p
    }
  }
  throw "未找到 PowerShell 7 (pwsh.exe)，已阻断执行，禁止回退 PowerShell 5。"
}

function ConvertTo-PlainBoardText {
  param([string]$Text)
  if ([string]::IsNullOrWhiteSpace($Text)) { return "" }
  $clean = $Text -replace '`[^`]*`', ''
  $clean = $clean -replace '[A-Za-z]:\\[^\s，。；、）\)]+', ''
  $clean = $clean -replace '(?:(?<=\s)|^)/(?:[\w\-\.]+/)+[\w\-\.]*', ''
  $clean = $clean -replace '\b[\w\-\.\/]+\.(js|mjs|cjs|ts|tsx|jsx|vue|wxml|wxss|wxs|json|jsonc|py|md|ps1|cmd|bat|sh|html|css|scss|svg|yaml|yml|toml|sql|log|txt)\b', ''
  $clean = $clean -replace '(?:(?<=\s)|^)--?[A-Za-z][\w\-]*', ''
  $clean = $clean -replace '\b[A-Za-z_]\w*\s*\([^\)]*\)', ''
  $clean = $clean -replace '\b[0-9a-f]{7,40}\b', ''
  $clean = $clean -replace '（\s*）|\(\s*\)', ''
  $clean = $clean -replace '\s{2,}', ' '
  return $clean.Trim()
}

# 1. 第 1 秒原子建立私有沙盒并迁入任务单，彻底消除同项目并发覆盖与 Windows 句柄抢锁
$TempDir = Join-Path $ResolvedRoot "temp"
if (-not (Test-Path -LiteralPath $TempDir)) {
  New-Item -ItemType Directory -Force -Path $TempDir | Out-Null
}
$InputBriefPath = if ([string]::IsNullOrWhiteSpace($BriefPath)) {
  Join-Path $TempDir "opencode-brief.md"
} elseif ([System.IO.Path]::IsPathRooted($BriefPath)) {
  $BriefPath
} else {
  Join-Path $ResolvedRoot $BriefPath
}
if (-not (Test-Path -LiteralPath $InputBriefPath)) {
  throw "Task brief not found: $InputBriefPath"
}

$rand4 = ([guid]::NewGuid().ToString("N")).Substring(0, 4)
$RunId = "{0}-{1}-{2}" -f (Get-Date -Format "HHmmss"), $PID, $rand4
$ProjectName = Split-Path -Leaf $ResolvedRoot
if ([string]::IsNullOrWhiteSpace($ProjectName)) { $ProjectName = "项目" }
$CleanTag = ConvertTo-PlainBoardText $SessionTag
$JobBadge = if ([string]::IsNullOrWhiteSpace($CleanTag)) {
  "[{0} #{1}]" -f $ProjectName, $rand4
} else {
  "[{0}·{1} #{2}]" -f $ProjectName, $CleanTag, $rand4
}

$RunSandboxRel = "temp\oc-$RunId"
$RunSandboxRelSlash = "temp/oc-$RunId"
$RunSandboxDir = Join-Path $ResolvedRoot $RunSandboxRel
New-Item -ItemType Directory -Force -Path $RunSandboxDir | Out-Null

$PrivateBriefPath = Join-Path $RunSandboxDir "brief.md"
Move-Item -LiteralPath $InputBriefPath -Destination $PrivateBriefPath -Force

$PlainResultPath = Join-Path $RunSandboxDir "plain-result.txt"
$TechOutPath = Join-Path $RunSandboxDir "tech-stdout.log"
$TechErrPath = Join-Path $RunSandboxDir "tech-stderr.log"
$runnerBat = Join-Path $RunSandboxDir "run.cmd"

# 2. 看板目录与跨进程命名互斥锁准备
$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$ViewerScript = Join-Path $ScriptDir "opencode_board_viewer.ps1"
$BoardDir = if (-not [string]::IsNullOrWhiteSpace($BoardDirOverride)) {
  $BoardDirOverride
} else {
  Join-Path $env:LOCALAPPDATA "opencode-visible-board"
}
if (-not (Test-Path -LiteralPath $BoardDir)) {
  New-Item -ItemType Directory -Force -Path $BoardDir | Out-Null
}
$ActiveRunsDir = Join-Path $BoardDir "active-runs"
if (-not (Test-Path -LiteralPath $ActiveRunsDir)) {
  New-Item -ItemType Directory -Force -Path $ActiveRunsDir | Out-Null
}
$ActiveRunFile = Join-Path $ActiveRunsDir "$RunId.json"
$CooldownFile = Join-Path $BoardDir "plan-quota-cooldown.json"
$ApiCooldownFile = Join-Path $BoardDir "api-quota-cooldown.json"
$OverviewLog = Join-Path $BoardDir "overview-quota.log"
$OverviewPidFile = Join-Path $BoardDir "overview-viewer.pid"

# 按会话独立分标签页：优先读取 Antigravity 会话 ID，保证不同会话各自独立标签页、同会话多步复用同一标签页
$RawSessionIdentity = if (-not [string]::IsNullOrWhiteSpace($SessionKey)) {
  $SessionKey.Trim()
} elseif (-not [string]::IsNullOrWhiteSpace($env:ANTIGRAVITY_ROOT_CONVERSATION_ID)) {
  $env:ANTIGRAVITY_ROOT_CONVERSATION_ID.Trim()
} elseif (-not [string]::IsNullOrWhiteSpace($env:ANTIGRAVITY_CONVERSATION_ID)) {
  $env:ANTIGRAVITY_CONVERSATION_ID.Trim()
} elseif (-not [string]::IsNullOrWhiteSpace($CleanTag)) {
  "$ResolvedRoot|$CleanTag"
} else {
  "$ResolvedRoot|default"
}

$sha = [System.Security.Cryptography.SHA256]::Create()
try {
  $dirBytes = [System.Text.Encoding]::UTF8.GetBytes($BoardDir.ToLowerInvariant())
  $dirHash = ([BitConverter]::ToString($sha.ComputeHash($dirBytes)) -replace '-', '').Substring(0, 12)
  $sessBytes = [System.Text.Encoding]::UTF8.GetBytes($RawSessionIdentity.ToLowerInvariant())
  $SessionHash = ([BitConverter]::ToString($sha.ComputeHash($sessBytes)) -replace '-', '').Substring(0, 12).ToLowerInvariant()
} finally {
  $sha.Dispose()
}

$ConvShort = if ($RawSessionIdentity -match '^[0-9a-fA-F]{4,}') {
  $RawSessionIdentity.Substring(0, 4).ToLowerInvariant()
} else {
  $SessionHash.Substring(0, 4)
}

$SessionTabTitle = if ([string]::IsNullOrWhiteSpace($CleanTag)) {
  "{0} #{1}" -f $ProjectName, $ConvShort
} else {
  "{0}·{1} #{2}" -f $ProjectName, $CleanTag, $ConvShort
}

$SessionDir = Join-Path (Join-Path $BoardDir "sessions") $SessionHash
if (-not (Test-Path -LiteralPath $SessionDir)) {
  New-Item -ItemType Directory -Force -Path $SessionDir | Out-Null
}
$BoardLog = Join-Path $SessionDir "board.log"
$BoardPidFile = Join-Path $SessionDir "viewer.pid"
$SeqFile = Join-Path $SessionDir "step-seq.txt"
$BoardMutexName = if ([string]::IsNullOrWhiteSpace($BoardDirOverride)) {
  "Local\OpenCodeVisibleBoardMutex_v2"
} else {
  "Local\OpenCodeVisibleBoardMutex_$dirHash"
}

function Invoke-WithBoardMutex {
  param([scriptblock]$Action)
  $mtx = New-Object System.Threading.Mutex($false, $BoardMutexName)
  $acquired = $false
  try {
    try {
      $acquired = $mtx.WaitOne(8000)
    } catch [System.Threading.AbandonedMutexException] {
      $acquired = $true
    }
    if (-not $acquired) {
      throw "获取 OpenCode 看板跨进程互斥锁超时。"
    }
    return (& $Action)
  } finally {
    if ($acquired) {
      try { $mtx.ReleaseMutex() } catch {}
    }
    $mtx.Dispose()
  }
}

function Write-Utf8Atomic {
  param([string]$TargetPath, [string]$Content)
  $parent = Split-Path -Parent $TargetPath
  if (-not (Test-Path -LiteralPath $parent)) {
    New-Item -ItemType Directory -Force -Path $parent | Out-Null
  }
  $tmpPath = "{0}.{1}.{2}.tmp" -f $TargetPath, $PID, ([guid]::NewGuid().ToString("N").Substring(0, 6))
  [System.IO.File]::WriteAllText($tmpPath, $Content, [System.Text.UTF8Encoding]::new($false))
  [System.IO.File]::Move($tmpPath, $TargetPath, $true)
}

function Sync-AndCountActiveRuns {
  $aliveCount = 0
  if (Test-Path -LiteralPath $ActiveRunsDir) {
    foreach ($f in (Get-ChildItem -LiteralPath $ActiveRunsDir -Filter "*.json" -File -ErrorAction SilentlyContinue)) {
      $keep = $false
      try {
        $info = (Get-Content -LiteralPath $f.FullName -Raw -Encoding UTF8) | ConvertFrom-Json
        if ($info -and $info.pid) {
          $p = Get-Process -Id ([int]$info.pid) -ErrorAction SilentlyContinue
          if ($p -and $p.ProcessName -match '^(pwsh|powershell)$') {
            $keep = $true
            $aliveCount++
          }
        }
      } catch {}
      if (-not $keep) {
        Remove-Item -LiteralPath $f.FullName -Force -ErrorAction SilentlyContinue
      }
    }
  }
  return [math]::Max(1, $aliveCount)
}

function Register-ActiveRun {
  return (Invoke-WithBoardMutex {
    $payload = @{
      pid       = $PID
      runId     = $RunId
      badge     = $JobBadge
      root      = $ResolvedRoot
      startedAt = (Get-Date -Format "o")
    } | ConvertTo-Json -Compress
    Write-Utf8Atomic -TargetPath $ActiveRunFile -Content $payload
    return (Sync-AndCountActiveRuns)
  })
}

function Get-ParallelHint {
  $cnt = Invoke-WithBoardMutex { return (Sync-AndCountActiveRuns) }
  if ($cnt -gt 1) {
    return (" · 当前 {0} 个任务并行" -f $cnt)
  }
  return ""
}

function Unregister-ActiveRun {
  try {
    Invoke-WithBoardMutex {
      if (Test-Path -LiteralPath $ActiveRunFile) {
        Remove-Item -LiteralPath $ActiveRunFile -Force -ErrorAction SilentlyContinue
      }
    } | Out-Null
  } catch {}
}

function Stop-LegacyPs5Viewer {
  try {
    $legacy = Get-CimInstance Win32_Process -Filter "Name = 'powershell.exe'" -ErrorAction SilentlyContinue |
      Where-Object { $_.CommandLine -like "*opencode_board_viewer.ps1*" }
    foreach ($p in $legacy) {
      Stop-Process -Id $p.ProcessId -Force -ErrorAction SilentlyContinue
    }
  } catch {}
}

function Test-BoardViewerPidAlive {
  param([string]$TargetPidFile)
  if (-not (Test-Path -LiteralPath $TargetPidFile)) { return $false }
  $rawPid = (Get-Content -LiteralPath $TargetPidFile -Raw -Encoding UTF8).Trim()
  if ($rawPid -notmatch '^\d+$') { return $false }
  $targetPid = [int]$rawPid
  $proc = Get-Process -Id $targetPid -ErrorAction SilentlyContinue
  if (-not $proc -or $proc.ProcessName -ne "pwsh") { return $false }
  try {
    $cim = Get-CimInstance Win32_Process -Filter "ProcessId = $targetPid" -ErrorAction SilentlyContinue
    if ($cim -and ($cim.CommandLine -like "*opencode_board_viewer.ps1*")) {
      return $true
    }
  } catch {
    return $true
  }
  return $false
}

function Start-SingleWindowViewerTab {
  param([string]$TargetLog, [string]$TargetPidFile, [string]$Title, [string]$Subtitle)
  if (-not (Test-Path -LiteralPath $TargetLog)) {
    Write-Utf8Atomic -TargetPath $TargetLog -Content ""
  }
  if (Test-BoardViewerPidAlive -TargetPidFile $TargetPidFile) { return }
  $wtCmd = Get-Command wt.exe -ErrorAction SilentlyContinue
  $launched = $false
  if ($wtCmd -and $wtCmd.Source -and (Test-Path -LiteralPath $wtCmd.Source)) {
    try {
      & $wtCmd.Source -w 0 new-tab --suppressApplicationTitle --title $Title $PwshExe -NoExit -NoProfile -ExecutionPolicy Bypass -File $ViewerScript -BoardLogPath $TargetLog -PidFilePath $TargetPidFile -TabTitle $Title -HeaderSubtitle $Subtitle | Out-Null
      $launched = $true
    } catch {}
  }
  if (-not $launched) {
    try {
      $si = New-CimInstance -ClassName Win32_ProcessStartup -ClientOnly
      $si.ShowWindow = [uint16]4
      $cmd = "`"$PwshExe`" -NoExit -NoProfile -ExecutionPolicy Bypass -File `"$ViewerScript`" -BoardLogPath `"$TargetLog`" -PidFilePath `"$TargetPidFile`" -TabTitle `"$Title`" -HeaderSubtitle `"$Subtitle`""
      $res = Invoke-CimMethod -ClassName Win32_Process -MethodName Create -Arguments @{ CommandLine = $cmd; ProcessStartupInformation = $si }
      if ($res -and $res.ReturnValue -eq 0) { $launched = $true }
    } catch {}
  }
  for ($i = 0; $i -lt 12; $i++) {
    Start-Sleep -Milliseconds 250
    if (Test-BoardViewerPidAlive -TargetPidFile $TargetPidFile) { break }
  }
}

function Ensure-VisibleBoardWindow {
  if (-not [string]::IsNullOrWhiteSpace($BoardDirOverride)) { return }
  Invoke-WithBoardMutex {
    Stop-LegacyPs5Viewer
    if (-not (Test-Path -LiteralPath $OverviewLog)) {
      Write-Utf8Atomic -TargetPath $OverviewLog -Content ("📌 这里集中显示 OpenCode 额度巡检与登录到期提醒；各开发会话均在同一窗口内拥有各自独立的专属标签页。`r`n`r`n")
    }
    Start-SingleWindowViewerTab -TargetLog $OverviewLog -TargetPidFile $OverviewPidFile -Title "📌 额度与巡检" -Subtitle "固定总览标签页（同时保持多标签以开启右上角 × 关闭二次确认保护）"
    Start-SingleWindowViewerTab -TargetLog $BoardLog -TargetPidFile $BoardPidFile -Title $SessionTabTitle -Subtitle "本会话独立进度看板（与其他并发会话完全隔离） · 顺序 · 计划 · 结果"
  } | Out-Null
}

function Add-BoardLine {
  param([string[]]$Lines)
  Invoke-WithBoardMutex {
    if (-not (Test-Path -LiteralPath $BoardLog)) {
      Write-Utf8Atomic -TargetPath $BoardLog -Content ""
    }
    $utf8NoBom = [System.Text.UTF8Encoding]::new($false)
    for ($attempt = 1; $attempt -le 3; $attempt++) {
      try {
        [System.IO.File]::AppendAllLines($BoardLog, [string[]]$Lines, $utf8NoBom)
        break
      } catch {
        if ($attempt -ge 3) { throw }
        Start-Sleep -Milliseconds 80
      }
    }
  } | Out-Null
}

function Test-LocalPortListening {
  param([string]$HostName, [int]$Port)
  $client = New-Object System.Net.Sockets.TcpClient
  try {
    $iar = $client.BeginConnect($HostName, $Port, $null, $null)
    if ($iar.AsyncWaitHandle.WaitOne(350, $false) -and $client.Connected) {
      return $true
    }
  } catch {} finally {
    $client.Close()
  }
  return $false
}

function Test-ProxyForGemini {
  param([string]$ProxyUrl)
  $blockedLocs = @("CN", "HK", "MO", "RU", "BY", "IR", "KP", "SY", "CU")
  try {
    $trace = & curl.exe -sS -m 5 -x $ProxyUrl "https://1.1.1.1/cdn-cgi/trace" 2>$null
    $traceText = ($trace -join "`n")
    if ($LASTEXITCODE -ne 0 -or $traceText -notmatch '(?m)^loc=([A-Z]{2})') {
      return @{ Ok = $false; Reason = "trace_unreachable_or_reset" }
    }
    $loc = $Matches[1]
    if ($blockedLocs -contains $loc) {
      return @{ Ok = $false; Reason = "blocked_region_$loc" }
    }
    $httpCode = (& curl.exe -sS -o NUL -w "%{http_code}" -m 5 -x $ProxyUrl "https://generativelanguage.googleapis.com/" 2>$null)
    if ($LASTEXITCODE -ne 0 -or ($httpCode -ne "404" -and $httpCode -ne "200")) {
      return @{ Ok = $false; Reason = "google_api_unreachable_http_$httpCode" }
    }
    return @{ Ok = $true; Loc = $loc }
  } catch {
    return @{ Ok = $false; Reason = "probe_exception" }
  }
}

$script:proxyWarning = ""
function Resolve-ActiveProxyUrl {
  $candidates = New-Object System.Collections.Generic.List[string]
  $addCand = {
    param([string]$Url)
    if (-not [string]::IsNullOrWhiteSpace($Url) -and -not $candidates.Contains($Url)) {
      $candidates.Add($Url)
    }
  }

  try {
    $reg = Get-ItemProperty -Path "HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings" -ErrorAction SilentlyContinue
    if ($reg -and $reg.ProxyEnable -eq 1 -and -not [string]::IsNullOrWhiteSpace($reg.ProxyServer)) {
      $raw = $reg.ProxyServer.Trim()
      if ($raw -match '(?:https=|http=|^)(?:https?://)?([^;:/\s]+):(\d+)') {
        $h = $Matches[1]; $p = [int]$Matches[2]
        if (Test-LocalPortListening -HostName $h -Port $p) {
          & $addCand ("http://{0}:{1}" -f $h, $p)
        }
      }
    }
  } catch {}

  try {
    $proxyProcs = Get-Process -ErrorAction SilentlyContinue | Where-Object {
      $_.ProcessName -match '^(FlClashCore|verge-mihomo|mihomo|clash.*|sing-box|v2ray|xray)$' -and $_.ProcessName -notmatch 'service|helper'
    }
    if ($proxyProcs) {
      $pids = $proxyProcs.Id
      $ports = Get-NetTCPConnection -State Listen -ErrorAction SilentlyContinue |
        Where-Object { ($pids -contains $_.OwningProcess) -and $_.LocalPort -ge 1024 -and $_.LocalPort -le 30000 -and (@(9090, 9097, 14918) -notcontains $_.LocalPort) } |
        Select-Object -ExpandProperty LocalPort -Unique |
        Sort-Object
      foreach ($lp in $ports) {
        if (Test-LocalPortListening -HostName "127.0.0.1" -Port $lp) {
          & $addCand ("http://127.0.0.1:{0}" -f $lp)
        }
      }
    }
  } catch {}

  foreach ($envVal in @($env:HTTPS_PROXY, $env:HTTP_PROXY, $env:https_proxy, $env:http_proxy)) {
    if (-not [string]::IsNullOrWhiteSpace($envVal) -and $envVal -match '^(https?://)?([^:/\s]+):(\d+)') {
      $scheme = if ([string]::IsNullOrWhiteSpace($Matches[1])) { "http://" } else { $Matches[1] }
      $h = $Matches[2]; $p = [int]$Matches[3]
      if (Test-LocalPortListening -HostName $h -Port $p) {
        & $addCand ("{0}{1}:{2}" -f $scheme, $h, $p)
      }
    }
  }

  $firstListening = ""
  foreach ($cand in $candidates) {
    if ([string]::IsNullOrWhiteSpace($firstListening)) { $firstListening = $cand }
    $probe = Test-ProxyForGemini -ProxyUrl $cand
    if ($probe.Ok) {
      $script:proxyWarning = ($script:proxyWarning + "[PROXY_PROBE_OK=$cand (loc=$($probe.Loc))]").Trim()
      return $cand
    }
    $script:proxyWarning += "[PROXY_SKIP=$cand ($($probe.Reason))] "
  }
  return $firstListening
}

function Get-Rolling30dGoogleApiUsd {
  $rawJson = & cmd.exe /c "opencode stats --days 30 --models --cost --json --standalone < NUL" 2>$null
  if ($LASTEXITCODE -ne 0 -or [string]::IsNullOrWhiteSpace($rawJson)) {
    throw "FAIL_CLOSED: 无法读取 opencode stats 30天消费统计，已阻断付费 API 调用以保护赠金与预存余额。"
  }
  $parsed = $rawJson | ConvertFrom-Json
  if ($null -eq $parsed -or $null -eq $parsed.models) {
    throw "FAIL_CLOSED: opencode stats JSON 结构异常，已阻断付费 API 调用。"
  }
  $sum = 0.0
  foreach ($entry in $parsed.models) {
    if ($entry.model -and $entry.model.providerID -eq "google" -and $null -ne $entry.cost) {
      $sum += [double]$entry.cost
    }
  }
  return [math]::Round($sum, 4)
}

function Assert-WithinApiSpendCap {
  param([double]$CapUsd)
  $spent = Get-Rolling30dGoogleApiUsd
  if ($spent -ge $CapUsd) {
    return @{ Allowed = $false; SpentUsd = $spent }
  }
  return @{ Allowed = $true; SpentUsd = $spent }
}

function Read-FileSharedText {
  param([string]$Path)
  if (-not (Test-Path -LiteralPath $Path)) { return "" }
  try {
    $fs = [System.IO.FileStream]::new($Path, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
    try {
      $sr = [System.IO.StreamReader]::new($fs, [System.Text.Encoding]::UTF8)
      try { return $sr.ReadToEnd() } finally { $sr.Dispose() }
    } finally { $fs.Dispose() }
  } catch {
    return ""
  }
}

function Restore-BriefForFallback {
  try {
    if ((Test-Path -LiteralPath $PrivateBriefPath) -and -not (Test-Path -LiteralPath $InputBriefPath)) {
      Copy-Item -LiteralPath $PrivateBriefPath -Destination $InputBriefPath -Force
    }
  } catch {}
}

$script:currentChildProc = $null
$script:timedOut = $false

try {
  $PwshExe = Resolve-Pwsh7Path
  if ($ResetCooldown) {
    Invoke-WithBoardMutex {
      Remove-Item -LiteralPath $CooldownFile, $ApiCooldownFile -Force -ErrorAction SilentlyContinue
    } | Out-Null
  }

  Ensure-VisibleBoardWindow
  $initialParallel = Register-ActiveRun
  $initialParallelHint = if ($initialParallel -gt 1) { " · 当前 $initialParallel 个任务并行" } else { "" }

  $todayStr = (Get-Date).ToString("yyyy-MM-dd")
  if ([string]::IsNullOrWhiteSpace($OrderLabel)) {
    $seqNum = Invoke-WithBoardMutex {
      $nextSeq = 1
      if (Test-Path -LiteralPath $SeqFile) {
        $rawSeq = (Get-Content -LiteralPath $SeqFile -Raw -Encoding UTF8).Trim()
        if ($rawSeq -match "^(\d{4}-\d{2}-\d{2}):(\d+)$" -and $Matches[1] -eq $todayStr) {
          $nextSeq = [int]$Matches[2] + 1
        }
      }
      Write-Utf8Atomic -TargetPath $SeqFile -Content ("{0}:{1}" -f $todayStr, $nextSeq)
      return $nextSeq
    }
    $safeOrder = "第 $seqNum 步"
  } else {
    $safeOrder = ConvertTo-PlainBoardText $OrderLabel
    if ([string]::IsNullOrWhiteSpace($safeOrder)) { $safeOrder = "当前步骤" }
  }

  $safeStage = ConvertTo-PlainBoardText $StageTitle
  if ([string]::IsNullOrWhiteSpace($safeStage)) { $safeStage = "执行既定任务与自测校验" }

  $stepItems = @()
  $idx = 1
  foreach ($part in ($PlanSteps -split '[;\r\n]+')) {
    $s = ConvertTo-PlainBoardText $part
    if (-not [string]::IsNullOrWhiteSpace($s)) {
      $stepItems += ("  {0}. {1}" -f $idx, $s)
      $idx++
    }
  }
  if ($stepItems.Count -eq 0) {
    $stepItems += "  1. 按计划完成处理并执行完整性校验"
  }

  $startTs = Get-Date
  $headerLines = @(
    "────────────────────────────────────────────────────────────────────",
    ("【顺序】 {0} {1}（{2} 启动{3}） · {4}" -f $JobBadge, $safeOrder, $startTs.ToString("HH:mm"), $initialParallelHint, $safeStage),
    "【计划】"
  ) + $stepItems
  Add-BoardLine -Lines $headerLines

  $activeModel = $Model
  $notices = @()

  $mappedApiModel = $ApiFallbackModel
  if ($EnableApiFallback -and $activeModel.StartsWith("google-ai-plan/") -and [string]::IsNullOrWhiteSpace($mappedApiModel)) {
    $mappedApiModel = "google/" + $activeModel.Substring("google-ai-plan/".Length)
  }

  function Save-ApiQuotaCooldown {
    param([string]$Reason)
    $payload = (@{
      exhaustedDate = $todayStr
      expiresAtUtc  = (Get-Date).ToUniversalTime().AddHours(2).ToString("o")
      reason        = $Reason
      updatedAt     = (Get-Date -Format "o")
    } | ConvertTo-Json)
    Invoke-WithBoardMutex { Write-Utf8Atomic -TargetPath $ApiCooldownFile -Content $payload } | Out-Null
  }

  function Test-ApiQuotaCooldownActive {
    if (-not (Test-Path -LiteralPath $ApiCooldownFile)) { return $null }
    try {
      $cd = Invoke-WithBoardMutex {
        if (Test-Path -LiteralPath $ApiCooldownFile) {
          return ((Get-Content -LiteralPath $ApiCooldownFile -Raw -Encoding UTF8) | ConvertFrom-Json)
        }
        return $null
      }
      if ($cd -and $cd.expiresAtUtc) {
        $expUtc = ([DateTime]$cd.expiresAtUtc).ToUniversalTime()
        if ($expUtc -gt [DateTime]::UtcNow) {
          return $cd
        }
      }
    } catch {}
    return $null
  }

  function Exit-ToAgyFallback {
    param([string]$ReasonTag, [string]$DetailMsg, [string]$PlainBoardReason = "")
    Restore-BriefForFallback
    Ensure-VisibleBoardWindow
    $boardLine = if (-not [string]::IsNullOrWhiteSpace($PlainBoardReason)) {
      ("【结果】 🔄 {0} {1}" -f $JobBadge, $PlainBoardReason)
    } else {
      ("【结果】 🔄 {0} 外部套餐额度暂不可用，已免询问自动切回主客户端当前所选模型继续完成。" -f $JobBadge)
    }
    Add-BoardLine -Lines @(
      $boardLine,
      ""
    )
    foreach ($n in $notices) { Write-Output $n }
    Write-Output ("[RUN_ID={0}] [API_QUOTA_EXHAUSTED_FALLBACK_TO_AGY] [{1}] {2} ACTION REQUIRED: Immediately execute this task using Antigravity's own plan with the currently selected model (Model: 'inherit' for invoke_subagent, or direct primary session execution) WITHOUT asking the user." -f $RunId, $ReasonTag, $DetailMsg)
    exit 42
  }

  if ($SelfTestMockSleepMs -le 0 -and $activeModel.StartsWith("google-ai-plan/") -and (Test-Path -LiteralPath $CooldownFile)) {
    try {
      $cd = Invoke-WithBoardMutex {
        if (Test-Path -LiteralPath $CooldownFile) {
          return ((Get-Content -LiteralPath $CooldownFile -Raw -Encoding UTF8) | ConvertFrom-Json)
        }
        return $null
      }
      if ($cd -and $cd.exhaustedDate -eq $todayStr) {
        if (-not [string]::IsNullOrWhiteSpace($mappedApiModel)) {
          $activeModel = $mappedApiModel
          $notices += "[PLAN_COOLDOWN_SKIP=$todayStr -> $activeModel]"
        } else {
          Exit-ToAgyFallback -ReasonTag "PLAN_COOLDOWN_ACTIVE_API_PAUSED" -DetailMsg "Cached Google AI Ultra Plan exhaustion for $todayStr (API fallback paused while GCP promotional credits are $0)." -PlainBoardReason "直连套餐今日额度已用尽（API 赠金为 0 已暂停回退保护预存余额），已免询问自动切回主客户端当前所选模型继续完成。"
        }
      }
    } catch {}
  }

  if ($SelfTestMockSleepMs -le 0 -and $activeModel.StartsWith("google/")) {
    $apiCd = Test-ApiQuotaCooldownActive
    if ($null -ne $apiCd) {
      Exit-ToAgyFallback -ReasonTag "API_COOLDOWN_ACTIVE" -DetailMsg ("Cached Gemini API Key quota exhaustion active until {0} UTC ({1})." -f $apiCd.expiresAtUtc, $apiCd.reason)
    }
  }

  $lastCheckedUsd = $null
  if ($SelfTestMockSleepMs -le 0 -and $Rolling30dUsdCap -gt 0 -and $activeModel.StartsWith("google/")) {
    $guard = Assert-WithinApiSpendCap -CapUsd $Rolling30dUsdCap
    $lastCheckedUsd = $guard.SpentUsd
    if (-not $guard.Allowed) {
      Exit-ToAgyFallback -ReasonTag "LOCAL_SPEND_CAP_REACHED" -DetailMsg ("Rolling 30-day Google API spend ({0} USD) reached configured cap ({1} USD)." -f $guard.SpentUsd, $Rolling30dUsdCap)
    }
  }

  $ActiveProxy = if ($SelfTestMockSleepMs -gt 0) { "" } else { Resolve-ActiveProxyUrl }
  if (-not [string]::IsNullOrWhiteSpace($ActiveProxy)) {
    $env:HTTP_PROXY = $ActiveProxy
    $env:HTTPS_PROXY = $ActiveProxy
    $env:http_proxy = $ActiveProxy
    $env:https_proxy = $ActiveProxy
  }
  if (-not [string]::IsNullOrWhiteSpace($script:proxyWarning)) {
    $notices += $script:proxyWarning.Trim()
  }
  if (-not [string]::IsNullOrWhiteSpace($ActiveProxy)) {
    $notices += "[PROXY_USED=$ActiveProxy]"
  }

  $promptMsg = "Read $RunSandboxRelSlash/brief.md in the current directory and complete every task and verification specified in it. Edit and save files incrementally as you go rather than reading dozens of files upfront before writing edits. IMPORTANT: Before exiting, write 1 to 2 ultra-concise plain Simplified Chinese sentences (at most 80 Chinese characters) into $RunSandboxRelSlash/plain-result.txt stating ONLY the final functional or audit outcome in everyday words — STRICTLY NO file paths, NO file names, NO function/variable/table names, NO CLI commands/flags, NO commit hashes, and NO technical jargon. Output detailed technical logs to stdout only."

  $hardHaltRegex = "reached your monthly Google AI Ultra allowance|exceeded its monthly spending cap|temporarily rate-limited to prevent exceeding its monthly spending cap|exceeded your current quota|provider\.quota|credit balance|API_KEY_INVALID|invalid_grant|invalid_dpop_proof|sign-in expired"

  $script:lastBeatSec = 0
  function Invoke-OpenCodeOnce {
    param([string]$TargetModel)
    Remove-Item -Force -ErrorAction SilentlyContinue $PlainResultPath, $TechOutPath, $TechErrPath
    $script:timedOut = $false
    $proxyLines = if (-not [string]::IsNullOrWhiteSpace($ActiveProxy)) {
      "set `"HTTP_PROXY=$ActiveProxy`"`r`nset `"HTTPS_PROXY=$ActiveProxy`"`r`nset `"http_proxy=$ActiveProxy`"`r`nset `"https_proxy=$ActiveProxy`"`r`n"
    } else { "" }

    if ($SelfTestMockSleepMs -gt 0) {
      $batContent = "@echo off`r`nchcp 65001 > NUL`r`n`"$PwshExe`" -NoProfile -Command `"Start-Sleep -Milliseconds $SelfTestMockSleepMs; `$first=(Get-Content -LiteralPath '$RunSandboxRel\brief.md' -TotalCount 1 -Encoding UTF8); Set-Content -LiteralPath '$RunSandboxRel\plain-result.txt' -Value ('并发压测通过：' + `$first) -Encoding UTF8; Write-Output ('MOCK_OK:' + `$first + '|SANDBOX=' + '$RunSandboxRel')`" < NUL > `"$RunSandboxRel\tech-stdout.log`" 2> `"$RunSandboxRel\tech-stderr.log`"`r`nexit /b %ERRORLEVEL%`r`n"
    } else {
      $batContent = "@echo off`r`nchcp 65001 > NUL`r`n$proxyLines`r`nopencode run --standalone --auto --archived --model $TargetModel `"$promptMsg`" < NUL > `"$RunSandboxRel\tech-stdout.log`" 2> `"$RunSandboxRel\tech-stderr.log`"`r`nexit /b %ERRORLEVEL%`r`n"
    }

    Write-Utf8Atomic -TargetPath $runnerBat -Content $batContent
    $proc = Start-Process -FilePath "cmd.exe" -ArgumentList @("/c", "`"$RunSandboxRel\run.cmd`"") -WorkingDirectory $ResolvedRoot -WindowStyle Hidden -PassThru
    $script:currentChildProc = $proc
    $pollTick = 0
    while (-not $proc.HasExited) {
      Start-Sleep -Milliseconds 300
      $pollTick++
      if ($SelfTestMockSleepMs -le 0 -and ($pollTick % 3 -eq 0)) {
        $liveLog = (Read-FileSharedText -Path $TechOutPath) + "`n" + (Read-FileSharedText -Path $TechErrPath)
        if ($liveLog -match $hardHaltRegex) {
          & taskkill.exe /PID $proc.Id /T /F 2>$null | Out-Null
          try { $proc.WaitForExit(2000) | Out-Null } catch {}
          $script:currentChildProc = $null
          return 1
        }
      }
      $elapsed = [int]((Get-Date) - $startTs).TotalSeconds
      if ($TimeoutSeconds -gt 0 -and $elapsed -ge $TimeoutSeconds) {
        $script:timedOut = $true
        & taskkill.exe /PID $proc.Id /T /F 2>$null | Out-Null
        try { $proc.WaitForExit(3000) | Out-Null } catch {}
        $script:currentChildProc = $null
        return 124
      }
      if ($elapsed - $script:lastBeatSec -ge 60) {
        $script:lastBeatSec = $elapsed
        $mins = [int][math]::Floor($elapsed / 60)
        $pHint = Get-ParallelHint
        Ensure-VisibleBoardWindow
        Add-BoardLine -Lines @(("【进度】 ⏳ {0} 正在按计划执行中（已用时 {1} 分钟{2}）..." -f $JobBadge, $mins, $pHint))
      }
    }
    $proc.WaitForExit()
    $code = $proc.ExitCode
    $script:currentChildProc = $null
    return $code
  }

  function Get-CombinedTechOutput {
    $o = if (Test-Path -LiteralPath $TechOutPath) { Get-Content -LiteralPath $TechOutPath -Raw -Encoding UTF8 } else { "" }
    $e = if (Test-Path -LiteralPath $TechErrPath) { Get-Content -LiteralPath $TechErrPath -Raw -Encoding UTF8 } else { "" }
    return ("$o`n$e")
  }

  $exitCode = Invoke-OpenCodeOnce -TargetModel $activeModel

  if ($SelfTestMockSleepMs -le 0 -and $activeModel.StartsWith("google-ai-plan/")) {
    if ($exitCode -eq 0) {
      Invoke-WithBoardMutex {
        Remove-Item -LiteralPath $CooldownFile -Force -ErrorAction SilentlyContinue
      } | Out-Null
    } else {
      $combined = Get-CombinedTechOutput
      $isPlanQuota = $combined -match "reached your monthly Google AI Ultra allowance|provider\.quota"
      $isPlanAuth = $combined -match "invalid_grant|invalid_dpop_proof|unauthenticated|Asked to reconnect|sign-in expired"
      $isPlanUnavailable = $isPlanQuota -or $isPlanAuth -or ($combined -match "RESOURCE_EXHAUSTED|\b402\b|\b429\b|\b401\b|\b403\b")
      if ($isPlanUnavailable) {
        if ([string]::IsNullOrWhiteSpace($mappedApiModel)) {
          if ($isPlanQuota) {
            $cdJson = (@{ exhaustedDate = $todayStr; updatedAt = (Get-Date -Format "o") } | ConvertTo-Json)
            Invoke-WithBoardMutex { Write-Utf8Atomic -TargetPath $CooldownFile -Content $cdJson } | Out-Null
            Exit-ToAgyFallback -ReasonTag "PLAN_QUOTA_EXHAUSTED_API_PAUSED" -DetailMsg "Google AI Ultra Plan quota exhausted (API fallback paused to protect $1.66 Prepay balance while GCP credits are $0)." -PlainBoardReason "Ultra 直连套餐额度已用尽（API 赠金已花完，跳过预存余额保护），已免询问自动切回主客户端当前所选模型继续完成。"
          } elseif ($isPlanAuth) {
            $notices += "[NOTICE_PLAN_AUTH_EXPIRED] Google AI Ultra plan 7-day OAuth needs renewal via 'opencode auth login --standalone google-ai-plan'."
            Exit-ToAgyFallback -ReasonTag "PLAN_AUTH_EXPIRED_API_PAUSED" -DetailMsg "Google AI Ultra Plan 7-day OAuth sign-in expired (API fallback paused while GCP credits are $0)." -PlainBoardReason "Ultra 直连套餐 7 天登录已到期（需重登续期），已免询问自动切回主客户端当前所选模型继续完成。"
          } else {
            Exit-ToAgyFallback -ReasonTag "PLAN_UNAVAILABLE_API_PAUSED" -DetailMsg "Google AI Ultra Plan temporarily unavailable (API fallback paused while GCP credits are $0)." -PlainBoardReason "Ultra 直连套餐暂不可用，已免询问自动切回主客户端当前所选模型继续完成。"
          }
        }
        if ($isPlanQuota) {
          $cdJson = (@{ exhaustedDate = $todayStr; updatedAt = (Get-Date -Format "o") } | ConvertTo-Json)
          Invoke-WithBoardMutex { Write-Utf8Atomic -TargetPath $CooldownFile -Content $cdJson } | Out-Null
          $notices += "[PLAN_QUOTA_EXHAUSTED_FALLBACK=$activeModel -> $mappedApiModel (cached for $todayStr)]"
        } elseif ($isPlanAuth) {
          $notices += "[NOTICE_PLAN_AUTH_EXPIRED] Google AI Ultra plan 7-day OAuth needs renewal via 'opencode auth login --standalone google-ai-plan'; switched to $mappedApiModel for this run."
        } else {
          $notices += "[PLAN_UNAVAILABLE_FALLBACK=$activeModel -> $mappedApiModel]"
        }

        $apiCd = Test-ApiQuotaCooldownActive
        if ($null -ne $apiCd) {
          Exit-ToAgyFallback -ReasonTag "API_COOLDOWN_ACTIVE" -DetailMsg ("Cached Gemini API Key quota exhaustion active until {0} UTC ({1})." -f $apiCd.expiresAtUtc, $apiCd.reason)
        }
        if ($Rolling30dUsdCap -gt 0) {
          $guard = Assert-WithinApiSpendCap -CapUsd $Rolling30dUsdCap
          $lastCheckedUsd = $guard.SpentUsd
          if (-not $guard.Allowed) {
            Exit-ToAgyFallback -ReasonTag "LOCAL_SPEND_CAP_REACHED" -DetailMsg ("Rolling 30-day Google API spend ({0} USD) reached configured cap ({1} USD)." -f $guard.SpentUsd, $Rolling30dUsdCap)
          }
        }
        $activeModel = $mappedApiModel
        $exitCode = Invoke-OpenCodeOnce -TargetModel $activeModel
      }
    }
  }

  if ($SelfTestMockSleepMs -le 0 -and $activeModel.StartsWith("google/")) {
    if ($exitCode -eq 0) {
      Invoke-WithBoardMutex {
        Remove-Item -LiteralPath $ApiCooldownFile -Force -ErrorAction SilentlyContinue
      } | Out-Null
    } else {
      $combinedApi = Get-CombinedTechOutput
      $isHardApiQuota = $combinedApi -match "exceeded its monthly spending cap|temporarily rate-limited to prevent exceeding its monthly spending cap|monthly spending cap|project spend cap|exceeded your current quota|provider\.quota|\b402\b|Payment Required|credit balance|insufficient.*credit|billing.*quota|billing.*disabled"
      if ($isHardApiQuota) {
        Save-ApiQuotaCooldown -Reason "api_hard_quota_or_spend_cap"
        Exit-ToAgyFallback -ReasonTag "API_HARD_QUOTA_OR_SPEND_CAP" -DetailMsg "Gemini API Key hit monthly spending cap or credit/quota exhaustion."
      }

      $isTransientRateLimit = $combinedApi -match "RESOURCE_EXHAUSTED|\b429\b|Too Many Requests|rate limit"
      if ($isTransientRateLimit) {
        if ($Rolling30dUsdCap -gt 0) {
          $guard = Assert-WithinApiSpendCap -CapUsd $Rolling30dUsdCap
          $lastCheckedUsd = $guard.SpentUsd
          if (-not $guard.Allowed) {
            Exit-ToAgyFallback -ReasonTag "LOCAL_SPEND_CAP_REACHED" -DetailMsg ("Rolling 30-day Google API spend ({0} USD) reached configured cap ({1} USD)." -f $guard.SpentUsd, $Rolling30dUsdCap)
          }
        }
        Start-Sleep -Seconds 5
        $notices += "[API_TRANSIENT_429_RETRY=$activeModel]"
        $exitCode = Invoke-OpenCodeOnce -TargetModel $activeModel
        if ($exitCode -eq 0) {
          Invoke-WithBoardMutex {
            Remove-Item -LiteralPath $ApiCooldownFile -Force -ErrorAction SilentlyContinue
          } | Out-Null
        } else {
          $combinedRetry = Get-CombinedTechOutput
          if ($combinedRetry -match "RESOURCE_EXHAUSTED|\b429\b|Too Many Requests|rate limit|quota|spending cap|\b402\b") {
            Save-ApiQuotaCooldown -Reason "api_persistent_429_exhausted"
            Exit-ToAgyFallback -ReasonTag "API_PERSISTENT_429_EXHAUSTED" -DetailMsg "Gemini API Key remained quota-exhausted (429/RESOURCE_EXHAUSTED) after retry."
          }
        }
      }
    }
  }

  $totalSec = [int][math]::Max(1, ((Get-Date) - $startTs).TotalSeconds)
  $tMin = [int][math]::Floor($totalSec / 60)
  $tRem = $totalSec % 60
  $durText = if ($tMin -gt 0) { "{0}分{1}秒" -f $tMin, $tRem } else { "{0}秒" -f $tRem }

  $plainSummary = ""
  if (Test-Path -LiteralPath $PlainResultPath) {
    $rawPlain = (Get-Content -LiteralPath $PlainResultPath -Raw -Encoding UTF8)
    $plainSummary = ConvertTo-PlainBoardText ($rawPlain -replace '[\r\n]+', ' ')
  }

  Ensure-VisibleBoardWindow
  if ($exitCode -eq 0) {
    if ([string]::IsNullOrWhiteSpace($plainSummary)) {
      $plainSummary = "本次计划全部完成，校验通过。"
    }
    Add-BoardLine -Lines @(
      ("【结果】 ✅ {0} 已完成（用时 {1}）：{2}" -f $JobBadge, $durText, $plainSummary),
      ""
    )
  } elseif ($script:timedOut) {
    Restore-BriefForFallback
    $plainSummary = "外部执行超过单次超时上限，已自动安全回收该子任务并等待你确认。"
    Add-BoardLine -Lines @(
      ("【结果】 ❌ {0} 超时已回收（用时 {1}）：{2}" -f $JobBadge, $durText, $plainSummary),
      ""
    )
    $notices += "[NON_QUOTA_ERROR_PAUSE] OpenCode timed out after ${TimeoutSeconds}s and was terminated cleanly. Pause and report timeout to user."
  } else {
    Restore-BriefForFallback
    if ([string]::IsNullOrWhiteSpace($plainSummary)) {
      $plainSummary = "外部连接或鉴权报错（非额度用光），已暂停并等待检查代理或登录状态。"
    }
    Add-BoardLine -Lines @(
      ("【结果】 ❌ {0} 已暂停（用时 {1}）：{2}" -f $JobBadge, $durText, $plainSummary),
      ""
    )
    $notices += "[NON_QUOTA_ERROR_PAUSE] OpenCode failed with non-quota exit code $exitCode. Pause and report network/auth error to user."
  }

  foreach ($n in $notices) { Write-Output $n }
  if ($null -ne $lastCheckedUsd) {
    Write-Output ("[RUN_ID={0}] [CHANNEL_USED={1}] [API_30D_USD={2} / CAP={3}]" -f $RunId, $activeModel, $lastCheckedUsd, $Rolling30dUsdCap)
  } else {
    Write-Output ("[RUN_ID={0}] [CHANNEL_USED={1}]" -f $RunId, $activeModel)
  }
  if (Test-Path -LiteralPath $TechOutPath) { Get-Content -LiteralPath $TechOutPath -Encoding UTF8 }
  if (Test-Path -LiteralPath $TechErrPath) { Get-Content -LiteralPath $TechErrPath -Encoding UTF8 }

  exit $exitCode
} finally {
  if ($script:currentChildProc -and -not $script:currentChildProc.HasExited) {
    & taskkill.exe /PID $script:currentChildProc.Id /T /F 2>$null | Out-Null
  }
  Unregister-ActiveRun
  if (Test-Path -LiteralPath $RunSandboxDir) {
    Remove-Item -LiteralPath $RunSandboxDir -Recurse -Force -ErrorAction SilentlyContinue
  }
}

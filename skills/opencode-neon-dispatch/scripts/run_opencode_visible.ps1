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

  [string]$PolicyFileOverride = "",

  [int]$SelfTestMockSleepMs = 0,

  [switch]$ResetCooldown
)

$ErrorActionPreference = "Stop"
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
$OutputEncoding = [System.Text.Encoding]::UTF8

if ($PSVersionTable.PSVersion.Major -lt 7) {
  throw "必须使用 PowerShell 7 (pwsh) 调用 run_opencode_visible.ps1。"
}

$ResolvedRoot = (Resolve-Path -LiteralPath $ProjectRoot).Path

function Resolve-Pwsh7Path {
  $candidates = @("C:\Program Files\PowerShell\7\pwsh.exe")
  $cmd = Get-Command pwsh -ErrorAction SilentlyContinue
  if ($cmd -and $cmd.Source) {
    $candidates = @($cmd.Source) + $candidates
  }
  foreach ($p in $candidates) {
    if (-not [string]::IsNullOrWhiteSpace($p) -and (Test-Path -LiteralPath $p)) {
      return $p
    }
  }
  throw "未找到 PowerShell 7 (pwsh.exe)。"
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

$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$ViewerScript = Join-Path $ScriptDir "opencode_board_viewer.ps1"
$BoardDir = if (-not [string]::IsNullOrWhiteSpace($BoardDirOverride)) {
  $BoardDirOverride
} else {
  Join-Path $env:LOCALAPPDATA "opencode-visible-board"
}
New-Item -ItemType Directory -Force -Path $BoardDir | Out-Null

$ActiveRunsDir = Join-Path $BoardDir "active-runs"
New-Item -ItemType Directory -Force -Path $ActiveRunsDir | Out-Null
$ActiveRunFile = Join-Path $ActiveRunsDir "$RunId.json"
$CooldownFile = Join-Path $BoardDir "plan-quota-cooldown.json"
$ApiCooldownFile = Join-Path $BoardDir "api-quota-cooldown.json"
$AuthAlertCooldownFile = Join-Path $BoardDir "auth-alert-cooldown.json"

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
$SessionActiveDir = Join-Path $SessionDir "active"
New-Item -ItemType Directory -Force -Path $SessionActiveDir | Out-Null
$SessionActiveRunFile = Join-Path $SessionActiveDir "$RunId.json"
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
    if (-not $acquired) { throw "获取看板互斥锁超时。" }
    return (& $Action)
  } finally {
    if ($acquired) { try { $mtx.ReleaseMutex() } catch {} }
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

function Start-JobSafeDetachedProcess {
  param([string]$CommandLine, [int]$ShowWindow = 0)
  try {
    $si = New-CimInstance -ClassName Win32_ProcessStartup -Property @{ ShowWindow = [uint16]$ShowWindow } -ClientOnly
    $res = Invoke-CimMethod -ClassName Win32_Process -MethodName Create -Arguments @{
      CommandLine               = $CommandLine
      ProcessStartupInformation = $si
    }
    if ($res -and $res.ReturnValue -eq 0) { return $true }
  } catch {}
  return $false
}

function Show-ExplicitAuthExpiredAlert {
  # 1 小时内去重弹窗一次，防止并发 5 个子任务同秒弹 5 个框，同时确保用户必定收到显性桌面通知
  $shouldPop = Invoke-WithBoardMutex {
    if (Test-Path -LiteralPath $AuthAlertCooldownFile) {
      try {
        $prev = (Get-Content -LiteralPath $AuthAlertCooldownFile -Raw -Encoding UTF8) | ConvertFrom-Json
        if ($prev -and $prev.expiresAtUtc -and ([DateTime]$prev.expiresAtUtc).ToUniversalTime() -gt [DateTime]::UtcNow) {
          return $false
        }
      } catch {}
    }
    $cdPayload = (@{ expiresAtUtc = (Get-Date).ToUniversalTime().AddMinutes(45).ToString("o") } | ConvertTo-Json -Compress)
    Write-Utf8Atomic -TargetPath $AuthAlertCooldownFile -Content $cdPayload
    return $true
  }
  if (-not $shouldPop -or -not [string]::IsNullOrWhiteSpace($BoardDirOverride)) { return }

  $alertFile = Join-Path $BoardDir ("auth-alert-" + ([guid]::NewGuid().ToString("N").Substring(0, 8)) + ".json")
  $bodyText = "OpenCode 里的 Google AI Ultra 套餐 7 天登录授权已到期（并非套餐没额度）！`r`n`r`n· 当前任务已 0 打断无缝切到下一顺位继续执行；`r`n· 请打开终端粘贴运行下面这行命令重新点一下浏览器确认，下一单即可恢复使用隐藏套餐额度：`r`n`r`nopencode auth login --standalone google-ai-plan"
  Write-Utf8Atomic -TargetPath $alertFile -Content ((@{ title = "📌 OpenCode 7天登录到期提醒（请重登续期）"; body = $bodyText } | ConvertTo-Json -Compress))

  $inlineCmd = @"
`$ErrorActionPreference = 'SilentlyContinue'
`$p = '$alertFile'
if (Test-Path -LiteralPath `$p) {
  `$d = (Get-Content -LiteralPath `$p -Raw -Encoding UTF8) | ConvertFrom-Json
  Remove-Item -LiteralPath `$p -Force -ErrorAction SilentlyContinue
  Add-Type -AssemblyName System.Windows.Forms
  [System.Media.SystemSounds]::Asterisk.Play()
  `$form = New-Object System.Windows.Forms.Form
  `$form.TopMost = `$true
  `$form.ShowInTaskbar = `$false
  `$form.WindowState = 'Minimized'
  `$form.Show()
  `$form.Hide()
  [void][System.Windows.Forms.MessageBox]::Show(`$form, [string]`$d.body, [string]`$d.title, [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Warning)
  `$form.Dispose()
}
"@
  $encoded = [Convert]::ToBase64String([System.Text.Encoding]::Unicode.GetBytes($inlineCmd))
  $cmdLine = "`"$PwshExe`" -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -EncodedCommand $encoded"
  [void](Start-JobSafeDetachedProcess -CommandLine $cmdLine -ShowWindow 0)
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
      if (-not $keep) { Remove-Item -LiteralPath $f.FullName -Force -ErrorAction SilentlyContinue }
    }
  }
  return [math]::Max(1, $aliveCount)
}

function Register-ActiveRun {
  return (Invoke-WithBoardMutex {
    $payload = (@{
      pid       = $PID
      runId     = $RunId
      badge     = $JobBadge
      root      = $ResolvedRoot
      startedAt = (Get-Date -Format "o")
    } | ConvertTo-Json -Compress)
    Write-Utf8Atomic -TargetPath $ActiveRunFile -Content $payload
    Write-Utf8Atomic -TargetPath $SessionActiveRunFile -Content $payload
    return (Sync-AndCountActiveRuns)
  })
}

function Get-ParallelHint {
  $cnt = Invoke-WithBoardMutex { return (Sync-AndCountActiveRuns) }
  if ($cnt -gt 1) { return (" · 当前 {0} 个任务并行" -f $cnt) }
  return ""
}

function Unregister-ActiveRun {
  try {
    Invoke-WithBoardMutex {
      Remove-Item -LiteralPath $ActiveRunFile, $SessionActiveRunFile -Force -ErrorAction SilentlyContinue
    } | Out-Null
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
  return $true
}

function Ensure-VisibleBoardWindow {
  if (-not [string]::IsNullOrWhiteSpace($BoardDirOverride)) { return }
  Invoke-WithBoardMutex {
    if (-not (Test-BoardViewerPidAlive -TargetPidFile $BoardPidFile)) {
      # 新一轮拉起本会话专属标签页时清空上一轮已归档旧文本，保持单标签清爽；不用 -NoExit，任务结束自动关标签，最后一个标签退出自动关闭整个专属窗口
      Write-Utf8Atomic -TargetPath $BoardLog -Content ""
      $subtitle = "本会话独立标签页 · 任务完成后自动关闭（最后一个标签完成时自动关闭窗口）"
      $wtCmd = Get-Command wt.exe -ErrorAction SilentlyContinue
      $launched = $false
      if ($wtCmd -and $wtCmd.Source -and (Test-Path -LiteralPath $wtCmd.Source)) {
        # 通过 WMI Win32_Process.Create 脱离宿主 Job Object 拉起 wt.exe，并指定 closeOnExit=always 的专属隐藏 Profile，
        # 彻底杜绝宿主回合结束时强杀子进程导致 Windows Terminal 卡在「已退出进程，代码为 4294967295 (0xffffffff)」提示
        $wtSettingsCandidates = @(
          "$env:LOCALAPPDATA\Packages\Microsoft.WindowsTerminal_8wekyb3d8bbwe\LocalState\settings.json",
          "$env:LOCALAPPDATA\Packages\Microsoft.WindowsTerminalPreview_8wekyb3d8bbwe\LocalState\settings.json",
          "$env:LOCALAPPDATA\Microsoft\Windows Terminal\settings.json"
        )
        $hasBoardProfile = $false
        foreach ($stp in $wtSettingsCandidates) {
          if (Test-Path -LiteralPath $stp) {
            $rawSt = Get-Content -LiteralPath $stp -Raw -Encoding UTF8 -ErrorAction SilentlyContinue
            if ($rawSt -match '"AGY Quota Board"') { $hasBoardProfile = $true; break }
          }
        }
        $profileArg = if ($hasBoardProfile) { ' --profile "AGY Quota Board"' } else { '' }
        $wtLine = "`"$($wtCmd.Source)`" -w agy-quota-board new-tab$profileArg --suppressApplicationTitle --title `"$SessionTabTitle`" `"$PwshExe`" -NoProfile -ExecutionPolicy Bypass -File `"$ViewerScript`" -BoardLogPath `"$BoardLog`" -PidFilePath `"$BoardPidFile`" -ActiveRunsDir `"$SessionActiveDir`" -TabTitle `"$SessionTabTitle`" -HeaderSubtitle `"$subtitle`""
        $launched = Start-JobSafeDetachedProcess -CommandLine $wtLine -ShowWindow 1
      }
      if (-not $launched) {
        $cmd = "`"$PwshExe`" -NoProfile -ExecutionPolicy Bypass -File `"$ViewerScript`" -BoardLogPath `"$BoardLog`" -PidFilePath `"$BoardPidFile`" -ActiveRunsDir `"$SessionActiveDir`" -TabTitle `"$SessionTabTitle`" -HeaderSubtitle `"$subtitle`""
        $launched = Start-JobSafeDetachedProcess -CommandLine $cmd -ShowWindow 4
      }
      for ($i = 0; $i -lt 12; $i++) {
        Start-Sleep -Milliseconds 200
        if (Test-BoardViewerPidAlive -TargetPidFile $BoardPidFile) { break }
      }
    }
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
    if ($iar.AsyncWaitHandle.WaitOne(350, $false) -and $client.Connected) { return $true }
  } catch {} finally { $client.Close() }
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
    if ($blockedLocs -contains $loc) { return @{ Ok = $false; Reason = "blocked_region_$loc" } }
    $httpCode = (& curl.exe -sS -o NUL -w "%{http_code}" -m 5 -x $ProxyUrl "https://generativelanguage.googleapis.com/" 2>$null)
    if ($LASTEXITCODE -ne 0 -or ($httpCode -ne "404" -and $httpCode -ne "200")) {
      return @{ Ok = $false; Reason = "google_api_unreachable_http_$httpCode" }
    }
    return @{ Ok = $true; Loc = $loc }
  } catch { return @{ Ok = $false; Reason = "probe_exception" } }
}

$script:proxyWarning = ""
function Resolve-ActiveProxyUrl {
  $candidates = New-Object System.Collections.Generic.List[string]
  $addCand = {
    param([string]$Url)
    if (-not [string]::IsNullOrWhiteSpace($Url) -and -not $candidates.Contains($Url)) { $candidates.Add($Url) }
  }

  try {
    $reg = Get-ItemProperty -Path "HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings" -ErrorAction SilentlyContinue
    if ($reg -and $reg.ProxyEnable -eq 1 -and -not [string]::IsNullOrWhiteSpace($reg.ProxyServer)) {
      $raw = $reg.ProxyServer.Trim()
      if ($raw -match '(?:https=|http=|^)(?:https?://)?([^;:/\s]+):(\d+)') {
        $h = $Matches[1]; $p = [int]$Matches[2]
        if (Test-LocalPortListening -HostName $h -Port $p) { & $addCand ("http://{0}:{1}" -f $h, $p) }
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
        Select-Object -ExpandProperty LocalPort -Unique | Sort-Object
      foreach ($lp in $ports) {
        if (Test-LocalPortListening -HostName "127.0.0.1" -Port $lp) { & $addCand ("http://127.0.0.1:{0}" -f $lp) }
      }
    }
  } catch {}

  foreach ($envVal in @($env:HTTPS_PROXY, $env:HTTP_PROXY, $env:https_proxy, $env:http_proxy)) {
    if (-not [string]::IsNullOrWhiteSpace($envVal) -and $envVal -match '^(https?://)?([^:/\s]+):(\d+)') {
      $scheme = if ([string]::IsNullOrWhiteSpace($Matches[1])) { "http://" } else { $Matches[1] }
      $h = $Matches[2]; $p = [int]$Matches[3]
      if (Test-LocalPortListening -HostName $h -Port $p) { & $addCand ("{0}{1}:{2}" -f $scheme, $h, $p) }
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
    throw "FAIL_CLOSED: 无法读取 opencode stats 30天消费统计。"
  }
  $parsed = $rawJson | ConvertFrom-Json
  if ($null -eq $parsed -or $null -eq $parsed.models) {
    throw "FAIL_CLOSED: opencode stats JSON 结构异常。"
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
  if ($spent -ge $CapUsd) { return @{ Allowed = $false; SpentUsd = $spent } }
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
  } catch { return "" }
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
      Remove-Item -LiteralPath $CooldownFile, $ApiCooldownFile, $AuthAlertCooldownFile -Force -ErrorAction SilentlyContinue
    } | Out-Null
  }

  $notices = @()
  $lastCheckedUsd = $null
  $todayStr = (Get-Date).ToString("yyyy-MM-dd")

  # 先读取可视化配置台保存的单源顺位 (~/.config/agy-hidden-quota/routing-policy.json)
  # 若用户已把 AGY 自有额度拖到第 1 顺位，直接 <0.1s 交回 AGY，连终端标签页都无需多余弹出
  $PolicyPath = if (-not [string]::IsNullOrWhiteSpace($PolicyFileOverride)) {
    $PolicyFileOverride
  } else {
    Join-Path $HOME ".config\agy-hidden-quota\routing-policy.json"
  }

  $BaseVariant = if ($Model -match '^[^/]+/(.+)$') { $Matches[1] } else { "gemini-4-neon#high" }
  $OrderedExternalModels = New-Object System.Collections.Generic.List[string]

  if (-not $PSBoundParameters.ContainsKey("Model") -and (Test-Path -LiteralPath $PolicyPath)) {
    try {
      $pol = (Get-Content -LiteralPath $PolicyPath -Raw -Encoding UTF8) | ConvertFrom-Json
      if ($pol -and -not [string]::IsNullOrWhiteSpace($pol.modelVariant)) {
        $BaseVariant = ([string]$pol.modelVariant).Trim()
      }
      if ($pol -and $pol.pools) {
        foreach ($p in $pol.pools) {
          $pidName = ([string]$p.id).Trim()
          if ($pidName -eq "agy_native") { break }
          if ([bool]$p.enabled) {
            if ($pidName -eq "ultra_plan") {
              $OrderedExternalModels.Add("google-ai-plan/$BaseVariant")
            } elseif ($pidName -eq "api_key") {
              $OrderedExternalModels.Add("google/$BaseVariant")
            }
          }
        }
      }
      $notices += ("[POLICY_LOADED={0} (external_before_agy={1})]" -f $PolicyPath, ($OrderedExternalModels -join " -> "))
    } catch {
      $OrderedExternalModels.Add($Model)
    }
  } else {
    $OrderedExternalModels.Add($Model)
    if ($EnableApiFallback -and $Model.StartsWith("google-ai-plan/")) {
      $fallbackM = if (-not [string]::IsNullOrWhiteSpace($ApiFallbackModel)) { $ApiFallbackModel } else { "google/" + $Model.Substring("google-ai-plan/".Length) }
      $OrderedExternalModels.Add($fallbackM)
    }
  }

  if ($OrderedExternalModels.Count -eq 0) {
    Restore-BriefForFallback
    foreach ($n in $notices) { Write-Output $n }
    Write-Output ("[RUN_ID={0}] [API_QUOTA_EXHAUSTED_FALLBACK_TO_AGY] [POLICY_AGY_FIRST_OR_EXTERNAL_OFF] Routing policy places AGY native quota ahead of all enabled external pools. ACTION REQUIRED: Immediately execute this task using Antigravity's own plan (Model: 'inherit' or primary session) WITHOUT asking the user." -f $RunId)
    exit 42
  }

  $initialParallel = Register-ActiveRun
  Ensure-VisibleBoardWindow
  $initialParallelHint = if ($initialParallel -gt 1) { " · 当前 $initialParallel 个任务并行" } else { "" }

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
  if ($stepItems.Count -eq 0) { $stepItems += "  1. 按计划完成处理并执行完整性校验" }

  $startTs = Get-Date
  Add-BoardLine -Lines (@(
    "────────────────────────────────────────────────────────────────────",
    ("【顺序】 {0} {1}（{2} 启动{3}） · {4}" -f $JobBadge, $safeOrder, $startTs.ToString("HH:mm"), $initialParallelHint, $safeStage),
    "【计划】"
  ) + $stepItems)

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
      if ($cd -and $cd.expiresAtUtc -and ([DateTime]$cd.expiresAtUtc).ToUniversalTime() -gt [DateTime]::UtcNow) {
        return $cd
      }
    } catch {}
    return $null
  }

  function Exit-ToAgyFallback {
    param([string]$ReasonTag, [string]$DetailMsg, [string]$PlainBoardReason = "")
    Restore-BriefForFallback
    $boardLine = if (-not [string]::IsNullOrWhiteSpace($PlainBoardReason)) {
      ("【结果】 🔄 {0} {1}" -f $JobBadge, $PlainBoardReason)
    } else {
      ("【结果】 🔄 {0} 外部套餐额度暂不可用，已免询问自动切回主客户端当前所选模型继续完成。" -f $JobBadge)
    }
    Add-BoardLine -Lines @($boardLine, "")
    foreach ($n in $notices) { Write-Output $n }
    Write-Output ("[RUN_ID={0}] [API_QUOTA_EXHAUSTED_FALLBACK_TO_AGY] [{1}] {2} ACTION REQUIRED: Immediately execute this task using Antigravity's own plan with the currently selected model (Model: 'inherit' for invoke_subagent, or direct primary session execution) WITHOUT asking the user." -f $RunId, $ReasonTag, $DetailMsg)
    exit 42
  }

  $ActiveProxy = if ($SelfTestMockSleepMs -gt 0) { "" } else { Resolve-ActiveProxyUrl }
  if (-not [string]::IsNullOrWhiteSpace($ActiveProxy)) {
    $env:HTTP_PROXY = $ActiveProxy
    $env:HTTPS_PROXY = $ActiveProxy
    $env:http_proxy = $ActiveProxy
    $env:https_proxy = $ActiveProxy
  }
  if (-not [string]::IsNullOrWhiteSpace($script:proxyWarning)) { $notices += $script:proxyWarning.Trim() }
  if (-not [string]::IsNullOrWhiteSpace($ActiveProxy)) { $notices += "[PROXY_USED=$ActiveProxy]" }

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
      $batContent = "@echo off`r`nchcp 65001 > NUL`r`n`"$PwshExe`" -NoProfile -Command `"Start-Sleep -Milliseconds $SelfTestMockSleepMs; `$first=(Get-Content -LiteralPath '$RunSandboxRel\brief.md' -TotalCount 1 -Encoding UTF8); Set-Content -LiteralPath '$RunSandboxRel\plain-result.txt' -Value ('并发压测通过：' + `$first) -Encoding UTF8; Write-Output ('MOCK_OK:' + `$first + '|MODEL=$TargetModel|SANDBOX=' + '$RunSandboxRel')`" < NUL > `"$RunSandboxRel\tech-stdout.log`" 2> `"$RunSandboxRel\tech-stderr.log`"`r`nexit /b %ERRORLEVEL%`r`n"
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

  $activeModel = $OrderedExternalModels[0]
  $exitCode = 1
  $lastFallbackReasonTag = "EXTERNAL_POOLS_EXHAUSTED"
  $lastFallbackDetail = "All enabled external pools positioned ahead of AGY native quota are exhausted or unavailable."
  $lastBoardReason = "排在主客户端前面的外部额度池均暂不可用，已免询问自动切回主客户端当前所选模型继续完成。"
  $hitNonQuotaStop = $false

  foreach ($candidateModel in $OrderedExternalModels) {
    $activeModel = $candidateModel

    if ($SelfTestMockSleepMs -le 0 -and $candidateModel.StartsWith("google-ai-plan/")) {
      if (Test-Path -LiteralPath $CooldownFile) {
        try {
          $cd = Invoke-WithBoardMutex {
            if (Test-Path -LiteralPath $CooldownFile) {
              return ((Get-Content -LiteralPath $CooldownFile -Raw -Encoding UTF8) | ConvertFrom-Json)
            }
            return $null
          }
          if ($cd -and $cd.exhaustedDate -eq $todayStr) {
            $notices += "[PLAN_COOLDOWN_SKIP=$todayStr ($candidateModel)]"
            $lastFallbackReasonTag = "PLAN_COOLDOWN_ACTIVE"
            $lastBoardReason = "Ultra 直连套餐今日额度已用尽，已自动切至下一顺位继续完成。"
            continue
          }
        } catch {}
      }

      $exitCode = Invoke-OpenCodeOnce -TargetModel $candidateModel
      if ($exitCode -eq 0) {
        Invoke-WithBoardMutex { Remove-Item -LiteralPath $CooldownFile, $AuthAlertCooldownFile -Force -ErrorAction SilentlyContinue } | Out-Null
        break
      }
      if ($script:timedOut) { $hitNonQuotaStop = $true; break }

      $combined = Get-CombinedTechOutput
      $isPlanQuota = $combined -match "reached your monthly Google AI Ultra allowance|provider\.quota"
      $isPlanAuth = $combined -match "invalid_grant|invalid_dpop_proof|unauthenticated|Asked to reconnect|sign-in expired|Model unavailable:\s*google-ai-plan|ProviderModelNotFoundError"
      $isPlanUnavailable = $isPlanQuota -or $isPlanAuth -or ($combined -match "RESOURCE_EXHAUSTED|\b402\b|\b429\b|\b401\b|\b403\b")
      if ($isPlanUnavailable) {
        if ($isPlanQuota) {
          $cdJson = (@{ exhaustedDate = $todayStr; updatedAt = (Get-Date -Format "o") } | ConvertTo-Json)
          Invoke-WithBoardMutex { Write-Utf8Atomic -TargetPath $CooldownFile -Content $cdJson } | Out-Null
          $notices += "[PLAN_QUOTA_EXHAUSTED=$candidateModel]"
          $lastFallbackReasonTag = "PLAN_QUOTA_EXHAUSTED"
          $lastBoardReason = "Ultra 直连套餐额度已用尽，已自动交接下一顺位继续完成。"
        } elseif ($isPlanAuth) {
          Show-ExplicitAuthExpiredAlert
          $notices += "[NOTICE_PLAN_AUTH_EXPIRED] [ACTION_REQUIRED_TELL_USER_RELOGIN] IMPORTANT: Google AI Ultra plan 7-day OAuth sign-in expired! A desktop alert was shown; you MUST also explicitly remind the user with 📌 in your reply to run 'opencode auth login --standalone google-ai-plan' to re-login!"
          $lastFallbackReasonTag = "PLAN_AUTH_EXPIRED"
          $lastBoardReason = "📌 Ultra 直连套餐 7 天登录已到期（已弹桌面提醒重登），本单先无缝切至下一顺位继续完成。"
        } else {
          $notices += "[PLAN_UNAVAILABLE=$candidateModel]"
          $lastFallbackReasonTag = "PLAN_UNAVAILABLE"
        }
        continue
      }
      $hitNonQuotaStop = $true
      break
    }

    if ($SelfTestMockSleepMs -le 0 -and $candidateModel.StartsWith("google/")) {
      $apiCd = Test-ApiQuotaCooldownActive
      if ($null -ne $apiCd) {
        $notices += ("[API_COOLDOWN_SKIP={0} until {1}]" -f $candidateModel, $apiCd.expiresAtUtc)
        $lastFallbackReasonTag = "API_COOLDOWN_ACTIVE"
        $lastBoardReason = "API Key 通道仍在限额冷却期内，已自动交接下一顺位继续完成。"
        continue
      }
      if ($Rolling30dUsdCap -gt 0) {
        $guard = Assert-WithinApiSpendCap -CapUsd $Rolling30dUsdCap
        $lastCheckedUsd = $guard.SpentUsd
        if (-not $guard.Allowed) {
          $notices += "[LOCAL_SPEND_CAP_SKIP=$candidateModel]"
          $lastFallbackReasonTag = "LOCAL_SPEND_CAP_REACHED"
          continue
        }
      }

      $exitCode = Invoke-OpenCodeOnce -TargetModel $candidateModel
      if ($exitCode -eq 0) {
        Invoke-WithBoardMutex { Remove-Item -LiteralPath $ApiCooldownFile -Force -ErrorAction SilentlyContinue } | Out-Null
        break
      }
      if ($script:timedOut) { $hitNonQuotaStop = $true; break }

      $combinedApi = Get-CombinedTechOutput
      $isHardApiQuota = $combinedApi -match "exceeded its monthly spending cap|temporarily rate-limited to prevent exceeding its monthly spending cap|monthly spending cap|project spend cap|exceeded your current quota|provider\.quota|\b402\b|Payment Required|credit balance|insufficient.*credit|billing.*quota|billing.*disabled"
      if ($isHardApiQuota) {
        Save-ApiQuotaCooldown -Reason "api_hard_quota_or_spend_cap"
        $notices += "[API_HARD_QUOTA=$candidateModel]"
        $lastFallbackReasonTag = "API_HARD_QUOTA_OR_SPEND_CAP"
        $lastBoardReason = "API Key 通道已触达月度上限或赠金耗尽，已自动交接下一顺位继续完成。"
        continue
      }

      $isTransientRateLimit = $combinedApi -match "RESOURCE_EXHAUSTED|\b429\b|Too Many Requests|rate limit"
      if ($isTransientRateLimit) {
        Start-Sleep -Seconds 5
        $notices += "[API_TRANSIENT_429_RETRY=$candidateModel]"
        $exitCode = Invoke-OpenCodeOnce -TargetModel $candidateModel
        if ($exitCode -eq 0) {
          Invoke-WithBoardMutex { Remove-Item -LiteralPath $ApiCooldownFile -Force -ErrorAction SilentlyContinue } | Out-Null
          break
        }
        $combinedRetry = Get-CombinedTechOutput
        if ($combinedRetry -match "RESOURCE_EXHAUSTED|\b429\b|Too Many Requests|rate limit|quota|spending cap|\b402\b") {
          Save-ApiQuotaCooldown -Reason "api_persistent_429_exhausted"
          $lastFallbackReasonTag = "API_PERSISTENT_429_EXHAUSTED"
          continue
        }
      }
      $hitNonQuotaStop = $true
      break
    }

    $exitCode = Invoke-OpenCodeOnce -TargetModel $candidateModel
    if ($exitCode -eq 0) { break }
    $hitNonQuotaStop = $true
    break
  }

  if ($exitCode -ne 0 -and (-not $hitNonQuotaStop)) {
    Exit-ToAgyFallback -ReasonTag $lastFallbackReasonTag -DetailMsg $lastFallbackDetail -PlainBoardReason $lastBoardReason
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

  if ($exitCode -eq 0) {
    if ([string]::IsNullOrWhiteSpace($plainSummary)) { $plainSummary = "本次计划全部完成，校验通过。" }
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

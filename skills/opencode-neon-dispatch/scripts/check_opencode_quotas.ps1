param(
  [string]$TaskLabel = "定时额度巡检",
  [switch]$ApiCreditGrantWindow,
  [switch]$ProbeApiChannel,
  [switch]$NoPopup,
  [switch]$ForceDemoPopup
)

$ErrorActionPreference = "Stop"
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
$OutputEncoding = [System.Text.Encoding]::UTF8

if ($PSVersionTable.PSVersion.Major -lt 7) {
  throw "必须使用 PowerShell 7 (pwsh) 运行额度巡检。"
}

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

$PwshExe = Resolve-Pwsh7Path
$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$ViewerScript = Join-Path $ScriptDir "opencode_board_viewer.ps1"
$BoardDir = Join-Path $env:LOCALAPPDATA "opencode-visible-board"
if (-not (Test-Path -LiteralPath $BoardDir)) {
  New-Item -ItemType Directory -Force -Path $BoardDir | Out-Null
}

$BoardLog = Join-Path $BoardDir "overview-quota.log"
$BoardPidFile = Join-Path $BoardDir "overview-viewer.pid"
$PlanCooldownFile = Join-Path $BoardDir "plan-quota-cooldown.json"
$ApiCooldownFile = Join-Path $BoardDir "api-quota-cooldown.json"
$WatchStatusFile = Join-Path $BoardDir "quota-watch-status.json"
$LatestArrivalFile = Join-Path $BoardDir "latest-quota-arrival.txt"
$ProbeSandbox = Join-Path $BoardDir ("quota-probe-" + $PID + "-" + ([guid]::NewGuid().ToString("N").Substring(0, 6)))
New-Item -ItemType Directory -Force -Path $ProbeSandbox | Out-Null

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

function Invoke-WithBoardMutex {
  param([scriptblock]$Action)
  $mtx = New-Object System.Threading.Mutex($false, "Local\OpenCodeVisibleBoardMutex_v2")
  $acquired = $false
  try {
    try {
      $acquired = $mtx.WaitOne(8000)
    } catch [System.Threading.AbandonedMutexException] {
      $acquired = $true
    }
    if (-not $acquired) {
      throw "获取看板互斥锁超时。"
    }
    return (& $Action)
  } finally {
    if ($acquired) {
      try { $mtx.ReleaseMutex() } catch {}
    }
    $mtx.Dispose()
  }
}

function Test-Pwsh7BoardViewerAlive {
  if (-not (Test-Path -LiteralPath $BoardPidFile)) { return $false }
  $rawPid = (Get-Content -LiteralPath $BoardPidFile -Raw -Encoding UTF8).Trim()
  if ($rawPid -notmatch '^\d+$') { return $false }
  $targetPid = [int]$rawPid
  $proc = Get-Process -Id $targetPid -ErrorAction SilentlyContinue
  if (-not $proc -or $proc.ProcessName -ne "pwsh") { return $false }
  return $true
}

function Start-JobSafeDetachedProcess {
  param([string]$CommandLine, [int]$ShowWindow = 0)
  try {
    $si = New-CimInstance -ClassName Win32_ProcessStartup -Property @{ ShowWindow = [uint16]$ShowWindow } -ClientOnly
    $res = Invoke-CimMethod -ClassName Win32_Process -MethodName Create -Arguments @{
      CommandLine               = $CommandLine
      ProcessStartupInformation = $si
    }
    if ($res -and $res.ReturnValue -eq 0) {
      return $true
    }
  } catch {}
  return $false
}

function Ensure-VisibleBoardWindowAndAppend {
  param([string[]]$Lines)
  Invoke-WithBoardMutex {
    if (-not (Test-Path -LiteralPath $BoardLog)) {
      Write-Utf8Atomic -TargetPath $BoardLog -Content ""
    }
    $utf8NoBom = [System.Text.UTF8Encoding]::new($false)
    [System.IO.File]::AppendAllLines($BoardLog, [string[]]$Lines, $utf8NoBom)
    if (-not (Test-Pwsh7BoardViewerAlive) -and (Test-Path -LiteralPath $ViewerScript)) {
      $wtCmd = Get-Command wt.exe -ErrorAction SilentlyContinue
      $launched = $false
      if ($wtCmd -and $wtCmd.Source -and (Test-Path -LiteralPath $wtCmd.Source)) {
        try {
          & $wtCmd.Source -w 0 new-tab --suppressApplicationTitle --title "📌 额度与巡检" $PwshExe -NoExit -NoProfile -ExecutionPolicy Bypass -File $ViewerScript -BoardLogPath $BoardLog -PidFilePath $BoardPidFile -TabTitle "📌 额度与巡检" -HeaderSubtitle "固定总览标签页（集中显示额度到账与登录续期提醒，不混入开发会话）" | Out-Null
          $launched = $true
        } catch {}
      }
      if (-not $launched) {
        $cmdLine = "`"$PwshExe`" -NoExit -NoProfile -ExecutionPolicy Bypass -File `"$ViewerScript`" -BoardLogPath `"$BoardLog`" -PidFilePath `"$BoardPidFile`" -TabTitle `"📌 额度与巡检`""
        $launched = Start-JobSafeDetachedProcess -CommandLine $cmdLine -ShowWindow 4
      }
      for ($i = 0; $i -lt 12; $i++) {
        Start-Sleep -Milliseconds 250
        if (Test-Pwsh7BoardViewerAlive) { break }
      }
    }
  } | Out-Null
}

function Show-DetachedTopMostAlert {
  param([string]$Title, [string]$Body)
  if ($NoPopup) { return }
  $alertFile = Join-Path $BoardDir ("alert-msg-" + ([guid]::NewGuid().ToString("N").Substring(0, 8)) + ".json")
  $payload = (@{ title = $Title; body = $Body } | ConvertTo-Json -Compress)
  Write-Utf8Atomic -TargetPath $alertFile -Content $payload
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
  [void][System.Windows.Forms.MessageBox]::Show(`$form, [string]`$d.body, [string]`$d.title, [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information)
  `$form.Dispose()
}
"@
  $encoded = [Convert]::ToBase64String([System.Text.Encoding]::Unicode.GetBytes($inlineCmd))
  $cmdLine = "`"$PwshExe`" -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -EncodedCommand $encoded"
  if (-not (Start-JobSafeDetachedProcess -CommandLine $cmdLine -ShowWindow 0)) {
    Start-Process -FilePath $PwshExe -ArgumentList @("-NoProfile", "-ExecutionPolicy", "Bypass", "-WindowStyle", "Hidden", "-EncodedCommand", $encoded) -WindowStyle Hidden | Out-Null
  }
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
      return @{ Ok = $false; Reason = "trace_unreachable" }
    }
    $loc = $Matches[1]
    if ($blockedLocs -contains $loc) {
      return @{ Ok = $false; Reason = "blocked_region_$loc" }
    }
    $httpCode = (& curl.exe -sS -o NUL -w "%{http_code}" -m 5 -x $ProxyUrl "https://generativelanguage.googleapis.com/" 2>$null)
    if ($LASTEXITCODE -ne 0 -or ($httpCode -ne "404" -and $httpCode -ne "200")) {
      return @{ Ok = $false; Reason = "google_api_http_$httpCode" }
    }
    return @{ Ok = $true; Loc = $loc }
  } catch {
    return @{ Ok = $false; Reason = "probe_exception" }
  }
}

function Resolve-VerifiedProxyUrl {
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

  foreach ($cand in $candidates) {
    $probe = Test-ProxyForGemini -ProxyUrl $cand
    if ($probe.Ok) {
      return @{ Ok = $true; ProxyUrl = $cand; Loc = $probe.Loc }
    }
  }
  return @{ Ok = $false; ProxyUrl = ""; Loc = "" }
}

function Read-SharedText {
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

function Invoke-ChannelProbe {
  param([string]$TargetModel, [string]$ProxyUrl, [string]$Slug)
  $outFile = Join-Path $ProbeSandbox "$Slug-out.log"
  $errFile = Join-Path $ProbeSandbox "$Slug-err.log"
  $batFile = Join-Path $ProbeSandbox "$Slug-run.cmd"
  $haltRegex = "reached your monthly Google AI Ultra allowance|exceeded its monthly spending cap|temporarily rate-limited to prevent exceeding its monthly spending cap|exceeded your current quota|provider\.quota|credit balance|API_KEY_INVALID|invalid_grant|invalid_dpop_proof|sign-in expired|unauthenticated|Asked to reconnect"

  $proxyLines = if (-not [string]::IsNullOrWhiteSpace($ProxyUrl)) {
    "set `"HTTP_PROXY=$ProxyUrl`"`r`nset `"HTTPS_PROXY=$ProxyUrl`"`r`nset `"http_proxy=$ProxyUrl`"`r`nset `"https_proxy=$ProxyUrl`"`r`n"
  } else { "" }

  $batContent = "@echo off`r`nchcp 65001 > NUL`r`n$proxyLines`r`nopencode run --standalone --auto --archived --model $TargetModel `"Reply with OK only.`" < NUL > `"$outFile`" 2> `"$errFile`"`r`nexit /b %ERRORLEVEL%`r`n"
  Write-Utf8Atomic -TargetPath $batFile -Content $batContent

  $start = Get-Date
  $proc = Start-Process -FilePath "cmd.exe" -ArgumentList @("/c", "`"$batFile`"") -WorkingDirectory $ProbeSandbox -WindowStyle Hidden -PassThru
  while (-not $proc.HasExited) {
    Start-Sleep -Milliseconds 250
    $live = (Read-SharedText -Path $outFile) + "`n" + (Read-SharedText -Path $errFile)
    if ($live -match $haltRegex) {
      & taskkill.exe /PID $proc.Id /T /F 2>$null | Out-Null
      try { $proc.WaitForExit(1500) | Out-Null } catch {}
      return @{ ExitCode = 1; Output = $live }
    }
    if (((Get-Date) - $start).TotalSeconds -ge 45) {
      & taskkill.exe /PID $proc.Id /T /F 2>$null | Out-Null
      try { $proc.WaitForExit(1500) | Out-Null } catch {}
      return @{ ExitCode = 124; Output = ($live + "`n[TIMEOUT_45S]") }
    }
  }
  $proc.WaitForExit()
  $finalText = (Read-SharedText -Path $outFile) + "`n" + (Read-SharedText -Path $errFile)
  return @{ ExitCode = $proc.ExitCode; Output = $finalText }
}

try {
  $now = Get-Date
  $todayStr = $now.ToString("yyyy-MM-dd")
  $nowText = $now.ToString("yyyy-MM-dd HH:mm:ss")

  if ($ForceDemoPopup) {
    Show-DetachedTopMostAlert -Title "OpenCode 额度提醒自测" -Body "桌面置顶显性提醒通道自测成功。"
    Write-Output '{"demoPopup":true}'
    exit 0
  }

  $prevState = @{
    planStatus                = ""
    apiStatus                 = ""
    notifiedPlanAvailableDate = ""
    notifiedApiGrantCheckDate = ""
    notifiedAuthExpiredDate   = ""
  }
  if (Test-Path -LiteralPath $WatchStatusFile) {
    try {
      $loaded = (Get-Content -LiteralPath $WatchStatusFile -Raw -Encoding UTF8) | ConvertFrom-Json
      if ($loaded) {
        foreach ($k in @("planStatus", "apiStatus", "notifiedPlanAvailableDate", "notifiedApiGrantCheckDate", "notifiedAuthExpiredDate")) {
          if ($null -ne $loaded.$k) { $prevState[$k] = [string]$loaded.$k }
        }
      }
    } catch {}
  }

  $proxyInfo = Resolve-VerifiedProxyUrl
  if (-not $proxyInfo.Ok) {
    $skipResult = [ordered]@{
      checkedAt             = $nowText
      taskLabel             = $TaskLabel
      networkOk             = $false
      planStatus            = "SKIPPED_NO_PROXY"
      planPlainSummary      = "本机代理当前未开启或不可达 Google 接口，本次跳过网络探测。"
      apiStatus             = "PROTECTED_PREPAY_SKIP"
      apiPlainSummary       = "140 美元赠金已用完，为保护 1.66 美元自费预存余额，日常不发付费测试请求。"
      hasArrival            = $false
      hasActionableReminder = $false
      alertTriggered        = $false
    }
    Write-Output ($skipResult | ConvertTo-Json -Depth 4)
    exit 0
  }

  # 1. 探测 Google AI Ultra Plan 直连池（默认模型 Neon High）
  $planProbe = Invoke-ChannelProbe -TargetModel "google-ai-plan/gemini-4-neon#high" -ProxyUrl $proxyInfo.ProxyUrl -Slug "plan"
  $planStatus = "UNKNOWN_ERROR"
  $planPlain = "Plan 套餐通道探测异常，待下次重试。"
  if ($planProbe.ExitCode -eq 0) {
    $planStatus = "AVAILABLE"
    $planPlain = "Google AI Ultra Plan 套餐（Neon High）当前额度充足且可正常调用！"
    Invoke-WithBoardMutex { Remove-Item -LiteralPath $PlanCooldownFile -Force -ErrorAction SilentlyContinue } | Out-Null
  } elseif ($planProbe.Output -match "sign-in expired|invalid_grant|invalid_dpop_proof|unauthenticated|Asked to reconnect|Model unavailable:\s*google-ai-plan|ProviderModelNotFoundError") {
    $planStatus = "AUTH_EXPIRED"
    $planPlain = "OpenCode 的 7 天 Google 登录授权已到期，需运行 opencode auth login --standalone google-ai-plan 重新登录续期。"
  } elseif ($planProbe.Output -match "reached your monthly Google AI Ultra allowance|provider\.quota") {
    $planStatus = "QUOTA_EXHAUSTED"
    $planPlain = "Plan 套餐本月第三方直连额度已用尽，等待下轮周期（预计每月 18~20 日）刷新。"
  } else {
    $planStatus = "UNAVAILABLE"
    $planPlain = "Plan 套餐通道暂不可用（非到账状态）。"
  }

  # 2. API Key 通道（默认不发付费请求，防止 1 月 1 日月度封顶清零后误扣 $1.66 Prepay 自费预存并产生假到账误报）
  $apiStatus = "PROTECTED_PREPAY_SKIP"
  $apiPlain = "前期 140 美元开发者赠金已全部用完（可用赠金 0 美元），为保护账上剩余 1.66 美元自费预存余额，已跳过付费接口试探；每月 9~12 日发放窗口会专门弹窗提醒核对新百刀赠金。"
  if ($ProbeApiChannel) {
    $apiProbe = Invoke-ChannelProbe -TargetModel "google/gemini-4-neon#high" -ProxyUrl $proxyInfo.ProxyUrl -Slug "api"
    if ($apiProbe.ExitCode -eq 0) {
      $apiStatus = "CALLABLE_CHECK_CREDITS"
      $apiPlain = "API 接口可调通（注意：请确认 AI Studio Billing 顶部显示新赠金而非扣减 1.66 美元自费预存余额）。"
    } elseif ($apiProbe.Output -match "exceeded its monthly spending cap|monthly spending cap|project spend cap") {
      $apiStatus = "SPEND_CAP_LOCKED"
      $apiPlain = "API 通道仍受 AI Studio 项目月度 138 美元消费封顶保护拦截。"
    } else {
      $apiStatus = "UNAVAILABLE"
      $apiPlain = "API 通道当前不可用。"
    }
  }

  # 仅在「从无额度/不可用 -> 恢复为 AVAILABLE」时判为新到账，避免本来就有额度时每天重复弹窗
  $planNewlyRecovered = ($planStatus -eq "AVAILABLE") -and ($prevState.planStatus -ne "AVAILABLE")
  $shouldPopupAuthExpired = ($planStatus -eq "AUTH_EXPIRED") -and ($prevState.notifiedAuthExpiredDate -ne $todayStr)
  $shouldPopupApiGrantWindow = $ApiCreditGrantWindow -and ($prevState.notifiedApiGrantCheckDate -ne $todayStr)

  $alertTriggered = $false
  $notifiedPlanDate = if ($planStatus -eq "AVAILABLE") {
    if ([string]::IsNullOrWhiteSpace($prevState.notifiedPlanAvailableDate)) { $todayStr } else { $prevState.notifiedPlanAvailableDate }
  } else { "" }
  $notifiedApiGrantDate = $prevState.notifiedApiGrantCheckDate
  $notifiedAuthDate = $prevState.notifiedAuthExpiredDate

  if ($planNewlyRecovered) {
    $notifiedPlanDate = $todayStr
    $popupBody = "✅ OpenCode 里的 Google AI Ultra 套餐（Neon High）额度已恢复可用！`r`n`r`n当前默认开关已处于开启状态，后续多文件编码与排查子任务会自动优先使用 Ultra 套餐额度。"
    Write-Utf8Atomic -TargetPath $LatestArrivalFile -Content ("[{0}] {1}`r`n{2}" -f $nowText, $TaskLabel, $popupBody)
    Ensure-VisibleBoardWindowAndAppend -Lines @(
      "════════════════════════════════════════════════════════════════════",
      ("🎉【Ultra 套餐额度已恢复】 {0}（{1}）" -f $TaskLabel, $now.ToString("MM-dd HH:mm")),
      ("  · Plan 套餐：{0}" -f $planPlain),
      "════════════════════════════════════════════════════════════════════",
      ""
    )
    Show-DetachedTopMostAlert -Title "🎉 OpenCode Ultra 套餐额度已到账恢复！" -Body $popupBody
    $alertTriggered = $true
  }

  if ($shouldPopupAuthExpired) {
    $notifiedAuthDate = $todayStr
    Ensure-VisibleBoardWindowAndAppend -Lines @(
      "────────────────────────────────────────────────────────────────────",
      ("📌【Ultra 套餐 7 天登录续期提醒】 {0}（{1}）" -f $TaskLabel, $now.ToString("MM-dd HH:mm")),
      "  · 7 天登录授权已到期，重登一次（opencode auth login --standalone google-ai-plan）即可继续使用套餐额度。",
      ""
    )
    if (-not $NoPopup) {
      $reloginScript = Join-Path $ScriptDir "relogin_prompt.ps1"
      $wtCmd = Get-Command wt.exe -ErrorAction SilentlyContinue
      $openedTab = $false
      if ($wtCmd -and $wtCmd.Source -and (Test-Path -LiteralPath $wtCmd.Source) -and (Test-Path -LiteralPath $reloginScript)) {
        $wtLine = "`"$($wtCmd.Source)`" new-tab --suppressApplicationTitle --title `"📌 OpenCode 请重新登录`" `"$PwshExe`" -NoExit -NoProfile -ExecutionPolicy Bypass -File `"$reloginScript`""
        $openedTab = Start-JobSafeDetachedProcess -CommandLine $wtLine -ShowWindow 1
      }
      if (-not $openedTab -and (Test-Path -LiteralPath $reloginScript)) {
        [void](Start-JobSafeDetachedProcess -CommandLine "`"$PwshExe`" -NoExit -NoProfile -ExecutionPolicy Bypass -File `"$reloginScript`"" -ShowWindow 1)
      }
    }
    $alertTriggered = $true
  }

  if ($shouldPopupApiGrantWindow) {
    $notifiedApiGrantDate = $todayStr
    $grantBody = "今天已进入每月 9~12 日 Google Developer Program 百刀赠金发放窗口（上期入账周年日为 12 月 9~11 日）！`r`n`r`n· Ultra 套餐当前状态：$planPlain`r`n· 百刀 API 赠金核验提醒：因账上还有 1.66 美元自费预存余额，脚本未直接发付费请求以免误扣零钱或假报到账；请打开 AI Studio Billing 页面看一眼顶部是否已从「0 eligible GCP credits」变成「100 eligible GCP credits」。一旦到账告诉 Antigravity 一声即可恢复二级赠金兜底！"
    Ensure-VisibleBoardWindowAndAppend -Lines @(
      "════════════════════════════════════════════════════════════════════",
      ("📌【每月 9~12 日百刀 API 赠金核验提醒】 {0}（{1}）" -f $TaskLabel, $now.ToString("MM-dd HH:mm")),
      ("  · Plan 套餐：{0}" -f $planPlain),
      "  · API 赠金：请看一眼 AI Studio Billing 顶部是否已变为 $100 eligible GCP credits（防误扣 $1.66 自费预存）。",
      "════════════════════════════════════════════════════════════════════",
      ""
    )
    Show-DetachedTopMostAlert -Title "📌 每月百刀 API 赠金到账窗口提醒" -Body $grantBody
    $alertTriggered = $true
  }

  $newState = [ordered]@{
    checkedAt                 = $nowText
    taskLabel                 = $TaskLabel
    proxyLocation             = $proxyInfo.Loc
    planStatus                = $planStatus
    planPlainSummary          = $planPlain
    apiStatus                 = $apiStatus
    apiPlainSummary           = $apiPlain
    hasArrival                = $planNewlyRecovered
    hasActionableReminder     = ($planNewlyRecovered -or $shouldPopupAuthExpired -or $shouldPopupApiGrantWindow)
    alertTriggered            = $alertTriggered
    notifiedPlanAvailableDate = $notifiedPlanDate
    notifiedApiGrantCheckDate = $notifiedApiGrantDate
    notifiedAuthExpiredDate   = $notifiedAuthDate
  }
  Write-Utf8Atomic -TargetPath $WatchStatusFile -Content ($newState | ConvertTo-Json -Depth 4)
  Write-Output ($newState | ConvertTo-Json -Depth 4)
  exit 0
} finally {
  if (Test-Path -LiteralPath $ProbeSandbox) {
    Remove-Item -LiteralPath $ProbeSandbox -Recurse -Force -ErrorAction SilentlyContinue
  }
}

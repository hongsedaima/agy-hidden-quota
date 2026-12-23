param(
  [ValidateSet("Ultra", "Pro")]
  [string]$Tier = "Ultra",

  [switch]$EnableApiChannel,

  [int]$GrantDayStart = 9,

  [int]$GrantDayEnd = 12,

  [int]$UltraRefreshDayStart = 18,

  [int]$UltraRefreshDayEnd = 20,

  [string]$TimeZone = "Asia/Shanghai",

  [switch]$DryRun
)

$ErrorActionPreference = "Stop"
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
$OutputEncoding = [System.Text.Encoding]::UTF8

if ($PSVersionTable.PSVersion.Major -lt 7) {
  throw "请使用 PowerShell 7+ (pwsh) 执行安装脚本。"
}

$RepoRoot = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
$SourceSkillDir = Join-Path $RepoRoot "skills\opencode-neon-dispatch"
$TargetSkillDir = Join-Path $HOME ".agents\skills\opencode-neon-dispatch"
$OpenCodeConfigDir = Join-Path $HOME ".config\opencode"
$OpenCodeConfigPath = Join-Path $OpenCodeConfigDir "opencode.json"
$GeminiDir = Join-Path $HOME ".gemini"
$GeminiRulePath = Join-Path $GeminiDir "GEMINI.md"
$SidecarsRoot = Join-Path $GeminiDir "config\sidecars"

$DefaultProvider = if ($Tier -eq "Ultra") { "google-ai-plan" } else { "google" }
$DefaultFullModel = "$DefaultProvider/gemini-4-neon#high"
$ApiFlagHint = if ($EnableApiChannel -or $Tier -eq "Pro") { " -EnableApiFallback" } else { "" }

Write-Host "=== [1/5] 安装技能文件至 $TargetSkillDir ===" -ForegroundColor Cyan
if (-not $DryRun) {
  New-Item -ItemType Directory -Force -Path (Join-Path $TargetSkillDir "scripts") | Out-Null
  Copy-Item -LiteralPath (Join-Path $SourceSkillDir "SKILL.md") -Destination (Join-Path $TargetSkillDir "SKILL.md") -Force
  foreach ($fn in @("run_opencode_visible.ps1", "opencode_board_gui.ps1", "opencode_board_viewer.ps1", "check_opencode_quotas.ps1", "relogin_prompt.ps1", "run_opencode_macos.sh")) {
    $srcPath = Join-Path $SourceSkillDir "scripts\$fn"
    if (Test-Path -LiteralPath $srcPath) {
      Copy-Item -LiteralPath $srcPath -Destination (Join-Path $TargetSkillDir "scripts\$fn") -Force
    }
  }
  foreach ($webFn in @("config_server.py", "open_config_ui.ps1")) {
    $webSrc = Join-Path $RepoRoot "scripts\$webFn"
    if (Test-Path -LiteralPath $webSrc) {
      Copy-Item -LiteralPath $webSrc -Destination (Join-Path $TargetSkillDir "scripts\$webFn") -Force
    }
  }
  $pyCmd = Get-Command python -ErrorAction SilentlyContinue
  if ($pyCmd) {
    & $pyCmd.Source (Join-Path $TargetSkillDir "scripts\config_server.py") --init-only | Out-Null
  }
}

Write-Host "=== [2/5] 配置 OpenCode 默认满血模型 ($DefaultFullModel) ===" -ForegroundColor Cyan
if (-not $DryRun) {
  New-Item -ItemType Directory -Force -Path $OpenCodeConfigDir | Out-Null
  $cfg = [ordered]@{
    '$schema' = "https://opencode.ai/config.json"
    model     = [ordered]@{
      providerID = $DefaultProvider
      model      = "gemini-4-neon"
      variant    = "high"
    }
  }
  if (Test-Path -LiteralPath $OpenCodeConfigPath) {
    try {
      $existing = (Get-Content -LiteralPath $OpenCodeConfigPath -Raw -Encoding UTF8) | ConvertFrom-Json -AsHashtable
      if ($existing) {
        foreach ($k in $existing.Keys) {
          if ($k -ne '$schema' -and $k -ne 'model') {
            $cfg[$k] = $existing[$k]
          }
        }
      }
    } catch {}
  }
  [System.IO.File]::WriteAllText($OpenCodeConfigPath, ($cfg | ConvertTo-Json -Depth 8), [System.Text.UTF8Encoding]::new($false))
}

Write-Host "=== [3/5] 配置 Windows Terminal 单窗口多标签与关闭二次确认 ===" -ForegroundColor Cyan
$wtSettingsCandidates = @(
  "$env:LOCALAPPDATA\Packages\Microsoft.WindowsTerminal_8wekyb3d8bbwe\LocalState\settings.json",
  "$env:LOCALAPPDATA\Packages\Microsoft.WindowsTerminalPreview_8wekyb3d8bbwe\LocalState\settings.json",
  "$env:LOCALAPPDATA\Microsoft\Windows Terminal\settings.json"
)
foreach ($wtPath in $wtSettingsCandidates) {
  if (Test-Path -LiteralPath $wtPath) {
    Write-Host "  已定位终端配置: $wtPath"
    if (-not $DryRun) {
      $wtObj = (Get-Content -LiteralPath $wtPath -Raw -Encoding UTF8) | ConvertFrom-Json -AsHashtable
      $wtObj["windowingBehavior"] = "useAnyExisting"
      $wtObj["warning.confirmCloseAllTabs"] = $true
      $wtObj["tabWidthMode"] = "titleLength"
      if (-not $wtObj.ContainsKey("profiles") -or -not ($wtObj["profiles"] -is [System.Collections.IDictionary])) {
        $wtObj["profiles"] = @{}
      }
      if (-not $wtObj["profiles"].ContainsKey("list") -or -not $wtObj["profiles"]["list"]) {
        $wtObj["profiles"]["list"] = @()
      }
      $pwshCmd = (Get-Command pwsh -ErrorAction SilentlyContinue).Source
      if (-not $pwshCmd) { $pwshCmd = "C:\Program Files\PowerShell\7\pwsh.exe" }
      $boardProfile = [ordered]@{
        guid        = "{a679b0a4-7c01-4e92-9b1f-0c0de00b0a4d}"
        name        = "AGY Quota Board"
        hidden      = $true
        closeOnExit = "always"
        commandline = $pwshCmd
      }
      $newList = New-Object System.Collections.ArrayList
      $replaced = $false
      foreach ($item in $wtObj["profiles"]["list"]) {
        if ($item["name"] -eq "AGY Quota Board" -or $item["guid"] -eq "{a679b0a4-7c01-4e92-9b1f-0c0de00b0a4d}") {
          [void]$newList.Add($boardProfile)
          $replaced = $true
        } else {
          [void]$newList.Add($item)
        }
      }
      if (-not $replaced) { [void]$newList.Add($boardProfile) }
      $wtObj["profiles"]["list"] = @($newList)
      [System.IO.File]::WriteAllText($wtPath, ($wtObj | ConvertTo-Json -Depth 16), [System.Text.UTF8Encoding]::new($false))
    }
  }
}

Write-Host "=== [4/5] 无损合并隐藏额度自动接力规则至 $GeminiRulePath ===" -ForegroundColor Cyan
$skillMdNorm = ($TargetSkillDir -replace '\\', '/') + "/SKILL.md"
$markerStart = "<!-- AGY-HIDDEN-QUOTA:START -->"
$markerEnd = "<!-- AGY-HIDDEN-QUOTA:END -->"
$ruleBlock = @"
$markerStart
## AGY 隐藏额度自动接力开关（agy-hidden-quota · Tier: $Tier）
- **默认外部隐藏池优先 + 无感回退 AGY 自身套餐**：跨文件编码、模块重构、单测闭环、多模块只读摸底与批量排查核验，默认激活 `opencode-neon-dispatch` 技能（`$skillMdNorm`）调用本地 `opencode`（默认模型锁死 `$DefaultFullModel`$ApiFlagHint）。当外部隐藏额度耗尽或 7 天 OAuth 登录到期（返回 `EXIT=42` `[API_QUOTA_EXHAUSTED_FALLBACK_TO_AGY]`）时，**免询问直接切回 AGY 自身套餐当前所选模型（`Model: "inherit"`）继续完成任务**；1~2 处极小改动、网页/模拟器视觉验收、生产部署与含密钥代码直接由 AGY 主会话处理。
$markerEnd
"@

if (-not $DryRun) {
  New-Item -ItemType Directory -Force -Path $GeminiDir | Out-Null
  $currentRule = if (Test-Path -LiteralPath $GeminiRulePath) { Get-Content -LiteralPath $GeminiRulePath -Raw -Encoding UTF8 } else { "" }
  $pattern = "(?s)" + [regex]::Escape($markerStart) + ".*?" + [regex]::Escape($markerEnd)
  if ($currentRule -match $pattern) {
    $updatedRule = [regex]::Replace($currentRule, $pattern, $ruleBlock)
  } elseif ([string]::IsNullOrWhiteSpace($currentRule)) {
    $updatedRule = $ruleBlock + "`r`n"
  } else {
    $updatedRule = $currentRule.TrimEnd() + "`r`n`r`n" + $ruleBlock + "`r`n"
  }
  [System.IO.File]::WriteAllText($GeminiRulePath, $updatedRule, [System.Text.UTF8Encoding]::new($false))
}

Write-Host "=== [5/5] 生成三组额度到账定时巡检任务（初始未启用，供用户在 AGY 卡片一键开启） ===" -ForegroundColor Cyan
$checkScriptForward = (($TargetSkillDir -replace '\\', '/') + "/scripts/check_opencode_quotas.ps1")
$skillDirForward = ($TargetSkillDir -replace '\\', '/')

$watchers = @(
  @{
    id   = "opencode-monthly-grant-watch"
    name = "OpenCode 百刀/四十刀赠金与套餐到账巡检（每月${GrantDayStart}-${GrantDayEnd}日）"
    cron = "CRON_TZ=$TimeZone 0 10,16,21 ${GrantDayStart}-${GrantDayEnd} * *"
    flag = " -TaskLabel Monthly-Grant-Window -ApiCreditGrantWindow"
    desc = "每月 ${GrantDayStart}~${GrantDayEnd} 日 10:00/16:00/21:00 检查隐藏额度刷新并弹出桌面置顶提醒核对新月度 GCP 赠金。"
  },
  @{
    id   = "opencode-ultra-refresh-watch"
    name = "OpenCode Ultra 套餐月度刷新巡检（每月${UltraRefreshDayStart}-${UltraRefreshDayEnd}日）"
    cron = "CRON_TZ=$TimeZone 0 10,16,21 ${UltraRefreshDayStart}-${UltraRefreshDayEnd} * *"
    flag = " -TaskLabel Ultra-Monthly-Refresh"
    desc = "每月 ${UltraRefreshDayStart}~${UltraRefreshDayEnd} 日 10:00/16:00/21:00 检查 Ultra 套餐第三方直连额度恢复并桌面弹窗通知。"
  },
  @{
    id   = "opencode-quota-daily-watch"
    name = "OpenCode 隐藏额度与7天登录日常巡检（每日10:30）"
    cron = "CRON_TZ=$TimeZone 30 10 * * *"
    flag = " -TaskLabel Daily-Routine-Watch"
    desc = "每日 10:30 例行静默检查隐藏套餐恢复状态与 7 天登录续期提醒，有结果立即桌面弹窗通知。"
  }
)

if (-not $DryRun) {
  foreach ($w in $watchers) {
    $sDir = Join-Path $SidecarsRoot $w.id
    New-Item -ItemType Directory -Force -Path $sDir | Out-Null
    $cmdPrefix = "pwsh -NoProfile -ExecutionPolicy Bypass -File $checkScriptForward"
    $promptText = "请执行隐藏额度到账巡检命令：`$cmdPrefix$($w.flag)`。根据输出 JSON 用 1~2 句简体中文纯白话汇报结果：若额度恢复可用或处于赠金发放窗口，句首以 `✅ 🎉` 或 `📌` 醒目汇报；否则以 `⏳` 简报即可。"
    $sidecarObj = [ordered]@{
      builtin           = "schedule"
      args              = @($w.cron, "--reuse-conversation", "agentapi", "new-conversation", "--", $promptText)
      restart_policy    = "always"
      display_name      = $w.name
      description       = $w.desc
      agent_permissions = [ordered]@{
        access_grants = @(
          "command($cmdPrefix)",
          "read_file($skillDirForward)"
        )
      }
    }
    [System.IO.File]::WriteAllText((Join-Path $sDir "sidecar.json"), ($sidecarObj | ConvertTo-Json -Depth 8), [System.Text.UTF8Encoding]::new($false))
  }
}

Write-Host "✅ agy-hidden-quota 安装配置完成！（Tier=$Tier, Model=$DefaultFullModel, DryRun=$DryRun）" -ForegroundColor Green

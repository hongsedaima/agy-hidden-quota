param(
  [Parameter(Mandatory = $true)]
  [string]$BoardDir,

  [string]$PidFilePath = "",

  [int]$CloseCountdownSeconds = 5,

  [int]$EmptyGraceSeconds = 10
)

$ErrorActionPreference = "SilentlyContinue"
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
$OutputEncoding = [System.Text.Encoding]::UTF8

if ($PSVersionTable.PSVersion.Major -lt 7) {
  throw "OpenCode 看板小窗必须使用 PowerShell 7 (pwsh.exe) 运行。"
}

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[System.Windows.Forms.Application]::SetHighDpiMode([System.Windows.Forms.HighDpiMode]::PerMonitorV2) | Out-Null
[System.Windows.Forms.Application]::EnableVisualStyles()
[System.Windows.Forms.Application]::SetUnhandledExceptionMode([System.Windows.Forms.UnhandledExceptionMode]::CatchException)

if (-not (Test-Path -LiteralPath $BoardDir)) {
  New-Item -ItemType Directory -Force -Path $BoardDir | Out-Null
}
if ([string]::IsNullOrWhiteSpace($PidFilePath)) {
  $PidFilePath = Join-Path $BoardDir "board-gui.pid"
}
$ErrorLogPath = Join-Path $BoardDir "board-gui-error.log"
$TabsRegDir = Join-Path $BoardDir "tabs"
if (-not (Test-Path -LiteralPath $TabsRegDir)) {
  New-Item -ItemType Directory -Force -Path $TabsRegDir | Out-Null
}

function Write-GuiErrorLog {
  param([string]$Context, [object]$Err)
  try {
    $ts = (Get-Date).ToString("o")
    $msg = if ($Err -is [System.Exception]) { "$($Err.GetType().Name): $($Err.Message)" } else { "$Err" }
    [System.IO.File]::AppendAllText($ErrorLogPath, "[$ts] [$Context] $msg`r`n", [System.Text.UTF8Encoding]::new($false))
  } catch {}
}

[System.Windows.Forms.Application]::add_ThreadException({
  param($sender, $e)
  Write-GuiErrorLog -Context "ThreadException" -Err $e.Exception
})

Add-Type -ReferencedAssemblies @(
  "System.Windows.Forms",
  "System.Drawing",
  "System.ComponentModel.Primitives"
) -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
using System.Windows.Forms;

public class AgyNoFocusBoardForm : Form {
  [DllImport("dwmapi.dll")]
  private static extern int DwmSetWindowAttribute(IntPtr hwnd, int attr, ref int attrValue, int attrSize);

  protected override bool ShowWithoutActivation {
    get { return true; }
  }

  protected override void OnHandleCreated(EventArgs e) {
    base.OnHandleCreated(e);
    try {
      int useDark = 1;
      DwmSetWindowAttribute(this.Handle, 20, ref useDark, sizeof(int));
    } catch {}
  }
}
"@

function Write-Utf8AtomicLocal {
  param([string]$TargetPath, [string]$Content)
  $parent = Split-Path -Parent $TargetPath
  if (-not (Test-Path -LiteralPath $parent)) {
    New-Item -ItemType Directory -Force -Path $parent | Out-Null
  }
  $tmp = "{0}.{1}.tmp" -f $TargetPath, $PID
  [System.IO.File]::WriteAllText($tmp, $Content, [System.Text.UTF8Encoding]::new($false))
  [System.IO.File]::Move($tmp, $TargetPath, $true)
}

Write-Utf8AtomicLocal -TargetPath $PidFilePath -Content "$PID"

function Read-SharedText {
  param([string]$Path, [int64]$StartOffset = 0)
  if (-not (Test-Path -LiteralPath $Path)) {
    return @{ Text = ""; Offset = $StartOffset; Reset = $false }
  }
  try {
    $fs = [System.IO.FileStream]::new($Path, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
    try {
      $reset = $false
      if ($fs.Length -lt $StartOffset) {
        $StartOffset = 0
        $reset = $true
      }
      if ($fs.Length -eq $StartOffset) {
        return @{ Text = ""; Offset = $StartOffset; Reset = $reset }
      }
      $null = $fs.Seek($StartOffset, [System.IO.SeekOrigin]::Begin)
      $sr = [System.IO.StreamReader]::new($fs, [System.Text.Encoding]::UTF8, $true, 4096, $true)
      try {
        $txt = $sr.ReadToEnd()
        $pos = $fs.Position
      } finally {
        $sr.Dispose()
      }
      return @{ Text = $txt; Offset = $pos; Reset = $reset }
    } finally {
      $fs.Dispose()
    }
  } catch {
    return @{ Text = ""; Offset = $StartOffset; Reset = $false }
  }
}

function Read-FirstLineShared {
  param([string]$Path)
  if (-not (Test-Path -LiteralPath $Path)) { return "正在执行任务" }
  $res = Read-SharedText -Path $Path -StartOffset 0
  if ([string]::IsNullOrWhiteSpace($res.Text)) { return "正在执行任务" }
  $first = (($res.Text -split "\r?\n") | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | Select-Object -First 1)
  if ([string]::IsNullOrWhiteSpace($first)) { return "正在执行任务" }
  return ($first.Trim() -replace '\s{2,}', ' ')
}

function Format-Elapsed {
  param([int]$Seconds)
  if ($Seconds -lt 0) { $Seconds = 0 }
  $m = [int][math]::Floor($Seconds / 60)
  $s = $Seconds % 60
  if ($m -gt 0) { return ("{0:D2}分{1:D2}秒" -f $m, $s) }
  return ("{0}秒" -f $s)
}

function Test-HasLiveRunsInDir {
  param([string]$DirPath)
  if ([string]::IsNullOrWhiteSpace($DirPath) -or -not (Test-Path -LiteralPath $DirPath)) {
    return $false
  }
  $files = @(Get-ChildItem -LiteralPath $DirPath -Filter "*.json" -File -ErrorAction SilentlyContinue)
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

# Colors
$colWindowBg  = [System.Drawing.Color]::FromArgb(24, 26, 31)     # #181A1F
$colPanelBg   = [System.Drawing.Color]::FromArgb(17, 19, 24)     # #111318
$colBarBg     = [System.Drawing.Color]::FromArgb(30, 41, 59)     # #1E293B
$colTabHover  = [System.Drawing.Color]::FromArgb(38, 44, 54)     # #262C36
$colAccent    = [System.Drawing.Color]::FromArgb(56, 189, 248)   # #38BDF8
$colTextLight = [System.Drawing.Color]::FromArgb(248, 250, 252)  # #F8FAFC
$colTextMain  = [System.Drawing.Color]::FromArgb(226, 232, 240)  # #E2E8F0
$colTextDim   = [System.Drawing.Color]::FromArgb(148, 163, 184)  # #94A3B8
$colDivider   = [System.Drawing.Color]::FromArgb(51, 65, 85)     # #334155
$colWarn      = [System.Drawing.Color]::FromArgb(251, 191, 36)   # #FBBF24
$colGreen     = [System.Drawing.Color]::FromArgb(74, 222, 128)   # #4ADE80
$colRed       = [System.Drawing.Color]::FromArgb(248, 113, 113)  # #F87171
$colBlue      = [System.Drawing.Color]::FromArgb(96, 165, 250)   # #60A5FA
$colMilestone = [System.Drawing.Color]::FromArgb(203, 213, 225)  # #CBD5E1

$bodyFont     = [System.Drawing.Font]::new("Microsoft YaHei UI", [float]10, [System.Drawing.FontStyle]::Regular)
$bodyFontBold = [System.Drawing.Font]::new("Microsoft YaHei UI", [float]10, [System.Drawing.FontStyle]::Bold)
$tabFont      = [System.Drawing.Font]::new("Microsoft YaHei UI", [float]9.5, [System.Drawing.FontStyle]::Regular)
$tabFontBold  = [System.Drawing.Font]::new("Microsoft YaHei UI", [float]9.5, [System.Drawing.FontStyle]::Bold)
$statusFont   = [System.Drawing.Font]::new("Microsoft YaHei UI", [float]9.5, [System.Drawing.FontStyle]::Regular)

function Get-LineStyle {
  param([string]$Line)
  if ($Line -match "^─") { return @{ Color = $colDivider; Font = $bodyFont } }
  if ($Line -match "^(【任务】|【顺序】|【计划】|【进展】)") { return @{ Color = $colAccent; Font = $bodyFontBold } }
  if ($Line -match "^(【资源】|【切换】)") { return @{ Color = $colWarn; Font = $bodyFont } }
  if ($Line -match "^\s*•\s*\[") { return @{ Color = $colMilestone; Font = $bodyFont } }
  if ($Line -match "^【结果】\s*✅|^✅|^🎉") { return @{ Color = $colGreen; Font = $bodyFontBold } }
  if ($Line -match "^【结果】\s*(⚠️|❌)|^(⚠️|❌)|^📌") { return @{ Color = $colRed; Font = $bodyFontBold } }
  if ($Line -match "^【结果】\s*🔄") { return @{ Color = $colBlue; Font = $bodyFont } }
  return @{ Color = $colTextMain; Font = $bodyFont }
}

function Append-StyledText {
  param(
    [System.Windows.Forms.RichTextBox]$Box,
    [string]$Chunk,
    [bool]$ShouldScroll
  )
  if ([string]::IsNullOrEmpty($Chunk)) { return }
  $lines = $Chunk -split "\r?\n"
  $lastIdx = $lines.Count - 1
  for ($i = 0; $i -lt $lines.Count; $i++) {
    if ($i -eq $lastIdx -and $lines[$i] -eq "") { continue }
    $line = $lines[$i]
    # 跳过纯文本分割线，保持顶部清爽统一
    if ($line -match "^─{10,}\s*$") { continue }
    $style = Get-LineStyle -Line $line
    $Box.SelectionStart = $Box.TextLength
    $Box.SelectionLength = 0
    $Box.SelectionColor = $style.Color
    $Box.SelectionFont = $style.Font
    $Box.AppendText($line + "`r`n")
  }
  if ($ShouldScroll) {
    $Box.SelectionStart = $Box.TextLength
    $Box.ScrollToCaret()
  }
}

# 固定默认位置与尺寸（实测用户桌面 DPI-aware 工作区 2560x1528 下的理想摆放）
$defaultLeft   = 1302
$defaultTop    = 758
$defaultWidth  = 1272
$defaultHeight = 783

$workArea = [System.Windows.Forms.Screen]::PrimaryScreen.WorkingArea
$winW = [Math]::Min($defaultWidth, [Math]::Max(620, $workArea.Width - 20))
$winH = [Math]::Min($defaultHeight, [Math]::Max(360, $workArea.Height - 20))
$posX = $defaultLeft
$posY = $defaultTop
if ($posX + $winW -gt $workArea.Right + 16) { $posX = $workArea.Right - $winW }
if ($posY + $winH -gt $workArea.Bottom + 16) { $posY = $workArea.Bottom - $winH }
if ($posX -lt $workArea.Left) { $posX = $workArea.Left }
if ($posY -lt $workArea.Top) { $posY = $workArea.Top }

$form = [AgyNoFocusBoardForm]::new()
$form.Text = "OpenCode 任务进度看板"
$form.StartPosition = [System.Windows.Forms.FormStartPosition]::Manual
$form.MinimumSize = [System.Drawing.Size]::new(620, 360)
$form.Size = [System.Drawing.Size]::new($winW, $winH)
$form.Location = [System.Drawing.Point]::new($posX, $posY)
$form.BackColor = $colWindowBg
$form.ForeColor = $colTextMain
$form.ShowInTaskbar = $true
$form.TopMost = $false

# 顶部无缝全暗色自定义标签栏（自适应文字宽度不截断，彻底消除系统 TabControl 白底白边）
$tabBar = [System.Windows.Forms.FlowLayoutPanel]::new()
$tabBar.Dock = [System.Windows.Forms.DockStyle]::Top
$tabBar.Height = 48
$tabBar.BackColor = $colWindowBg
$tabBar.WrapContents = $false
$tabBar.AutoScroll = $false
$tabBar.Padding = [System.Windows.Forms.Padding]::new(8, 6, 8, 0)
$tabBar.Margin = [System.Windows.Forms.Padding]::new(0)

$tabBarBorder = [System.Windows.Forms.Panel]::new()
$tabBarBorder.Dock = [System.Windows.Forms.DockStyle]::Top
$tabBarBorder.Height = 1
$tabBarBorder.BackColor = $colDivider

$contentHost = [System.Windows.Forms.Panel]::new()
$contentHost.Dock = [System.Windows.Forms.DockStyle]::Fill
$contentHost.BackColor = $colPanelBg
$contentHost.Padding = [System.Windows.Forms.Padding]::new(0)

$form.Controls.Add($contentHost)
$form.Controls.Add($tabBarBorder)
$form.Controls.Add($tabBar)

$script:tabMap = [ordered]@{}
$script:selectedHash = ""
$script:everHadTab = $false
$script:guiStartAt = Get-Date
$script:allowProgrammaticClose = $false
$script:isMinimizedPrev = $false

function Select-BoardTab {
  param([string]$Hash)
  if ([string]::IsNullOrWhiteSpace($Hash) -or -not $script:tabMap.Contains($Hash)) { return }
  $script:selectedHash = $Hash
  foreach ($k in @($script:tabMap.Keys)) {
    $e = $script:tabMap[$k]
    $isSel = ($k -eq $Hash)
    $e.PagePanel.Visible = $isSel
    $e.TabBtn.BackColor = if ($isSel) { $colBarBg } else { $colWindowBg }
    $e.TabBtn.ForeColor = if ($isSel) { $colTextLight } else { $colTextDim }
    $e.TabBtn.Font = if ($isSel) { $tabFontBold } else { $tabFont }
    $e.TabAccent.BackColor = if ($isSel) { $colAccent } else { [System.Drawing.Color]::Transparent }
    if ($isSel) {
      $e.PagePanel.BringToFront()
      if ($form.WindowState -ne [System.Windows.Forms.FormWindowState]::Minimized) {
        $e.Box.SelectionStart = $e.Box.TextLength
        $e.Box.ScrollToCaret()
      }
    }
  }
}

function Add-BoardTab {
  param([pscustomobject]$RegInfo, [string]$RegFilePath)
  $hash = [string]$RegInfo.sessionHash
  if ([string]::IsNullOrWhiteSpace($hash) -or $script:tabMap.Contains($hash)) { return }

  $title = [string]$RegInfo.tabTitle
  if ([string]::IsNullOrWhiteSpace($title)) { $title = "任务 #$hash" }

  # 自适应标签按钮宽度，保证中文任务名完整显示不被截断
  $measured = [System.Windows.Forms.TextRenderer]::MeasureText($title, $tabFontBold)
  $btnW = [Math]::Max(160, [Math]::Min(440, $measured.Width + 36))

  $tabWrap = [System.Windows.Forms.Panel]::new()
  $tabWrap.Size = [System.Drawing.Size]::new($btnW, 42)
  $tabWrap.Margin = [System.Windows.Forms.Padding]::new(0, 0, 4, 0)
  $tabWrap.BackColor = $colWindowBg

  $btn = [System.Windows.Forms.Button]::new()
  $btn.Dock = [System.Windows.Forms.DockStyle]::Fill
  $btn.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
  $btn.FlatAppearance.BorderSize = 0
  $btn.FlatAppearance.MouseOverBackColor = $colTabHover
  $btn.FlatAppearance.MouseDownBackColor = $colBarBg
  $btn.UseMnemonic = $false
  $btn.Text = $title
  $btn.Font = $tabFont
  $btn.ForeColor = $colTextDim
  $btn.BackColor = $colWindowBg
  $btn.TextAlign = [System.Drawing.ContentAlignment]::MiddleCenter
  $btn.Cursor = [System.Windows.Forms.Cursors]::Hand
  $btn.Tag = $hash
  $btn.add_Click({
    param($sender, $e)
    Select-BoardTab -Hash ([string]$sender.Tag)
  })

  $accentLine = [System.Windows.Forms.Panel]::new()
  $accentLine.Dock = [System.Windows.Forms.DockStyle]::Bottom
  $accentLine.Height = 3
  $accentLine.BackColor = [System.Drawing.Color]::Transparent

  $tabWrap.Controls.Add($btn)
  $tabWrap.Controls.Add($accentLine)

  $pagePanel = [System.Windows.Forms.Panel]::new()
  $pagePanel.Dock = [System.Windows.Forms.DockStyle]::Fill
  $pagePanel.BackColor = $colPanelBg
  $pagePanel.Visible = $false

  $rtbWrap = [System.Windows.Forms.Panel]::new()
  $rtbWrap.Dock = [System.Windows.Forms.DockStyle]::Fill
  $rtbWrap.BackColor = $colPanelBg
  $rtbWrap.Padding = [System.Windows.Forms.Padding]::new(18, 14, 18, 8)

  $rtb = [System.Windows.Forms.RichTextBox]::new()
  $rtb.Dock = [System.Windows.Forms.DockStyle]::Fill
  $rtb.ReadOnly = $true
  $rtb.BorderStyle = [System.Windows.Forms.BorderStyle]::None
  $rtb.BackColor = $colPanelBg
  $rtb.ForeColor = $colTextMain
  $rtb.Font = $bodyFont
  $rtb.DetectUrls = $false
  $rtb.WordWrap = $true
  $rtb.ScrollBars = [System.Windows.Forms.RichTextBoxScrollBars]::Vertical
  $rtbWrap.Controls.Add($rtb)

  $statusLbl = [System.Windows.Forms.Label]::new()
  $statusLbl.Dock = [System.Windows.Forms.DockStyle]::Bottom
  $statusLbl.Height = 38
  $statusLbl.BackColor = $colBarBg
  $statusLbl.ForeColor = $colTextDim
  $statusLbl.Font = $statusFont
  $statusLbl.Padding = [System.Windows.Forms.Padding]::new(16, 0, 16, 0)
  $statusLbl.TextAlign = [System.Drawing.ContentAlignment]::MiddleLeft
  $statusLbl.Text = "⏳ 正在连接资源池并启动任务"

  $pagePanel.Controls.Add($rtbWrap)
  $pagePanel.Controls.Add($statusLbl)

  $tabBar.Controls.Add($tabWrap)
  $contentHost.Controls.Add($pagePanel)

  $script:everHadTab = $true
  $script:tabMap[$hash] = @{
    Hash           = $hash
    RegFile        = $RegFilePath
    TabWrap        = $tabWrap
    TabBtn         = $btn
    TabAccent      = $accentLine
    PagePanel      = $pagePanel
    Box            = $rtb
    StatusLabel    = $statusLbl
    BoardLogPath   = [string]$RegInfo.boardLogPath
    StatusFilePath = [string]$RegInfo.statusFilePath
    ActiveRunsDir  = [string]$RegInfo.activeRunsDir
    Offset         = [int64]0
    StartedAt      = Get-Date
    SawActivity    = $false
    IdleTicks      = 0
    CountdownStart = $null
    LastStatusSec  = -1
  }

  # 静默挂载新标签：仅当目前没有选中标签时选中它，绝不切走用户当前正在看的标签，也不激活或还原窗口
  if ([string]::IsNullOrWhiteSpace($script:selectedHash) -or -not $script:tabMap.Contains($script:selectedHash)) {
    Select-BoardTab -Hash $hash
  }
}

$form.add_Resize({
  try {
    $isMin = ($form.WindowState -eq [System.Windows.Forms.FormWindowState]::Minimized)
    if ($script:isMinimizedPrev -and -not $isMin) {
      if (-not [string]::IsNullOrWhiteSpace($script:selectedHash) -and $script:tabMap.Contains($script:selectedHash)) {
        $entry = $script:tabMap[$script:selectedHash]
        $entry.Box.SelectionStart = $entry.Box.TextLength
        $entry.Box.ScrollToCaret()
      }
    }
    $script:isMinimizedPrev = $isMin
  } catch {
    Write-GuiErrorLog -Context "Resize" -Err $_.Exception
  }
})

$form.add_FormClosing({
  param($sender, $e)
  if (-not $script:allowProgrammaticClose -and $e.CloseReason -eq [System.Windows.Forms.CloseReason]::UserClosing) {
    if ($script:tabMap.Count -gt 1) {
      $ans = [System.Windows.Forms.MessageBox]::Show(
        $form,
        ("当前仍有 {0} 个并行任务标签页正在显示。`n关闭看板窗口不会中断后台正在执行的任务。`n`n确定关闭全部标签吗？" -f $script:tabMap.Count),
        "关闭任务进度看板",
        [System.Windows.Forms.MessageBoxButtons]::YesNo,
        [System.Windows.Forms.MessageBoxIcon]::Question
      )
      if ($ans -ne [System.Windows.Forms.DialogResult]::Yes) {
        $e.Cancel = $true
        return
      }
    }
  }
})

$timer = [System.Windows.Forms.Timer]::new()
$timer.Interval = 250
$timer.add_Tick({
  try {
    # 1. 扫描新注册的并行标签
    if (Test-Path -LiteralPath $TabsRegDir) {
      foreach ($rf in (Get-ChildItem -LiteralPath $TabsRegDir -Filter "*.json" -File -ErrorAction SilentlyContinue)) {
        try {
          $rawJson = Read-SharedText -Path $rf.FullName -StartOffset 0
          if (-not [string]::IsNullOrWhiteSpace($rawJson.Text)) {
            $info = $rawJson.Text | ConvertFrom-Json
            if ($info -and $info.sessionHash) {
              Add-BoardTab -RegInfo $info -RegFilePath $rf.FullName
            }
          }
        } catch {}
      }
    }

    # 2. 更新每个标签的日志、单行状态条和自动关闭倒计时
    $isMinimized = ($form.WindowState -eq [System.Windows.Forms.FormWindowState]::Minimized)
    $toRemove = [System.Collections.Generic.List[string]]::new()
    $now = Get-Date

    foreach ($k in @($script:tabMap.Keys)) {
      $entry = $script:tabMap[$k]

      $delta = Read-SharedText -Path $entry.BoardLogPath -StartOffset $entry.Offset
      if ($delta.Reset) {
        $entry.Box.Clear()
        $entry.Offset = 0
        $entry.StartedAt = $now
        $entry.CountdownStart = $null
        $entry.IdleTicks = 0
      }
      if (-not [string]::IsNullOrEmpty($delta.Text)) {
        $entry.Offset = $delta.Offset
        $entry.SawActivity = $true
        $shouldScroll = (-not $isMinimized) -and ($script:selectedHash -eq $k)
        Append-StyledText -Box $entry.Box -Chunk $delta.Text -ShouldScroll $shouldScroll
      }

      $hasLive = Test-HasLiveRunsInDir -DirPath $entry.ActiveRunsDir
      if ($hasLive) {
        $entry.SawActivity = $true
        $entry.IdleTicks = 0
        $entry.CountdownStart = $null
        $elSec = [int]($now - $entry.StartedAt).TotalSeconds
        if ($elSec -ne $entry.LastStatusSec) {
          $entry.LastStatusSec = $elSec
          $sText = Read-FirstLineShared -Path $entry.StatusFilePath
          $dur = Format-Elapsed -Seconds $elSec
          $composed = ("⏳ {0} · 已用时 {1}" -f $sText, $dur)
          if ($composed.Length -gt 86) { $composed = $composed.Substring(0, 85) + "…" }
          $entry.StatusLabel.Text = $composed
        }
      } elseif ($entry.SawActivity) {
        $entry.IdleTicks = [int]$entry.IdleTicks + 1
        if ($entry.IdleTicks -ge 2) {
          if ($null -eq $entry.CountdownStart) {
            $entry.CountdownStart = $now
          }
          $passed = [int][math]::Floor(($now - $entry.CountdownStart).TotalSeconds)
          $remain = [Math]::Max(0, $CloseCountdownSeconds - $passed)
          if ($remain -le 0) {
            $toRemove.Add([string]$k)
          } else {
            $msg = ("⏳ 任务已结束，本标签页将在 {0} 秒后自动关闭..." -f $remain)
            if ($entry.StatusLabel.Text -ne $msg) {
              $entry.StatusLabel.Text = $msg
            }
          }
        }
      } else {
        $entry.IdleTicks = [int]$entry.IdleTicks + 1
        if ($entry.IdleTicks -ge 40) {
          $toRemove.Add([string]$k)
        }
      }
    }

    # 3. 移除已完成倒计时的旧标签（绝不改变窗口最小化或前后层级状态）
    $removedSelected = $false
    foreach ($rk in $toRemove) {
      $entry = $script:tabMap[$rk]
      if ($entry) {
        if ($script:selectedHash -eq $rk) { $removedSelected = $true }
        try { $tabBar.Controls.Remove($entry.TabWrap) } catch {}
        try { $contentHost.Controls.Remove($entry.PagePanel) } catch {}
        try { $entry.TabWrap.Dispose() } catch {}
        try { $entry.PagePanel.Dispose() } catch {}
        try { Remove-Item -LiteralPath $entry.RegFile -Force -ErrorAction SilentlyContinue } catch {}
        $script:tabMap.Remove($rk)
      }
    }

    if ($removedSelected -and $script:tabMap.Count -gt 0) {
      $firstKey = [string](@($script:tabMap.Keys)[0])
      Select-BoardTab -Hash $firstKey
    }

    # 4. 全部标签结束或空等超时，安静关闭退出
    if ($script:tabMap.Count -eq 0) {
      if ($script:everHadTab -or (($now - $script:guiStartAt).TotalSeconds -ge $EmptyGraceSeconds)) {
        $timer.Stop()
        $script:allowProgrammaticClose = $true
        $form.Close()
      }
    }
  } catch {
    Write-GuiErrorLog -Context "TimerTick" -Err $_.Exception
  }
})

$form.add_Shown({
  $timer.Start()
})

$form.add_FormClosed({
  try { $timer.Stop(); $timer.Dispose() } catch {}
  try { Remove-Item -LiteralPath $PidFilePath -Force -ErrorAction SilentlyContinue } catch {}
  try { $bodyFont.Dispose(); $bodyFontBold.Dispose(); $tabFont.Dispose(); $tabFontBold.Dispose(); $statusFont.Dispose() } catch {}
})

[System.Windows.Forms.Application]::Run($form)
[Environment]::Exit(0)

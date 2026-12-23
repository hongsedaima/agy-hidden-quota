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

if (-not (Test-Path -LiteralPath $BoardDir)) {
  New-Item -ItemType Directory -Force -Path $BoardDir | Out-Null
}
if ([string]::IsNullOrWhiteSpace($PidFilePath)) {
  $PidFilePath = Join-Path $BoardDir "board-gui.pid"
}
$TabsRegDir = Join-Path $BoardDir "tabs"
if (-not (Test-Path -LiteralPath $TabsRegDir)) {
  New-Item -ItemType Directory -Force -Path $TabsRegDir | Out-Null
}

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

$bodyFont = New-Object System.Drawing.Font("Microsoft YaHei UI", 10, [System.Drawing.FontStyle]::Regular)
$bodyFontBold = New-Object System.Drawing.Font("Microsoft YaHei UI", 10, [System.Drawing.FontStyle]::Bold)
$tabFont = New-Object System.Drawing.Font("Microsoft YaHei UI", 9.5, [System.Drawing.FontStyle]::Regular)
$tabFontBold = New-Object System.Drawing.Font("Microsoft YaHei UI", 9.5, [System.Drawing.FontStyle]::Bold)
$statusFont = New-Object System.Drawing.Font("Microsoft YaHei UI", 9.5, [System.Drawing.FontStyle]::Regular)

function Get-LineStyle {
  param([string]$Line)
  if ($Line -match "^─") { return @{ Color = $colDivider; Font = $bodyFont } }
  if ($Line -match "^(【任务】|【顺序】|【进展】)") { return @{ Color = $colAccent; Font = $bodyFontBold } }
  if ($Line -match "^(【资源】|【切换】)") { return @{ Color = $colWarn; Font = $bodyFont } }
  if ($Line -match "^【计划】") { return @{ Color = $colTextLight; Font = $bodyFontBold } }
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

$form = New-Object AgyNoFocusBoardForm
$form.Text = "OpenCode 任务进度看板"
$form.Size = New-Object System.Drawing.Size(860, 540)
$form.MinimumSize = New-Object System.Drawing.Size(620, 360)
$form.StartPosition = [System.Windows.Forms.FormStartPosition]::Manual
$workArea = [System.Windows.Forms.Screen]::PrimaryScreen.WorkingArea
$posX = [Math]::Max($workArea.Left + 24, $workArea.Right - 884)
$posY = [Math]::Max($workArea.Top + 24, $workArea.Bottom - 564)
$form.Location = New-Object System.Drawing.Point($posX, $posY)
$form.BackColor = $colWindowBg
$form.ForeColor = $colTextMain
$form.ShowInTaskbar = $true
$form.TopMost = $false

$tabControl = New-Object System.Windows.Forms.TabControl
$tabControl.Dock = [System.Windows.Forms.DockStyle]::Fill
$tabControl.DrawMode = [System.Windows.Forms.TabDrawMode]::OwnerDrawFixed
$tabControl.Padding = New-Object System.Drawing.Point(14, 7)
$tabControl.ItemSize = New-Object System.Drawing.Size(180, 34)
$tabControl.SizeMode = [System.Windows.Forms.TabSizeMode]::Normal

$tabControl.add_DrawItem({
  param($sender, $e)
  $g = $e.Graphics
  $idx = $e.Index
  if ($idx -lt 0 -or $idx -ge $sender.TabPages.Count) { return }
  $page = $sender.TabPages[$idx]
  $isSel = ($sender.SelectedIndex -eq $idx)
  $rect = $e.Bounds
  $bg = if ($isSel) { $colBarBg } else { $colWindowBg }
  $fg = if ($isSel) { $colTextLight } else { $colTextDim }
  $fnt = if ($isSel) { $tabFontBold } else { $tabFont }

  $brushBg = New-Object System.Drawing.SolidBrush($bg)
  $g.FillRectangle($brushBg, $rect)
  $brushBg.Dispose()

  if ($isSel) {
    $accentBrush = New-Object System.Drawing.SolidBrush($colAccent)
    $g.FillRectangle($accentBrush, $rect.Left, $rect.Bottom - 3, $rect.Width, 3)
    $accentBrush.Dispose()
  } else {
    $divPen = New-Object System.Drawing.Pen($colDivider, 1)
    $g.DrawLine($divPen, $rect.Right - 1, $rect.Top + 6, $rect.Right - 1, $rect.Bottom - 6)
    $divPen.Dispose()
  }

  $textRect = New-Object System.Drawing.Rectangle($rect.Left + 8, $rect.Top, [Math]::Max(20, $rect.Width - 16), $rect.Height - 2)
  [System.Windows.Forms.TextRenderer]::DrawText(
    $g,
    $page.Text,
    $fnt,
    $textRect,
    $fg,
    [System.Windows.Forms.TextFormatFlags]::HorizontalCenter -bor
    [System.Windows.Forms.TextFormatFlags]::VerticalCenter -bor
    [System.Windows.Forms.TextFormatFlags]::EndEllipsis -bor
    [System.Windows.Forms.TextFormatFlags]::SingleLine
  )
})

# Paint dark strip behind tab headers where no tab sits
$tabStripPad = New-Object System.Windows.Forms.Panel
$tabStripPad.Dock = [System.Windows.Forms.DockStyle]::Fill
$tabStripPad.BackColor = $colWindowBg
$tabStripPad.Controls.Add($tabControl)
$form.Controls.Add($tabStripPad)

$script:tabMap = [ordered]@{}
$script:everHadTab = $false
$script:guiStartAt = Get-Date
$script:allowProgrammaticClose = $false
$script:isMinimizedPrev = $false

function Add-BoardTab {
  param([pscustomobject]$RegInfo, [string]$RegFilePath)
  $hash = [string]$RegInfo.sessionHash
  if ([string]::IsNullOrWhiteSpace($hash) -or $script:tabMap.Contains($hash)) { return }

  $title = [string]$RegInfo.tabTitle
  if ([string]::IsNullOrWhiteSpace($title)) { $title = "任务 #$hash" }

  $page = New-Object System.Windows.Forms.TabPage
  $page.Text = $title
  $page.BackColor = $colPanelBg
  $page.ForeColor = $colTextMain
  $page.Padding = New-Object System.Windows.Forms.Padding(12, 10, 12, 4)

  $rtb = New-Object System.Windows.Forms.RichTextBox
  $rtb.Dock = [System.Windows.Forms.DockStyle]::Fill
  $rtb.ReadOnly = $true
  $rtb.BorderStyle = [System.Windows.Forms.BorderStyle]::None
  $rtb.BackColor = $colPanelBg
  $rtb.ForeColor = $colTextMain
  $rtb.Font = $bodyFont
  $rtb.DetectUrls = $false
  $rtb.WordWrap = $true
  $rtb.ScrollBars = [System.Windows.Forms.RichTextBoxScrollBars]::Vertical

  $statusLbl = New-Object System.Windows.Forms.Label
  $statusLbl.Dock = [System.Windows.Forms.DockStyle]::Bottom
  $statusLbl.Height = 32
  $statusLbl.BackColor = $colBarBg
  $statusLbl.ForeColor = $colTextDim
  $statusLbl.Font = $statusFont
  $statusLbl.Padding = New-Object System.Windows.Forms.Padding(12, 0, 12, 0)
  $statusLbl.TextAlign = [System.Drawing.ContentAlignment]::MiddleLeft
  $statusLbl.Text = "⏳ 正在连接资源池并启动任务"

  $page.Controls.Add($rtb)
  $page.Controls.Add($statusLbl)

  $hadTabsBefore = ($tabControl.TabPages.Count -gt 0)
  $prevSelected = $tabControl.SelectedIndex
  # 静默挂载新标签：若已有选中标签，绝不切走用户当前正在看的标签，也不激活或还原窗口
  $tabControl.TabPages.Add($page)
  if ($hadTabsBefore -and $prevSelected -ge 0 -and $prevSelected -lt $tabControl.TabPages.Count) {
    $tabControl.SelectedIndex = $prevSelected
  }

  $script:everHadTab = $true
  $script:tabMap[$hash] = @{
    Hash           = $hash
    RegFile        = $RegFilePath
    Page           = $page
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
}

$form.add_Resize({
  $isMin = ($form.WindowState -eq [System.Windows.Forms.FormWindowState]::Minimized)
  if ($script:isMinimizedPrev -and -not $isMin) {
    $sel = $tabControl.SelectedTab
    if ($sel) {
      foreach ($k in $script:tabMap.Keys) {
        $entry = $script:tabMap[$k]
        if ($entry.Page -eq $sel) {
          $entry.Box.SelectionStart = $entry.Box.TextLength
          $entry.Box.ScrollToCaret()
          break
        }
      }
    }
  }
  $script:isMinimizedPrev = $isMin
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

$timer = New-Object System.Windows.Forms.Timer
$timer.Interval = 250
$timer.add_Tick({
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
  $toRemove = @()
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
      $shouldScroll = (-not $isMinimized) -and ($tabControl.SelectedTab -eq $entry.Page)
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
      $entry.IdleTicks++
      if ($entry.IdleTicks -ge 2) {
        if ($null -eq $entry.CountdownStart) {
          $entry.CountdownStart = $now
        }
        $passed = [int][math]::Floor(($now - $entry.CountdownStart).TotalSeconds)
        $remain = [Math]::Max(0, $CloseCountdownSeconds - $passed)
        if ($remain -le 0) {
          $toRemove += $k
        } else {
          $msg = ("⏳ 任务已结束，本标签页将在 {0} 秒后自动关闭..." -f $remain)
          if ($entry.StatusLabel.Text -ne $msg) {
            $entry.StatusLabel.Text = $msg
          }
        }
      }
    } else {
      $entry.IdleTicks++
      if ($entry.IdleTicks -ge 40) {
        $toRemove += $k
      }
    }
  }

  # 3. 移除已完成倒计时的旧标签（绝不改变窗口最小化或前后层级状态）
  foreach ($rk in $toRemove) {
    $entry = $script:tabMap[$rk]
    if ($entry) {
      try { $tabControl.TabPages.Remove($entry.Page) } catch {}
      try { $entry.Page.Dispose() } catch {}
      try { Remove-Item -LiteralPath $entry.RegFile -Force -ErrorAction SilentlyContinue } catch {}
      $script:tabMap.Remove($rk)
    }
  }

  # 4. 全部标签结束或空等超时，安静关闭退出
  if ($script:tabMap.Count -eq 0) {
    if ($script:everHadTab -or (($now - $script:guiStartAt).TotalSeconds -ge $EmptyGraceSeconds)) {
      $timer.Stop()
      $script:allowProgrammaticClose = $true
      $form.Close()
    }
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

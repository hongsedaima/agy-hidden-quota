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

  [Alias("ModelVariant")]
  [string]$Model = "",

  [string]$ApiFallbackModel = "",

  [switch]$EnableApiFallback,

  [double]$Rolling30dUsdCap = 0,

  [string]$SessionTag = "",

  [string]$SessionKey = "",

  [int]$TimeoutSeconds = 900,

  [string]$BoardDirOverride = "",

  [string]$PolicyFileOverride = "",

  [int]$SelfTestMockSleepMs = 0,

  [switch]$AllowGuiWithBoardOverride,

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

function Resolve-ModelVariant {
  param([string]$RawModel)
  if ([string]::IsNullOrWhiteSpace($RawModel)) { return "" }
  $trimmed = $RawModel.Trim()
  if ($trimmed -match '^[^/]+/(.+)$') {
    return $Matches[1].Trim()
  }
  return $trimmed
}

function Get-PoolPlainLabel {
  param([string]$FullModel)
  if ($FullModel.StartsWith("google-ai-plan/")) { return "Ultra 免Key直连池" }
  if ($FullModel.StartsWith("google/")) { return "API Key 赠金池" }
  return "外部资源池"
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
$ProgressLogPath = Join-Path $RunSandboxDir "progress.log"
$TechOutPath = Join-Path $RunSandboxDir "tech-stdout.log"
$TechErrPath = Join-Path $RunSandboxDir "tech-stderr.log"
$runnerBat = Join-Path $RunSandboxDir "run.cmd"

$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$ViewerScript = Join-Path $ScriptDir "opencode_board_viewer.ps1"
$GuiViewerScript = Join-Path $ScriptDir "opencode_board_gui.ps1"
$BoardDir = if (-not [string]::IsNullOrWhiteSpace($BoardDirOverride)) {
  $BoardDirOverride
} else {
  Join-Path $env:LOCALAPPDATA "opencode-visible-board"
}
New-Item -ItemType Directory -Force -Path $BoardDir | Out-Null

$ActiveRunsDir = Join-Path $BoardDir "active-runs"
New-Item -ItemType Directory -Force -Path $ActiveRunsDir | Out-Null
$TabsRegDir = Join-Path $BoardDir "tabs"
New-Item -ItemType Directory -Force -Path $TabsRegDir | Out-Null
$GuiPidFile = Join-Path $BoardDir "board-gui.pid"
$ActiveRunFile = Join-Path $ActiveRunsDir "$RunId.json"
$CooldownFile = Join-Path $BoardDir "plan-quota-cooldown.json"
$ApiCooldownFile = Join-Path $BoardDir "api-quota-cooldown.json"
$AuthAlertCooldownFile = Join-Path $BoardDir "auth-alert-cooldown.json"

# 默认每路并行子任务各自独立标签页（同共享窗口 -w agy-quota-board）；仅在显式传入 -SessionKey 时合并标签
$RawSessionIdentity = if (-not [string]::IsNullOrWhiteSpace($SessionKey)) {
  $SessionKey.Trim()
} else {
  "run|$RunId"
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

$CleanOrderShort = ConvertTo-PlainBoardText ($OrderLabel -replace '\s*/\s*共\s*\d+\s*步', '')
$CleanOrderShort = ($CleanOrderShort -replace '\s+', '').Trim()
if ($CleanOrderShort.Length -gt 12) {
  $CleanOrderShort = $CleanOrderShort.Substring(0, 12)
}

if (-not [string]::IsNullOrWhiteSpace($CleanOrderShort)) {
  $candidateWithTag = if (-not [string]::IsNullOrWhiteSpace($CleanTag)) {
    "{0}·{1}·{2}" -f $ProjectName, $CleanTag, $CleanOrderShort
  } else { "" }
  if (-not [string]::IsNullOrWhiteSpace($candidateWithTag) -and $candidateWithTag.Length -le 24) {
    $SessionTabTitle = $candidateWithTag
  } else {
    $SessionTabTitle = "{0}·{1}" -f $ProjectName, $CleanOrderShort
  }
} elseif (-not [string]::IsNullOrWhiteSpace($CleanTag)) {
  $SessionTabTitle = "{0}·{1} #{2}" -f $ProjectName, $CleanTag, $rand4
} else {
  $SessionTabTitle = "{0} #{1}" -f $ProjectName, $rand4
}
if ($SessionTabTitle.Length -gt 26) {
  $SessionTabTitle = $SessionTabTitle.Substring(0, 25) + "…"
}

$SessionDir = Join-Path (Join-Path $BoardDir "sessions") $SessionHash
$SessionActiveDir = Join-Path $SessionDir "active"
New-Item -ItemType Directory -Force -Path $SessionActiveDir | Out-Null
$SessionActiveRunFile = Join-Path $SessionActiveDir "$RunId.json"
$BoardLog = Join-Path $SessionDir "board.log"
$StatusFile = Join-Path $SessionDir "status.txt"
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
  try {
    [System.IO.File]::WriteAllText($tmpPath, $Content, [System.Text.UTF8Encoding]::new($false))
    for ($attempt = 1; $attempt -le 3; $attempt++) {
      try {
        [System.IO.File]::Move($tmpPath, $TargetPath, $true)
        break
      } catch {
        if ($attempt -ge 3) { throw }
        Start-Sleep -Milliseconds 50
      }
    }
  } finally {
    if (Test-Path -LiteralPath $tmpPath) {
      Remove-Item -LiteralPath $tmpPath -Force -ErrorAction SilentlyContinue
    }
  }
}

Add-Type -TypeDefinition @"
using System;
using System.IO;
using System.Text;
using System.Diagnostics;
using System.Runtime.InteropServices;

public static class AgyNoWindowProc {
  private const uint CREATE_NO_WINDOW = 0x08000000;
  private const uint CREATE_BREAKAWAY_FROM_JOB = 0x01000000;
  private const uint DETACHED_PROCESS = 0x00000008;

  [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
  private struct STARTUPINFO {
    public int cb;
    public string lpReserved;
    public string lpDesktop;
    public string lpTitle;
    public int dwX;
    public int dwY;
    public int dwXSize;
    public int dwYSize;
    public int dwXCountChars;
    public int dwYCountChars;
    public int dwFillAttribute;
    public int dwFlags;
    public short wShowWindow;
    public short cbReserved2;
    public IntPtr lpReserved2;
    public IntPtr hStdInput;
    public IntPtr hStdOutput;
    public IntPtr hStdError;
  }

  [StructLayout(LayoutKind.Sequential)]
  private struct PROCESS_INFORMATION {
    public IntPtr hProcess;
    public IntPtr hThread;
    public int dwProcessId;
    public int dwThreadId;
  }

  [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
  private static extern bool CreateProcessW(
    string lpApplicationName,
    StringBuilder lpCommandLine,
    IntPtr lpProcessAttributes,
    IntPtr lpThreadAttributes,
    bool bInheritHandles,
    uint dwCreationFlags,
    IntPtr lpEnvironment,
    string lpCurrentDirectory,
    ref STARTUPINFO lpStartupInfo,
    out PROCESS_INFORMATION lpProcessInformation
  );

  [DllImport("kernel32.dll", SetLastError = true)]
  private static extern bool CloseHandle(IntPtr hObject);

  public static bool StartDetachedNoWindow(string commandLine) {
    uint[] flagSets = new uint[] {
      CREATE_NO_WINDOW | CREATE_BREAKAWAY_FROM_JOB,
      CREATE_NO_WINDOW
    };
    foreach (uint flags in flagSets) {
      STARTUPINFO si = new STARTUPINFO();
      si.cb = Marshal.SizeOf(typeof(STARTUPINFO));
      PROCESS_INFORMATION pi;
      StringBuilder cmd = new StringBuilder(commandLine);
      if (CreateProcessW(null, cmd, IntPtr.Zero, IntPtr.Zero, false, flags, IntPtr.Zero, null, ref si, out pi)) {
        CloseHandle(pi.hThread);
        CloseHandle(pi.hProcess);
        return true;
      }
    }
    return false;
  }
}

public sealed class AgyRedirectedRunner : IDisposable {
  public Process Proc { get; private set; }
  private readonly FileStream _outFs;
  private readonly FileStream _errFs;
  private readonly StreamWriter _outWriter;
  private readonly StreamWriter _errWriter;
  private readonly object _outLock = new object();
  private readonly object _errLock = new object();

  public AgyRedirectedRunner(string fileName, string[] args, string workingDir, string outPath, string errPath, string proxyUrl) {
    var utf8 = new UTF8Encoding(false);
    _outFs = new FileStream(outPath, FileMode.Create, FileAccess.Write, FileShare.ReadWrite);
    _errFs = new FileStream(errPath, FileMode.Create, FileAccess.Write, FileShare.ReadWrite);
    _outWriter = new StreamWriter(_outFs, utf8) { AutoFlush = true };
    _errWriter = new StreamWriter(_errFs, utf8) { AutoFlush = true };

    var psi = new ProcessStartInfo();
    psi.FileName = fileName;
    psi.WorkingDirectory = workingDir;
    psi.UseShellExecute = false;
    psi.CreateNoWindow = true;
    psi.RedirectStandardInput = true;
    psi.RedirectStandardOutput = true;
    psi.RedirectStandardError = true;
    psi.StandardOutputEncoding = utf8;
    psi.StandardErrorEncoding = utf8;
    foreach (var a in args) {
      psi.ArgumentList.Add(a);
    }
    if (!string.IsNullOrEmpty(proxyUrl)) {
      psi.Environment["HTTP_PROXY"] = proxyUrl;
      psi.Environment["HTTPS_PROXY"] = proxyUrl;
      psi.Environment["http_proxy"] = proxyUrl;
      psi.Environment["https_proxy"] = proxyUrl;
    }

    Proc = new Process();
    Proc.StartInfo = psi;
    Proc.OutputDataReceived += (s, e) => {
      if (e.Data == null) return;
      lock (_outLock) {
        try { _outWriter.WriteLine(e.Data); } catch {}
      }
    };
    Proc.ErrorDataReceived += (s, e) => {
      if (e.Data == null) return;
      lock (_errLock) {
        try { _errWriter.WriteLine(e.Data); } catch {}
      }
    };
    Proc.Start();
    try { Proc.StandardInput.Close(); } catch {}
    Proc.BeginOutputReadLine();
    Proc.BeginErrorReadLine();
  }

  public void WaitFlush() {
    try { Proc.WaitForExit(); } catch {}
    lock (_outLock) { try { _outWriter.Flush(); } catch {} }
    lock (_errLock) { try { _errWriter.Flush(); } catch {} }
  }

  public void Dispose() {
    try { _outWriter.Dispose(); } catch {}
    try { _errWriter.Dispose(); } catch {}
    try { _outFs.Dispose(); } catch {}
    try { _errFs.Dispose(); } catch {}
    try { Proc.Dispose(); } catch {}
  }
}
"@

function Resolve-OpenCodeExePath {
  $cmd = Get-Command opencode -ErrorAction SilentlyContinue
  if ($cmd -and $cmd.Source) {
    if ($cmd.Source.EndsWith(".exe", [System.StringComparison]::OrdinalIgnoreCase) -and (Test-Path -LiteralPath $cmd.Source)) {
      return $cmd.Source
    }
    $baseDir = Split-Path -Parent $cmd.Source
    $candidate = Join-Path $baseDir "node_modules\@opencode\cli\bin\opencode.exe"
    if (Test-Path -LiteralPath $candidate) { return $candidate }
  }
  $npmCandidate = Join-Path $env:APPDATA "npm\node_modules\@opencode\cli\bin\opencode.exe"
  if (Test-Path -LiteralPath $npmCandidate) { return $npmCandidate }
  return ""
}

function Start-JobSafeDetachedProcess {
  param([string]$CommandLine, [int]$ShowWindow = 0)
  if ($ShowWindow -eq 0) {
    try {
      if ([AgyNoWindowProc]::StartDetachedNoWindow($CommandLine)) { return $true }
    } catch {}
  }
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
  # 45 分钟内去重打开一次交互式 PowerShell 重登标签页，方便用户直接复制/粘贴/回车执行重登命令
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

  $reloginScript = Join-Path $ScriptDir "relogin_prompt.ps1"
  $wtCmd = Get-Command wt.exe -ErrorAction SilentlyContinue
  $launched = $false
  if ($wtCmd -and $wtCmd.Source -and (Test-Path -LiteralPath $wtCmd.Source) -and (Test-Path -LiteralPath $reloginScript)) {
    $wtLine = "`"$($wtCmd.Source)`" new-tab --suppressApplicationTitle --title `"📌 OpenCode 请重新登录`" `"$PwshExe`" -NoExit -NoProfile -ExecutionPolicy Bypass -File `"$reloginScript`""
    $launched = Start-JobSafeDetachedProcess -CommandLine $wtLine -ShowWindow 1
  }
  if (-not $launched -and (Test-Path -LiteralPath $reloginScript)) {
    $psLine = "`"$PwshExe`" -NoExit -NoProfile -ExecutionPolicy Bypass -File `"$reloginScript`""
    [void](Start-JobSafeDetachedProcess -CommandLine $psLine -ShowWindow 1)
  }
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
  if (-not [string]::IsNullOrWhiteSpace($BoardDirOverride) -and -not $AllowGuiWithBoardOverride) { return }
  Invoke-WithBoardMutex {
    $tabRegFile = Join-Path $TabsRegDir "$SessionHash.json"
    if (-not (Test-Path -LiteralPath $BoardLog)) {
      Write-Utf8Atomic -TargetPath $BoardLog -Content ""
    }
    if (-not (Test-Path -LiteralPath $StatusFile)) {
      Write-Utf8Atomic -TargetPath $StatusFile -Content "正在连接资源池并启动任务"
    }

    # 优先使用轻量原生暗色多标签看板小窗（ShowWithoutActivation + 静默增删标签）：
    # 无论小窗是首次启动、已最小化还是位于其他窗口下方，新增或关闭任何标签页均 100% 保持当前状态不跳出、不抢焦点
    if (Test-Path -LiteralPath $GuiViewerScript) {
      $regPayload = (@{
        sessionHash    = $SessionHash
        tabTitle       = $SessionTabTitle
        boardLogPath   = $BoardLog
        statusFilePath = $StatusFile
        activeRunsDir  = $SessionActiveDir
        createdAt      = (Get-Date -Format "o")
      } | ConvertTo-Json -Compress)
      Write-Utf8Atomic -TargetPath $tabRegFile -Content $regPayload

      if (-not (Test-BoardViewerPidAlive -TargetPidFile $GuiPidFile)) {
        $guiCmd = "`"$PwshExe`" -NoProfile -STA -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$GuiViewerScript`" -BoardDir `"$BoardDir`" -PidFilePath `"$GuiPidFile`""
        $guiLaunched = Start-JobSafeDetachedProcess -CommandLine $guiCmd -ShowWindow 0
        if ($guiLaunched) {
          for ($i = 0; $i -lt 15; $i++) {
            Start-Sleep -Milliseconds 200
            if (Test-BoardViewerPidAlive -TargetPidFile $GuiPidFile) { break }
          }
          return
        }
      } else {
        # 小窗已在运行：绝不拉新进程、绝不调用 Activate/wt.exe，仅靠上方写入的标签注册文件静默挂载
        return
      }
    }

    # 兜底：原生小窗脚本缺失或拉起失败时，回退到 Windows Terminal + pwsh 查看器
    if (-not (Test-BoardViewerPidAlive -TargetPidFile $BoardPidFile)) {
      Write-Utf8Atomic -TargetPath $BoardLog -Content ""
      Write-Utf8Atomic -TargetPath $StatusFile -Content "正在连接资源池并启动任务"
      $subtitle = "独立任务标签页 · 实时关键进展 · 完成后 5 秒自动关闭"
      $wtCmd = Get-Command wt.exe -ErrorAction SilentlyContinue
      $launched = $false
      if ($wtCmd -and $wtCmd.Source -and (Test-Path -LiteralPath $wtCmd.Source)) {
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
        $wtLine = "`"$($wtCmd.Source)`" -w agy-quota-board new-tab$profileArg --suppressApplicationTitle --title `"$SessionTabTitle`" `"$PwshExe`" -NoProfile -ExecutionPolicy Bypass -File `"$ViewerScript`" -BoardLogPath `"$BoardLog`" -PidFilePath `"$BoardPidFile`" -ActiveRunsDir `"$SessionActiveDir`" -StatusFilePath `"$StatusFile`" -TabTitle `"$SessionTabTitle`" -HeaderSubtitle `"$subtitle`""
        $launched = Start-JobSafeDetachedProcess -CommandLine $wtLine -ShowWindow 1
      }
      if (-not $launched) {
        $cmd = "`"$PwshExe`" -NoProfile -ExecutionPolicy Bypass -File `"$ViewerScript`" -BoardLogPath `"$BoardLog`" -PidFilePath `"$BoardPidFile`" -ActiveRunsDir `"$SessionActiveDir`" -StatusFilePath `"$StatusFile`" -TabTitle `"$SessionTabTitle`" -HeaderSubtitle `"$subtitle`""
        $launched = Start-JobSafeDetachedProcess -CommandLine $cmd -ShowWindow 4
      }
      for ($i = 0; $i -lt 15; $i++) {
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

  # 若用户在网页控制台直接粘贴绑定了 API Key，则自动注入当前进程 GEMINI_API_KEY 供所有第三方工具使用
  $LocalApiKeyFile = Join-Path $HOME ".config\agy-hidden-quota\api-key.json"
  if ([string]::IsNullOrWhiteSpace($env:GEMINI_API_KEY) -and (Test-Path -LiteralPath $LocalApiKeyFile)) {
    try {
      $kObj = (Get-Content -LiteralPath $LocalApiKeyFile -Raw -Encoding UTF8) | ConvertFrom-Json
      if ($kObj -and -not [string]::IsNullOrWhiteSpace($kObj.apiKey)) {
        $env:GEMINI_API_KEY = ([string]$kObj.apiKey).Trim()
      }
    } catch {}
  }

  # 选模型与资源池彻底解耦：
  # - 模型型号完全听从主控会话传入的 -Model（剥离可选 provider/ 前缀），未传时才读策略默认型号；
  # - 资源池顺位与防扣费开关永远严格遵守 routing-policy.json，绝不因为传了 -Model 而绕过全局额度策略。
  $RequestedVariant = Resolve-ModelVariant $Model
  $EffectiveVariant = if (-not [string]::IsNullOrWhiteSpace($RequestedVariant)) { $RequestedVariant } else { "gemini-4-neon#high" }
  $OrderedExternalModels = New-Object System.Collections.Generic.List[string]

  if (Test-Path -LiteralPath $PolicyPath) {
    try {
      $pol = (Get-Content -LiteralPath $PolicyPath -Raw -Encoding UTF8) | ConvertFrom-Json
      if ([string]::IsNullOrWhiteSpace($RequestedVariant) -and $pol -and -not [string]::IsNullOrWhiteSpace($pol.modelVariant)) {
        $EffectiveVariant = Resolve-ModelVariant ([string]$pol.modelVariant)
      }
      if ($pol -and $pol.pools) {
        foreach ($p in $pol.pools) {
          $pidName = ([string]$p.id).Trim()
          if ($pidName -eq "agy_native") { break }
          if ([bool]$p.enabled) {
            if ($pidName -eq "ultra_plan") {
              $OrderedExternalModels.Add("google-ai-plan/$EffectiveVariant")
            } elseif ($pidName -eq "api_key") {
              $OrderedExternalModels.Add("google/$EffectiveVariant")
            }
          }
        }
      }
      $notices += ("[MODEL_SELECTED={0}]" -f $EffectiveVariant)
      $notices += ("[POLICY_LOADED={0} (pools={1})]" -f $PolicyPath, ($OrderedExternalModels -join " -> "))
    } catch {
      # 策略文件损坏时 fail-closed：仅允许 Ultra 免 Key 直连池，绝不默认放行 API Key 池
      $OrderedExternalModels.Add("google-ai-plan/$EffectiveVariant")
      $notices += ("[MODEL_SELECTED={0}]" -f $EffectiveVariant)
      $notices += "[POLICY_PARSE_ERROR_SAFE_DEFAULT=ultra_plan_only]"
    }
  } else {
    # 策略文件不存在时默认仅启用 Ultra 池，绝不默认开启 API Key 池防误扣费
    $OrderedExternalModels.Add("google-ai-plan/$EffectiveVariant")
    if ($EnableApiFallback) {
      $fallbackVariant = if (-not [string]::IsNullOrWhiteSpace($ApiFallbackModel)) { Resolve-ModelVariant $ApiFallbackModel } else { $EffectiveVariant }
      $OrderedExternalModels.Add("google/$fallbackVariant")
    }
    $notices += ("[MODEL_SELECTED={0}]" -f $EffectiveVariant)
    $notices += ("[POLICY_MISSING_SAFE_DEFAULT=(pools={0})]" -f ($OrderedExternalModels -join " -> "))
  }

  if ($OrderedExternalModels.Count -eq 0) {
    Restore-BriefForFallback
    foreach ($n in $notices) { Write-Output $n }
    Write-Output ("[RUN_ID={0}] [API_QUOTA_EXHAUSTED_FALLBACK_TO_AGY] [POLICY_AGY_FIRST_OR_EXTERNAL_OFF] Routing policy places AGY native quota ahead of all enabled external pools. ACTION REQUIRED: Immediately execute this task using Antigravity's own plan (Model: 'inherit' or primary session) WITHOUT asking the user." -f $RunId)
    exit 42
  }

  $initialParallel = Register-ActiveRun
  Ensure-VisibleBoardWindow
  $initialParallelHint = if ($initialParallel -gt 1) { " · 当前 $initialParallel 路并行" } else { "" }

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
  $firstPoolLabel = Get-PoolPlainLabel $OrderedExternalModels[0]
  Write-Utf8Atomic -TargetPath $StatusFile -Content ("正在接通{0}{1}" -f $firstPoolLabel, $initialParallelHint)
  Add-BoardLine -Lines (@(
    "────────────────────────────────────────────────────────────────────",
    ("【任务】 {0} · {1}（{2} 启动{3}）" -f $safeOrder, $safeStage, $startTs.ToString("HH:mm"), $initialParallelHint),
    ("【资源】 {0} · {1}" -f $firstPoolLabel, $EffectiveVariant),
    "【计划】"
  ) + $stepItems + @("【进展】"))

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

  $promptMsg = "Read $RunSandboxRelSlash/brief.md in the current directory and complete every task and verification specified in it. Edit and save files incrementally as you go rather than reading dozens of files upfront before writing edits. While working, whenever you reach a meaningful milestone in the plan (finishing a check, starting/completing a module edit, or running tests), append 1 short plain Simplified Chinese line (at most 32 Chinese characters, NO file paths/names/identifiers/CLI flags) to $RunSandboxRelSlash/progress.log. IMPORTANT: Before exiting, write 1 to 2 ultra-concise plain Simplified Chinese sentences (at most 80 Chinese characters) into $RunSandboxRelSlash/plain-result.txt stating ONLY the final functional or audit outcome in everyday words — STRICTLY NO file paths, NO file names, NO function/variable/table names, NO CLI commands/flags, NO commit hashes, and NO technical jargon. Output detailed technical logs to stdout only."

  $hardHaltRegex = "reached your monthly Google AI Ultra allowance|exceeded its monthly spending cap|temporarily rate-limited to prevent exceeding its monthly spending cap|exceeded your current quota|provider\.quota|credit balance|API_KEY_INVALID|invalid_grant|invalid_dpop_proof|sign-in expired"

  $script:lastMilestoneText = ""
  $script:lastExplicitProgressAt = [DateTime]::MinValue
  $script:lastAutoPhase = ""
  $script:autoActionCount = 0
  $script:progressOffset = 0
  $script:stdoutOffset = 0
  $script:seenProgressLines = [System.Collections.Generic.HashSet[string]]::new()

  function Update-LiveStatusFile {
    param([string]$Message)
    if ([string]::IsNullOrWhiteSpace($Message)) { return }
    $pHint = Get-ParallelHint
    $line = ("{0}{1}" -f $Message.Trim(), $pHint)
    try { Write-Utf8Atomic -TargetPath $StatusFile -Content $line } catch {}
  }

  function Push-BoardMilestone {
    param([string]$Text)
    $clean = ConvertTo-PlainBoardText ($Text -replace '[\r\n]+', ' ')
    if ([string]::IsNullOrWhiteSpace($clean)) { return }
    if ($clean.Length -gt 48) { $clean = $clean.Substring(0, 47) + "…" }
    if ($clean -eq $script:lastMilestoneText) {
      Update-LiveStatusFile -Message $clean
      return
    }
    $script:lastMilestoneText = $clean
    $stamp = (Get-Date).ToString("HH:mm:ss")
    Add-BoardLine -Lines @(("  • [{0}] {1}" -f $stamp, $clean))
    Update-LiveStatusFile -Message $clean
  }

  function Invoke-OpenCodeOnce {
    param([string]$TargetModel)
    Remove-Item -Force -ErrorAction SilentlyContinue $PlainResultPath, $ProgressLogPath, $TechOutPath, $TechErrPath
    $script:timedOut = $false
    $script:lastAutoPhase = ""
    $script:autoActionCount = 0
    $script:progressOffset = 0
    $script:stdoutOffset = 0
    $script:seenProgressLines.Clear()

    function Sync-ProgressAndPhase {
      # 主轨道：读取 OpenCode 主动写入的纯白话关键进展里程碑（使用 script 作用域游标 + 行去重，杜绝重复刷屏）
      if (Test-Path -LiteralPath $ProgressLogPath) {
        $pRaw = Read-FileSharedText -Path $ProgressLogPath
        if ($pRaw.Length -gt $script:progressOffset) {
          $pDelta = $pRaw.Substring($script:progressOffset)
          $script:progressOffset = $pRaw.Length
          foreach ($pline in ($pDelta -split "\r?\n")) {
            $pt = $pline.Trim()
            if (-not [string]::IsNullOrWhiteSpace($pt) -and $script:seenProgressLines.Add($pt)) {
              $script:lastExplicitProgressAt = Get-Date
              Push-BoardMilestone -Text $pt
            }
          }
        }
      }

      # 兜底轨道：从 stdout 增量识别高层阶段切换，绝不输出技术词或路径，也不刷屏重复状态
      if ($SelfTestMockSleepMs -le 0 -and (Test-Path -LiteralPath $TechOutPath)) {
        $sRaw = Read-FileSharedText -Path $TechOutPath
        if ($sRaw.Length -gt $script:stdoutOffset) {
          $sDelta = $sRaw.Substring($script:stdoutOffset)
          $script:stdoutOffset = $sRaw.Length
          $plainDelta = $sDelta -replace '\x1B\[[0-9;?]*[ -/]*[@-~]', ''
          foreach ($sline in ($plainDelta -split "\r?\n")) {
            $st = $sline.Trim()
            if ([string]::IsNullOrWhiteSpace($st)) { continue }
            $phase = ""
            $label = ""
            if ($st -match '^>\s+\S+\s+·\s+\S+') {
              $phase = "started"
              $label = "已接通模型，开始执行任务"
            } elseif ($st -match '(?i)retrying\s*\(attempt') {
              $phase = "retrying"
              $label = "网络波动，正在自动重试"
            } elseif ($st -match '(?i)\b(edit|write|patch|apply_edits)\b') {
              $script:autoActionCount++
              $phase = "editing"
              $label = "正在修改并保存内容"
            } elseif ($st -match '(?i)\b(bash|shell|powershell|pwsh|run_command|test|pytest|vitest)\b') {
              $script:autoActionCount++
              $phase = "testing"
              $label = "正在执行校验与测试"
            } elseif ($st -match '(?i)\b(read|glob|grep|search|list|find)\b') {
              $script:autoActionCount++
              $phase = "reading"
              $label = "正在查阅相关资料与现状"
            }
            if (-not [string]::IsNullOrWhiteSpace($phase)) {
              $explicitFresh = (((Get-Date) - $script:lastExplicitProgressAt).TotalSeconds -lt 8)
              if ($phase -ne $script:lastAutoPhase -and -not $explicitFresh) {
                $script:lastAutoPhase = $phase
                Push-BoardMilestone -Text $label
              } elseif (-not $explicitFresh) {
                if ($script:autoActionCount -gt 1) {
                  Update-LiveStatusFile -Message ("{0}（已执行 {1} 项）" -f $label, $script:autoActionCount)
                } else {
                  Update-LiveStatusFile -Message $label
                }
              }
            }
          }
        }
      }
    }

    if ($SelfTestMockSleepMs -gt 0) {
      $thirdSleep = [math]::Max(150, [int][math]::Floor($SelfTestMockSleepMs / 3))
      $mockScript = "Start-Sleep -Milliseconds $thirdSleep; Add-Content -LiteralPath '$RunSandboxRel\progress.log' -Value '进展一' -Encoding UTF8; Start-Sleep -Milliseconds $thirdSleep; Add-Content -LiteralPath '$RunSandboxRel\progress.log' -Value '进展二' -Encoding UTF8; Start-Sleep -Milliseconds $thirdSleep; `$first=(Get-Content -LiteralPath '$RunSandboxRel\brief.md' -TotalCount 1 -Encoding UTF8); Set-Content -LiteralPath '$RunSandboxRel\plain-result.txt' -Value ('并发压测通过：' + `$first) -Encoding UTF8; Write-Output ('MOCK_OK:' + `$first + '|MODEL=$TargetModel|SANDBOX=' + '$RunSandboxRel')"
      $targetExe = $PwshExe
      $targetArgs = [string[]]@("-NoProfile", "-Command", $mockScript)
    } else {
      $ocExe = Resolve-OpenCodeExePath
      if (-not [string]::IsNullOrWhiteSpace($ocExe)) {
        $targetExe = $ocExe
        $targetArgs = [string[]]@("run", "--standalone", "--auto", "--archived", "--model", $TargetModel, $promptMsg)
      } else {
        $targetExe = $PwshExe
        $targetArgs = [string[]]@("-NoProfile", "-Command", "opencode run --standalone --auto --archived --model '$TargetModel' '$($promptMsg.Replace("'", "''"))'")
      }
    }

    $runner = [AgyRedirectedRunner]::new($targetExe, $targetArgs, $ResolvedRoot, $TechOutPath, $TechErrPath, $ActiveProxy)
    $proc = $runner.Proc
    $script:currentChildProc = $proc
    $code = 1
    try {
      $pollTick = 0
      while (-not $proc.HasExited) {
        Start-Sleep -Milliseconds 300
        $pollTick++
        Sync-ProgressAndPhase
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
      }
      $runner.WaitFlush()
      Sync-ProgressAndPhase
      $code = $proc.ExitCode
    } finally {
      $script:currentChildProc = $null
      $runner.Dispose()
    }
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

  $poolIdx = 0
  foreach ($candidateModel in $OrderedExternalModels) {
    $activeModel = $candidateModel
    $curPoolLabel = Get-PoolPlainLabel $candidateModel
    if ($poolIdx -gt 0) {
      Add-BoardLine -Lines @(("【切换】 🔄 前一资源池暂不可用，已自动切换至{0}继续执行" -f $curPoolLabel))
      Update-LiveStatusFile -Message ("已切换至{0}继续执行" -f $curPoolLabel)
    }
    $poolIdx++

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

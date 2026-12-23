---
name: opencode-neon-dispatch
description: >-
  Replaces general Antigravity SubAgents (self/research) by default with local
  OpenCode CLI running Neon High, enforcing automatic multi-pool token routing:
  (1) Google AI Ultra Plan Neon High -> (2) Optional Gemini API Key monthly
  developer credits -> (3) Seamless no-prompt fallback to Antigravity's own
  plan using the currently selected model (Model: "inherit"), with dynamic
  multi-proxy probing, single-window multi-tab plain-Chinese progress board,
  and scheduled quota-arrival desktop alerts (check_opencode_quotas.ps1).
---

# OpenCode SubAgent Visible Dispatch (Multi-Pool Hidden Quota Relay)

## Core Routing Rules

1. **Default SubAgent Replacement & Dynamic Multi-Pool Token Routing (Model Selection Decoupled from Pool Priority)**:
   - Use OpenCode (`run_opencode_visible.ps1` on Windows, `run_opencode_macos.sh` on macOS/Linux) by default in place of native Antigravity subagents (`self` / `research`) for multi-file coding, refactoring, unit/integration test loops, multi-module read-only exploration, independent adversarial reviews, and batch verification.
   - **Model choice belongs strictly to the calling session; pool priority and billing safety belong strictly to the runner + `~/.config/agy-hidden-quota/routing-policy.json`**. Pass `-Model` (e.g. `-Model "gemini-4-carbon#high"` or `-Model "gemini-4-neon#high"`, any optional `provider/` prefix is stripped) to pick the model freely — the runner ALWAYS obeys `routing-policy.json` for pool order and enabled/disabled billing guards. **NEVER create a temporary `-PolicyFileOverride` just to switch models.**
   - Pool priority order and switches (configured visually via `python config_server.py --open`):
     - **Pool A — Google AI Ultra Plan (`google-ai-plan/<model>`)**: Keyless third-party agent pool (`ai.dev/connect`), probed automatically each calendar day via `plan-quota-cooldown.json`.
     - **Pool B — Gemini API Key Monthly Developer Credits (`google/<model>`)**: Google AI Pro (`$40/mo`) or Ultra (`$100/mo`) Developer Program GCP credits protected by AI Studio `Monthly spend cap` and `protectPrepayCash`. Disabled automatically whenever promotional GCP credits reach `$0` so self-funded Prepay cash is protected.
     - **Pool C — Antigravity Own Plan (`Model: "inherit"`, Always-On)**: Can be placed at Rank 1, 2, or 3 in the Web Console. Whenever `agy_native` is reached in the priority order (or external pools are exhausted / 7-day OAuth sign-in has expired, returning `EXIT=42` `[API_QUOTA_EXHAUSTED_FALLBACK_TO_AGY]`), **DO NOT ask the user and DO NOT pause** — immediately execute the task using Antigravity's own plan with the currently selected model (`invoke_subagent` with **`Model: "inherit"`**, or direct execution in the primary session).
2. **Quota Exhaustion (`EXIT=42`) & Explicit 7-Day Login Expiry Reminder**:
   - **On `EXIT=42`**: Proceed immediately on Antigravity's own plan (`Model: "inherit"`). If `[NOTICE_PLAN_AUTH_EXPIRED]` / `[ACTION_REQUIRED_TELL_USER_RELOGIN]` is emitted, the runner already popped up a desktop re-login notification AND you MUST prominently remind the user in your reply to renew 7-day sign-in via `opencode auth login --standalone google-ai-plan`.
   - **On `EXIT != 0 && EXIT != 42`**: Non-quota infrastructure error (all local proxies offline/on blocked regions, invalid API key, or timeout). Pause and report the exact cause.
3. **Micro-Batch Slicing (`<= 6` Target Files) & Incremental Disk Writes**:
   - Split large tasks into micro-batches of `3–6` files each under `<project_root>/temp/opencode-brief-<slug>.md`, requiring incremental file writes.
4. **Per-Task Auto-Closing No-Focus Board Tabs (Native Dark Multi-Tab GUI on Windows / Terminal on macOS)**:
   - On Windows, **every parallel sub-task automatically gets its own isolated tab** inside **one lightweight native dark multi-tab board window (`opencode_board_gui.ps1`)** that never steals focus on launch and **strictly preserves minimized or background z-order whenever tabs are added or closed**. (Fallback to Windows Terminal `-w agy-quota-board` only if the GUI script is unavailable.) Pass `-SessionKey` explicitly only when you intentionally want multiple sequential runs merged into one tab.
   - Each tab displays structured plain-Chinese headers (`【任务】`, `【资源】`, `【计划】`, `【进展】`), **real milestone entries** (`• [HH:mm:ss] ...` reported by the sub-task or high-level phase transitions), and a **single-line in-place elapsed/status bar** at the bottom — never repetitive per-minute heartbeat spam.
   - **Auto-close on completion (5s countdown)**: Once a task finishes, its tab displays a live `5 -> 1` second countdown (`任务已结束，本标签页将在 5 秒后自动关闭...`), then **closes its own tab automatically**; when the last tab finishes, the entire board window closes automatically (0 leftover tabs).
   - Board text (`-OrderLabel`, `-StageTitle`, `-PlanSteps`, `progress.log`, and `plain-result.txt`) MUST be **concise plain Chinese highlighting ONLY order, plan, key milestones, and outcome** — no file paths, function names, CLI flags, or code diffs.
5. **Local Visual Web Console (`scripts/config_server.py`)**:
   - Launch anytime with `pwsh -NoProfile -ExecutionPolicy Bypass -File "$HOME/.agents/skills/opencode-neon-dispatch/scripts/open_config_ui.ps1"` (Windows) or `python3 ~/.agents/skills/opencode-neon-dispatch/scripts/config_server.py --open` (macOS/Linux).

## Dispatch Example (PowerShell 7)

```powershell
pwsh -NoProfile -ExecutionPolicy Bypass -File "$HOME/.agents/skills/opencode-neon-dispatch/scripts/run_opencode_visible.ps1" `
  -ProjectRoot "." `
  -BriefPath "temp/opencode-brief-batch1.md" `
  -Model "gemini-4-carbon#high" `
  -SessionTag "模块重构" `
  -OrderLabel "第 1 步 / 共 2 步" `
  -StageTitle "完成订单状态同步与边界校验" `
  -PlanSteps "统一状态枚举校验;补齐异常回滚处理;运行集成自测"
```

## Scheduled Quota-Arrival Probe (`scripts/check_opencode_quotas.ps1`)

Used by Antigravity scheduled sidecar automations (`opencode-monthly-grant-watch`, `opencode-ultra-refresh-watch`, `opencode-quota-daily-watch`) to probe quota recovery and pop up a detached TopMost desktop alert + `📌 额度与巡检` green banner the moment monthly quota refreshes.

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

1. **Default SubAgent Replacement & Multi-Pool Token Routing (`Neon High`)**:
   - Use OpenCode (`run_opencode_visible.ps1`) by default in place of native Antigravity subagents (`self` / `research`) for multi-file coding, refactoring, unit/integration test loops, multi-module read-only exploration, independent adversarial reviews, and batch verification.
   - Default model is **`Neon High`**, dispatched in priority order:
     1. **Tier 1 — Google AI Ultra Plan (`google-ai-plan/gemini-4-neon#high`)**: Used whenever the Ultra Plan third-party pool (`ai.dev/connect`) has remaining allowance (probed automatically each calendar day via `plan-quota-cooldown.json`).
     2. **Tier 2 — Gemini API Key Monthly Developer Credits (`google/gemini-4-neon#high`, opt-in via `-EnableApiFallback`)**: For Google AI Pro (`$40/mo`) or Ultra (`$100/mo`) Developer Program GCP credits protected by AI Studio `Monthly spend cap` and `Prepay (Auto-reload: Off)`. Leave `-EnableApiFallback` omitted whenever promotional GCP credits reach `$0` so self-funded Prepay cash is never touched.
     3. **Tier 3 — Antigravity Own Plan (`Model: "inherit"`, Zero User Interruption)**: When external pools are exhausted or 7-day OAuth sign-in has expired (`run_opencode_visible.ps1` exits with code `42` and outputs `[API_QUOTA_EXHAUSTED_FALLBACK_TO_AGY]`), **DO NOT ask the user and DO NOT pause** — immediately execute the task using Antigravity's own plan with the currently selected model (`invoke_subagent` with **`Model: "inherit"`**, or direct execution in the primary session).
2. **Quota Exhaustion (`EXIT=42`) vs. Network/Auth Error (`EXIT != 0 && EXIT != 42`)**:
   - **On `EXIT=42`**: Proceed immediately on Antigravity's own plan (`Model: "inherit"`). If `[NOTICE_PLAN_AUTH_EXPIRED]` was also emitted, mention at task delivery that the 7-day OAuth login expired and can be renewed via `opencode auth login --standalone google-ai-plan`.
   - **On `EXIT != 0 && EXIT != 42`**: Non-quota infrastructure error (all local proxies offline/on blocked regions, invalid API key, or timeout). Pause and report the exact cause.
3. **Micro-Batch Slicing (`<= 6` Target Files) & Incremental Disk Writes**:
   - Split large tasks into micro-batches of `3–6` files each under `<project_root>/temp/opencode-brief-<slug>.md`, requiring incremental file writes.
4. **Single-Window Multi-Tab Plain-Chinese Board (`pwsh.exe` + Windows Terminal)**:
   - Invoke via `pwsh -NoProfile -ExecutionPolicy Bypass -File "$HOME/.agents/skills/opencode-neon-dispatch/scripts/run_opencode_visible.ps1"`.
   - Each Antigravity conversation opens its own isolated tab (`<Project>·<Tag> #<ConvID>`) inside **one shared Windows Terminal client window**, alongside a dedicated `📌 额度与巡检` overview tab (keeping `>= 2` tabs active so top-right `×` close confirmation is always armed).
   - Board text (`-OrderLabel`, `-StageTitle`, `-PlanSteps`, and `plain-result.txt`) MUST be **concise plain Chinese highlighting ONLY order, plan, and outcome** — no file paths, function names, CLI flags, or code diffs.

## Dispatch Example (PowerShell 7)

```powershell
pwsh -NoProfile -ExecutionPolicy Bypass -File "$HOME/.agents/skills/opencode-neon-dispatch/scripts/run_opencode_visible.ps1" `
  -ProjectRoot "." `
  -BriefPath "temp/opencode-brief-batch1.md" `
  -SessionTag "模块重构" `
  -OrderLabel "第 1 步 / 共 2 步" `
  -StageTitle "完成订单状态同步与边界校验" `
  -PlanSteps "统一状态枚举校验;补齐异常回滚处理;运行集成自测"
```

## Scheduled Quota-Arrival Probe (`scripts/check_opencode_quotas.ps1`)

Used by Antigravity scheduled sidecar automations (`opencode-monthly-grant-watch`, `opencode-ultra-refresh-watch`, `opencode-quota-daily-watch`) to probe quota recovery and pop up a detached TopMost desktop alert + `📌 额度与巡检` green banner the moment monthly quota refreshes.

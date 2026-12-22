# AGENT_INSTALL.md — Antigravity Autonomous Setup Blueprint

> **For Antigravity (AGY) Agent**: Follow these deterministic steps when the user pastes the one-click setup prompt from `README.md`. Do NOT wipe or overwrite the user's existing `~/.gemini/GEMINI.md` rules — always merge non-destructively.

## Step 1: Detect Environment & Confirm User Subscription Tier

1. Check OS (`Windows` / `macOS` / `Linux`), verify `pwsh` (`PowerShell 7+`) or `bash`, and check which of the 7 supported third-party agents are installed (`opencode`, `openclaw`, `fx`, `pi`, `omp`, `hermes`, `amp`).
   - If `opencode` is not installed yet, ask the user if they want to install OpenCode (`npm i -g opencode-ai` or official installer) as the headless worker, or use one of the other 6 agents they already have installed.
2. Ask the user (if not already stated) via `ask_question`:
   - **Plan Tier**:
     - `Google AI Ultra` (enables **Pool 1** `google-ai-plan/gemini-4-neon#high` + optional **Pool 2** `$100/mo` GCP API credit fallback -> **Pool 3** Antigravity `Model: "inherit"`)
     - `Google AI Pro` (skips Pool 1 since `ai.dev/connect` is Ultra-only; enables **Pool 2** `google/gemini-4-neon#high` `$40/mo` GCP API credit -> **Pool 3** Antigravity `Model: "inherit"`)
   - **Prepay Cash Protection**: Ask whether their AI Studio billing account currently has active GCP promotional credits (`$X eligible GCP credits` at `https://aistudio.google.com/billing`). If promotional credits are `$0` and they have self-funded Prepay cash, leave `-EnableApiFallback` OFF by default so self-funded cash is protected until the next monthly credit grant arrives.

## Step 2: Run the Automated Skill & Terminal Installer

- **On Windows (`pwsh`)**:
  ```powershell
  pwsh -NoProfile -ExecutionPolicy Bypass -File "./scripts/install.ps1" -Tier Ultra
  ```
  *(Pass `-Tier Pro -EnableApiChannel` for Google AI Pro users using `$40/mo` API credits, or `-Tier Ultra -EnableApiChannel` for Ultra users who also have active `$100/mo` GCP promotional credits.)*
- **On macOS / Linux (`bash`)**:
  ```bash
  bash ./scripts/install.sh --tier ultra
  ```

What the installer configures automatically:
1. Copies `skills/opencode-neon-dispatch/` into `~/.agents/skills/opencode-neon-dispatch/`.
2. Sets `~/.config/opencode/opencode.json` default model to `Neon High` (`google-ai-plan/gemini-4-neon#high` for Ultra, or `google/gemini-4-neon#high` for Pro) while preserving any existing `instructions` or `mcp` fields.
3. On Windows with Windows Terminal installed, sets `"windowingBehavior": "useAnyExisting"`, `"warning.confirmCloseAllTabs": true`, and `"tabWidthMode": "titleLength"` in Windows Terminal `settings.json` (preserving all existing profiles and keybindings) so concurrent AGY conversations render in **1 single Windows Terminal window with isolated per-conversation tabs** and top-right `×` close confirmation.
4. Appends (or updates between `<!-- AGY-HIDDEN-QUOTA:START -->` and `<!-- AGY-HIDDEN-QUOTA:END -->` markers) the automatic multi-pool routing rule in `~/.gemini/GEMINI.md` without touching any other lines in `GEMINI.md`.
5. Stages the scheduled quota-arrival watcher configs under `~/.gemini/config/sidecars/` (`opencode-monthly-grant-watch`, `opencode-ultra-refresh-watch`, `opencode-quota-daily-watch`) with exact user-home paths and **DISABLED** initial state (per Antigravity security rules — never modify `~/.gemini/config/config.json` directly).

## Step 3: Guide Step-1 Browser Sign-In & Live Quota Verification

1. Give the user the exact 1-line terminal login command for their chosen agent from Section 4 of `README.md` (for OpenCode Ultra: `opencode auth login --standalone google-ai-plan`; if behind a local proxy port such as `7890`, provide the `HTTPS_PROXY` prefix as backup).
2. After the user confirms sign-in succeeded, run:
   ```powershell
   pwsh -NoProfile -ExecutionPolicy Bypass -File "$HOME/.agents/skills/opencode-neon-dispatch/scripts/check_opencode_quotas.ps1" -TaskLabel "Initial-Verify" -NoPopup
   ```
   Confirm `planStatus == "AVAILABLE"` (or API channel callable for Pro).
3. Display the `<automation-card>` widgets for the created scheduled watchers so the user can click **Enable** in chat, then verify `SIDECAR_STATUS_RUNNING` via the read-only `GetSidecars` Language Server RPC.

## Step 4: Launch the Local 3-Menu Visual Web Console (Windows & macOS)

Whenever the user wants to reorder pool priority (e.g. putting AGY ahead of API Key or vice versa), toggle pools on/off, one-click install/copy login commands for any of the 7 supported agents, or inspect total dual-pool token usage:
- **Windows**: `pwsh -NoProfile -ExecutionPolicy Bypass -File "$HOME/.agents/skills/opencode-neon-dispatch/scripts/open_config_ui.ps1"`
- **macOS / Linux**: `python3 ~/.agents/skills/opencode-neon-dispatch/scripts/config_server.py --open`

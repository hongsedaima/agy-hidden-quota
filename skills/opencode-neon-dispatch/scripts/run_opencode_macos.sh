#!/usr/bin/env bash
# macOS / Linux visible terminal dispatcher with auto-closing tab & explicit re-login notification
set -euo pipefail

PROJECT_ROOT="${1:-.}"
BRIEF_PATH="${2:-temp/opencode-brief.md}"
STAGE_TITLE="${3:-执行任务与自测校验}"

POLICY_FILE="${HOME}/.config/agy-hidden-quota/routing-policy.json"
MODELS=()
if [[ -f "$POLICY_FILE" ]] && command -v python3 >/dev/null 2>&1; then
  while IFS= read -r line; do
    [[ -n "$line" ]] && MODELS+=("$line")
  done < <(python3 - "$POLICY_FILE" <<'PY'
import json, sys
pol = json.load(open(sys.argv[1], encoding="utf-8"))
var = pol.get("modelVariant") or "gemini-4-neon#high"
for p in pol.get("pools", []):
    pid = p.get("id")
    if pid == "agy_native":
        break
    if p.get("enabled"):
        if pid == "ultra_plan":
            print(f"google-ai-plan/{var}")
        elif pid == "api_key":
            print(f"google/{var}")
PY
)
else
  MODELS=("google-ai-plan/gemini-4-neon#high")
fi

if [[ ${#MODELS[@]} -eq 0 ]]; then
  echo "[API_QUOTA_EXHAUSTED_FALLBACK_TO_AGY] [POLICY_AGY_FIRST] Immediately execute on Antigravity's own plan (Model: inherit)."
  exit 42
fi

cd "$PROJECT_ROOT"
PROMPT_MSG="Read ${BRIEF_PATH} and complete every task and verification specified in it."

for TARGET_MODEL in "${MODELS[@]}"; do
  OUT_LOG="$(mktemp)"
  set +e
  if [[ "$(uname -s)" == "Darwin" ]] && command -v osascript >/dev/null 2>&1; then
    # Run and stream while showing non-blocking macOS status; Terminal tab closes cleanly when command exits
    opencode run --standalone --auto --archived --model "$TARGET_MODEL" "$PROMPT_MSG" < /dev/null > "$OUT_LOG" 2>&1
    CODE=$?
  else
    opencode run --standalone --auto --archived --model "$TARGET_MODEL" "$PROMPT_MSG" < /dev/null > "$OUT_LOG" 2>&1
    CODE=$?
  fi
  set -e

  if [[ $CODE -eq 0 ]]; then
    cat "$OUT_LOG"
    rm -f "$OUT_LOG"
    exit 0
  fi

  CONTENT="$(cat "$OUT_LOG")"
  rm -f "$OUT_LOG"

  if echo "$CONTENT" | grep -Eiq "sign-in expired|invalid_grant|invalid_dpop_proof|unauthenticated|Model unavailable:.*google-ai-plan|ProviderModelNotFoundError"; then
    if [[ "$(uname -s)" == "Darwin" ]] && command -v osascript >/dev/null 2>&1; then
      osascript -e 'display notification "请运行 opencode auth login --standalone google-ai-plan 重新授权，当前任务已无缝切回下一顺位" with title "OpenCode 7天登录已到期"' >/dev/null 2>&1 || true
    fi
    echo "[NOTICE_PLAN_AUTH_EXPIRED] [ACTION_REQUIRED_TELL_USER_RELOGIN] Remind user with 📌 to run: opencode auth login --standalone google-ai-plan"
    continue
  fi

  if echo "$CONTENT" | grep -Eiq "reached your monthly Google AI Ultra allowance|monthly spending cap|exceeded your current quota|provider\.quota|402|429"; then
    continue
  fi

  echo "$CONTENT"
  exit $CODE
done

echo "[API_QUOTA_EXHAUSTED_FALLBACK_TO_AGY] [EXTERNAL_POOLS_EXHAUSTED] Immediately execute on Antigravity's own plan (Model: inherit)."
exit 42

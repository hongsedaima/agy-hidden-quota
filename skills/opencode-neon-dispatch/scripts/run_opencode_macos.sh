#!/usr/bin/env bash
# macOS / Linux visible terminal dispatcher with auto-closing tab & explicit re-login notification
set -euo pipefail

PROJECT_ROOT="${1:-.}"
BRIEF_PATH="${2:-temp/opencode-brief.md}"
STAGE_TITLE="${3:-执行任务与自测校验}"
MODEL_ARG="${4:-${OPENCODE_MODEL_VARIANT:-}}"

POLICY_FILE="${HOME}/.config/agy-hidden-quota/routing-policy.json"
API_KEY_FILE="${HOME}/.config/agy-hidden-quota/api-key.json"
if [[ -z "${GEMINI_API_KEY:-}" && -f "$API_KEY_FILE" ]] && command -v python3 >/dev/null 2>&1; then
  LOADED_KEY="$(python3 -c 'import json,sys; print((json.load(open(sys.argv[1],encoding="utf-8")).get("apiKey") or "").strip())' "$API_KEY_FILE" 2>/dev/null || true)"
  if [[ -n "$LOADED_KEY" ]]; then
    export GEMINI_API_KEY="$LOADED_KEY"
  fi
fi
MODELS=()
if [[ -f "$POLICY_FILE" ]] && command -v python3 >/dev/null 2>&1; then
  while IFS= read -r line; do
    [[ -n "$line" ]] && MODELS+=("$line")
  done < <(python3 - "$POLICY_FILE" "$MODEL_ARG" <<'PY'
import json, re, sys
pol = json.load(open(sys.argv[1], encoding="utf-8"))
raw_override = (sys.argv[2] if len(sys.argv) > 2 else "").strip()
if raw_override:
    var = re.sub(r"^[^/]+/", "", raw_override).strip()
else:
    var = (pol.get("modelVariant") or "gemini-4-neon#high").strip()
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
  SAFE_VAR="${MODEL_ARG:-gemini-4-neon#high}"
  SAFE_VAR="${SAFE_VAR#*/}"
  MODELS=("google-ai-plan/${SAFE_VAR}")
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
    if [[ -t 1 ]]; then
      echo ""
      for s in 5 4 3 2 1; do
        printf "\r  ⏳ 任务已结束，窗口将在 %d 秒后自动关闭... " "$s"
        sleep 1
      done
      echo ""
    fi
    exit 0
  fi

  CONTENT="$(cat "$OUT_LOG")"
  rm -f "$OUT_LOG"

  if echo "$CONTENT" | grep -Eiq "sign-in expired|invalid_grant|invalid_dpop_proof|unauthenticated|Model unavailable:.*google-ai-plan|ProviderModelNotFoundError"; then
    if [[ "$(uname -s)" == "Darwin" ]]; then
      printf '%s' "opencode auth login --standalone google-ai-plan" | pbcopy 2>/dev/null || true
      if command -v osascript >/dev/null 2>&1; then
        osascript -e 'tell application "Terminal"
          activate
          do script "clear; printf \"====================================================================\\n  📌 OpenCode 第三方登录尚未授权或满 7 天已到期\\n====================================================================\\n\\n  · 当前任务已 0 打断无缝切回下一顺位继续执行；\\n  · 下方重登命令已复制到剪贴板，直接 Cmd+V 回车即可执行：\\n\\n    opencode auth login --standalone google-ai-plan\\n\\n\""
        end tell' >/dev/null 2>&1 || true
      fi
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

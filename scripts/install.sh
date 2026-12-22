#!/usr/bin/env bash
set -euo pipefail

TIER="ultra"
while [[ $# -gt 0 ]]; do
  case "$1" in
    --tier)
      TIER="$(echo "$2" | tr '[:upper:]' '[:lower:]')"
      shift 2
      ;;
    *)
      shift
      ;;
  esac
done

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TARGET_SKILL_DIR="${HOME}/.agents/skills/opencode-neon-dispatch"
OPENCODE_CFG_DIR="${HOME}/.config/opencode"
OPENCODE_CFG="${OPENCODE_CFG_DIR}/opencode.json"
GEMINI_DIR="${HOME}/.gemini"
GEMINI_MD="${GEMINI_DIR}/GEMINI.md"

PROVIDER="google-ai-plan"
if [[ "$TIER" == "pro" ]]; then
  PROVIDER="google"
fi
FULL_MODEL="${PROVIDER}/gemini-4-neon#high"

mkdir -p "${TARGET_SKILL_DIR}/scripts" "${OPENCODE_CFG_DIR}" "${GEMINI_DIR}"
cp -f "${REPO_ROOT}/skills/opencode-neon-dispatch/SKILL.md" "${TARGET_SKILL_DIR}/SKILL.md"
cp -f "${REPO_ROOT}/skills/opencode-neon-dispatch/scripts/"*.ps1 "${TARGET_SKILL_DIR}/scripts/"
if [[ -f "${REPO_ROOT}/skills/opencode-neon-dispatch/scripts/run_opencode_macos.sh" ]]; then
  cp -f "${REPO_ROOT}/skills/opencode-neon-dispatch/scripts/run_opencode_macos.sh" "${TARGET_SKILL_DIR}/scripts/run_opencode_macos.sh"
  chmod +x "${TARGET_SKILL_DIR}/scripts/run_opencode_macos.sh"
fi
for web_fn in config_server.py open_config_ui.ps1; do
  if [[ -f "${REPO_ROOT}/scripts/${web_fn}" ]]; then
    cp -f "${REPO_ROOT}/scripts/${web_fn}" "${TARGET_SKILL_DIR}/scripts/${web_fn}"
  fi
done
python3 "${TARGET_SKILL_DIR}/scripts/config_server.py" --init-only >/dev/null 2>&1 || true

python3 - "$OPENCODE_CFG" "$PROVIDER" <<'PY'
import json, os, sys
path, provider = sys.argv[1], sys.argv[2]
data = {"$schema": "https://opencode.ai/config.json"}
if os.path.exists(path):
    try:
        with open(path, "r", encoding="utf-8") as f:
            data.update(json.load(f))
    except Exception:
        pass
data["model"] = {"providerID": provider, "model": "gemini-4-neon", "variant": "high"}
with open(path, "w", encoding="utf-8") as f:
    json.dump(data, f, indent=2, ensure_ascii=False)
PY

MARKER_START="<!-- AGY-HIDDEN-QUOTA:START -->"
MARKER_END="<!-- AGY-HIDDEN-QUOTA:END -->"
python3 - "$GEMINI_MD" "$MARKER_START" "$MARKER_END" "$TARGET_SKILL_DIR" "$FULL_MODEL" "$TIER" <<'PY'
import os, re, sys
path, ms, me, skill_dir, full_model, tier = sys.argv[1:7]
block = (
    f"{ms}\n"
    f"## AGY 隐藏额度自动接力开关（agy-hidden-quota · Tier: {tier}）\n"
    f"- **默认外部隐藏池优先 + 无感回退 AGY 自身套餐**：跨文件编码、重构、单测闭环与多模块排查默认激活 `opencode-neon-dispatch`（`{skill_dir}/SKILL.md`），优先调用 `{full_model}`；外部额度用尽或 7 天登录到期时免询问直接切回 AGY 自身套餐当前所选模型（`Model: \"inherit\"`）。\n"
    f"{me}"
)
cur = open(path, "r", encoding="utf-8").read() if os.path.exists(path) else ""
pat = re.compile(re.escape(ms) + r".*?" + re.escape(me), re.S)
if pat.search(cur):
    out = pat.sub(block, cur)
elif not cur.strip():
    out = block + "\n"
else:
    out = cur.rstrip() + "\n\n" + block + "\n"
with open(path, "w", encoding="utf-8") as f:
    f.write(out)
PY

echo "✅ agy-hidden-quota installed (tier=${TIER}, default_model=${FULL_MODEL})"

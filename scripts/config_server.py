#!/usr/bin/env python3
"""Zero-dependency cross-platform (Windows & macOS & Linux) local Web Console for agy-hidden-quota."""

from __future__ import annotations

import argparse
import base64
from datetime import datetime, timezone
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import os
from pathlib import Path
import platform
import re
import shutil
import socket
import sqlite3
import subprocess
import sys
import tempfile
import threading
import time
import urllib.error
import urllib.parse
import urllib.request
import webbrowser

DEFAULT_PORT = 18765
VALID_POOL_IDS = ("ultra_plan", "api_key", "agy_native")
ULTRA_PROVIDER_IDS = {"google-ai-plan", "google-ai-ultra", "google_ai_plan", "google_ai_ultra"}
API_KEY_PROVIDER_IDS = {"google", "gemini", "google-gemini", "google-generative-ai", "google_ai_studio"}

SEVEN_OFFICIAL_AGENTS = [
    {
        "id": "opencode",
        "name": "OpenCode",
        "vendor": "Anomaly",
        "recommended": True,
        "binary": "opencode",
        "tagline": "搭配 AGY 后台无头并发、自动关标签页与多池接力最稳的主力 CLI 智能体",
        "website": "https://opencode.ai",
        "github": "https://github.com/anomalyco/opencode",
        "installCmdWin": "npm install -g opencode-ai",
        "installCmdMac": "brew install anomalyco/tap/opencode",
        "ultraLoginCmd": "opencode auth login --standalone google-ai-plan",
        "apiLoginCmd": "opencode auth login --standalone google",
        "loginNote": "交互界面也可输入 /connect 选择 Google AI Ultra plan",
    },
    {
        "id": "openclaw",
        "name": "OpenClaw",
        "vendor": "OpenClaw Foundation",
        "recommended": False,
        "binary": "openclaw",
        "tagline": "全开源高人气多端个人智能体网关与终端编程助手",
        "website": "https://openclaw.ai",
        "github": "https://github.com/openclaw/openclaw",
        "installCmdWin": "npm install -g openclaw@latest",
        "installCmdMac": "npm install -g openclaw@latest",
        "ultraLoginCmd": "openclaw models auth login --provider google --set-default",
        "apiLoginCmd": "openclaw onboard --auth-choice gemini-api-key",
        "loginNote": "远程或无桌面环境会自动输出授权链接供本地浏览器打开",
    },
    {
        "id": "fx",
        "name": "fx",
        "vendor": "Vercel Labs",
        "recommended": False,
        "binary": "fx",
        "tagline": "Vercel 出品的轻量极速原生终端编程智能体（Zig 编写）",
        "website": "https://fx.sh",
        "github": "https://github.com/vercel-labs/fx",
        "installCmdWin": "wsl bash -c \"curl -fsSL https://fx.sh/setup.sh | bash\"",
        "installCmdMac": "curl -fsSL https://fx.sh/setup.sh | bash",
        "ultraLoginCmd": "fx login google",
        "apiLoginCmd": "fx login google --api-key",
        "loginNote": "macOS / Linux 原生直装；Windows 通过 WSL 一键安装运行",
    },
    {
        "id": "pi",
        "name": "Pi",
        "vendor": "Earendil (pi.dev)",
        "recommended": False,
        "binary": "pi",
        "tagline": "极简高扩展性的跨平台终端编程底座",
        "website": "https://pi.dev",
        "github": "https://github.com/earendil-works/pi",
        "installCmdWin": "npm install -g @mariozechner/pi-coding-agent",
        "installCmdMac": "npm install -g @mariozechner/pi-coding-agent",
        "ultraLoginCmd": "pi auth login google-ai-ultra",
        "apiLoginCmd": "pi  # 启动后输入 /login 选择 Gemini API key",
        "loginNote": "也可启动 pi 后输入 /login 选择 Google AI Ultra plan",
    },
    {
        "id": "omp",
        "name": "omp (Oh My Pi)",
        "vendor": "Stencil Labs",
        "recommended": False,
        "binary": "omp",
        "tagline": "基于 Pi 增强的多模型并发与凭据保险箱终端 Agent",
        "website": "https://omp.sh",
        "github": "https://github.com/can1357/oh-my-pi",
        "installCmdWin": "irm https://omp.sh/install.ps1 | iex",
        "installCmdMac": "curl -fsSL https://omp.sh/install | sh",
        "ultraLoginCmd": "omp auth-broker login google",
        "apiLoginCmd": "omp  # 启动后输入 /login 选择 Gemini API key",
        "loginNote": "macOS 亦支持 Homebrew：brew install can1357/tap/omp",
    },
    {
        "id": "hermes",
        "name": "Hermes Agent",
        "vendor": "Nous Research",
        "recommended": False,
        "binary": "hermes",
        "tagline": "Nous Research 出品的自进化长记忆开源智能体",
        "website": "https://nousresearch.com",
        "github": "https://github.com/NousResearch/hermes-agent",
        "installCmdWin": "git clone https://github.com/NousResearch/hermes-agent.git",
        "installCmdMac": "git clone https://github.com/NousResearch/hermes-agent.git",
        "ultraLoginCmd": "hermes login --provider google --auth-type ultra",
        "apiLoginCmd": "hermes model  # 选择 Google -> Gemini API key",
        "loginNote": "也可执行 hermes model 选择 Sign in with Google (AI Ultra)",
    },
    {
        "id": "amp",
        "name": "Amp",
        "vendor": "Amp Frontier",
        "recommended": False,
        "binary": "amp",
        "tagline": "面向大型工程代码库的深度推理终端与编辑器协同 Agent",
        "website": "https://ampcode.com",
        "github": "https://ai.dev/connect",
        "githubLabel": "Google 官方接入文档 ↗",
        "installCmdWin": "npm install -g @sourcegraph/amp",
        "installCmdMac": "npm install -g @sourcegraph/amp",
        "ultraLoginCmd": "amp auth login",
        "apiLoginCmd": "amp  # 在设置或环境变量配置 GEMINI_API_KEY",
        "loginNote": "也可在 Amp 交互界面输入 /connect 选择 Google AI Ultra plan",
    },
]


def detect_host_os() -> str:
    sys_name = platform.system().lower()
    if sys_name == "darwin":
        return "mac"
    if sys_name == "windows":
        return "win"
    return "mac"


def get_policy_path() -> Path:
    return Path.home() / ".config" / "agy-hidden-quota" / "routing-policy.json"


def get_local_api_key_path() -> Path:
    return Path.home() / ".config" / "agy-hidden-quota" / "api-key.json"


def get_opencode_config_path() -> Path:
    return Path.home() / ".config" / "opencode" / "opencode.json"


def get_gemini_md_path() -> Path:
    return Path.home() / ".gemini" / "GEMINI.md"


def default_policy() -> dict:
    has_key = False
    try:
        has_key = bool(_resolve_raw_bound_api_key())
    except Exception:
        pass
    return {
        "version": 1,
        "updatedAt": datetime.now(timezone.utc).astimezone().isoformat(timespec="seconds"),
        "modelVariant": "gemini-4-neon#high",
        "pools": [
            {"id": "ultra_plan", "enabled": True},
            {"id": "api_key", "enabled": has_key},
            {"id": "agy_native", "enabled": True, "lockedOn": True},
        ],
    }


def normalize_policy(raw: dict | None) -> dict:
    base = default_policy()
    if not isinstance(raw, dict):
        return base

    seen: set[str] = set()
    normalized_pools: list[dict] = []
    raw_pools = raw.get("pools")
    if isinstance(raw_pools, list):
        for item in raw_pools:
            if not isinstance(item, dict):
                continue
            pid = str(item.get("id", "")).strip()
            if pid not in VALID_POOL_IDS or pid in seen:
                continue
            seen.add(pid)
            if pid == "agy_native":
                normalized_pools.append({"id": "agy_native", "enabled": True, "lockedOn": True})
            elif pid == "api_key":
                normalized_pools.append(
                    {
                        "id": "api_key",
                        "enabled": bool(item.get("enabled", False)),
                    }
                )
            else:
                normalized_pools.append({"id": "ultra_plan", "enabled": bool(item.get("enabled", True))})

    for fallback_item in base["pools"]:
        if fallback_item["id"] not in seen:
            normalized_pools.append(dict(fallback_item))

    variant = str(raw.get("modelVariant") or "gemini-4-neon#high").strip()
    if not re.match(r"^[a-zA-Z0-9._-]+(#[a-zA-Z0-9._-]+)?$", variant):
        variant = "gemini-4-neon#high"

    return {
        "version": 1,
        "updatedAt": str(raw.get("updatedAt") or base["updatedAt"]),
        "modelVariant": variant,
        "pools": normalized_pools,
    }


def compute_effective_chain(policy: dict) -> list[dict]:
    chain: list[dict] = []
    agy_reached = False
    for idx, pool in enumerate(policy["pools"], start=1):
        pid = pool["id"]
        enabled = True if pid == "agy_native" else bool(pool.get("enabled", False))
        if not enabled:
            chain.append({"id": pid, "rank": idx, "state": "disabled"})
            continue
        if agy_reached:
            chain.append({"id": pid, "rank": idx, "state": "preserved_behind_agy"})
            continue
        active_step = len([c for c in chain if c["state"] == "active"]) + 1
        chain.append({"id": pid, "rank": idx, "state": "active", "activeStep": active_step})
        if pid == "agy_native":
            agy_reached = True
    return chain


def sync_runtime_configs(policy: dict) -> dict:
    chain = compute_effective_chain(policy)
    active_steps = [c["id"] for c in chain if c["state"] == "active"]
    first_external = next((pid for pid in active_steps if pid in ("ultra_plan", "api_key")), None)

    variant_raw = policy.get("modelVariant", "gemini-4-neon#high")
    if "#" in variant_raw:
        model_name, model_variant = variant_raw.split("#", 1)
    else:
        model_name, model_variant = variant_raw, ""

    oc_path = get_opencode_config_path()
    oc_synced = False
    if first_external:
        provider_id = "google-ai-plan" if first_external == "ultra_plan" else "google"
        oc_data: dict = {"$schema": "https://opencode.ai/config.json"}
        if oc_path.exists():
            try:
                loaded = json.loads(oc_path.read_text(encoding="utf-8"))
                if isinstance(loaded, dict):
                    oc_data.update(loaded)
            except Exception:
                pass
        model_obj: dict[str, str] = {"providerID": provider_id, "model": model_name}
        if model_variant:
            model_obj["variant"] = model_variant
        oc_data["model"] = model_obj
        oc_path.parent.mkdir(parents=True, exist_ok=True)
        oc_path.write_text(json.dumps(oc_data, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
        oc_synced = True

    label_map = {
        "ultra_plan": f"Ultra 免Key直连池 ({variant_raw})",
        "api_key": f"API Key 赠金池 ({variant_raw})",
        "agy_native": "AGY 自有套餐额度 (Model: inherit)",
    }
    ordered_text = " → ".join(label_map[pid] for pid in active_steps)
    preserved = [label_map[c["id"]] for c in chain if c["state"] == "preserved_behind_agy"]
    preserved_note = f"（排在 AGY 之后自动保留不消耗：{', '.join(preserved)}）" if preserved else ""

    gemini_path = get_gemini_md_path()
    gemini_synced = False
    marker_start = "<!-- AGY-HIDDEN-QUOTA-POLICY:START -->"
    marker_end = "<!-- AGY-HIDDEN-QUOTA-POLICY:END -->"
    if active_steps and active_steps[0] == "agy_native":
        directive = (
            f"- **当前可视化控制台生效顺位（`~/.config/agy-hidden-quota/routing-policy.json`）**：**`{ordered_text}`**{preserved_note}。"
            "当前已将 **AGY 自有套餐额度** 置于第 1 顺位，本轮起所有子任务直接由 AGY 内置 `invoke_subagent`（`Model: \"inherit\"`）或主会话处理，不消耗外部资源池。"
        )
    else:
        directive = (
            f"- **当前可视化控制台生效顺位（`~/.config/agy-hidden-quota/routing-policy.json`）**：**`{ordered_text}`**{preserved_note}。"
            "派工脚本自动按此先后顺位与开关执行调度。"
        )
    policy_block = f"{marker_start}\n{directive}\n{marker_end}"

    if gemini_path.exists():
        cur = gemini_path.read_text(encoding="utf-8")
        pat = re.compile(re.escape(marker_start) + r".*?" + re.escape(marker_end), re.S)
        if pat.search(cur):
            updated = pat.sub(policy_block, cur)
        else:
            updated = cur.rstrip() + "\n\n" + policy_block + "\n"
        gemini_path.write_text(updated, encoding="utf-8")
        gemini_synced = True

    return {"opencodeSynced": oc_synced, "geminiMdSynced": gemini_synced, "activeChainText": ordered_text}


def save_policy(raw_policy: dict) -> dict:
    policy = normalize_policy(raw_policy)
    policy["updatedAt"] = datetime.now(timezone.utc).astimezone().isoformat(timespec="seconds")
    path = get_policy_path()
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp_path = path.with_suffix(f".{os.getpid()}.tmp")
    tmp_path.write_text(json.dumps(policy, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
    os.replace(tmp_path, path)
    sync_info = sync_runtime_configs(policy)
    return {"policy": policy, "sync": sync_info}


def load_policy() -> dict:
    path = get_policy_path()
    if not path.exists():
        return save_policy(default_policy())["policy"]
    try:
        return normalize_policy(json.loads(path.read_text(encoding="utf-8")))
    except Exception:
        return default_policy()


def trigger_local_cli_install(agent_id: str) -> dict:
    """Launch an allowlisted official CLI install command inside a visible native terminal (Windows or macOS)."""
    target = next((a for a in SEVEN_OFFICIAL_AGENTS if a["id"] == agent_id), None)
    if not target:
        return {"ok": False, "error": "unknown_agent"}

    host_os = detect_host_os()
    cmd_str = target["installCmdWin"] if host_os == "win" else target["installCmdMac"]

    try:
        if platform.system().lower() == "windows":
            pwsh = shutil.which("pwsh") or "powershell"
            wt = shutil.which("wt")
            title = f"安装 {target['name']} CLI"
            ps_script = (
                "[Console]::OutputEncoding = [System.Text.Encoding]::UTF8\n"
                f"Write-Host '正在执行官方安装命令: {cmd_str}' -ForegroundColor Cyan\n"
                "Write-Host ''\n"
                f"{cmd_str}\n"
                "Write-Host ''\n"
                "for ($s = 5; $s -ge 1; $s--) {\n"
                "  Write-Host -NoNewline (\"`r  ⏳ 执行完毕，本标签页将在 $s 秒后自动关闭...   \") -ForegroundColor Green\n"
                "  Start-Sleep -Seconds 1\n"
                "}\n"
                "[Environment]::Exit(0)\n"
            )
            encoded = base64.b64encode(ps_script.encode("utf-16le")).decode("ascii")
            if wt:
                wt_args = [wt, "-w", "0", "new-tab"]
                local_app = os.environ.get("LOCALAPPDATA") or ""
                wt_settings = Path(local_app) / "Packages" / "Microsoft.WindowsTerminal_8wekyb3d8bbwe" / "LocalState" / "settings.json"
                if wt_settings.is_file() and '"AGY Quota Board"' in wt_settings.read_text(encoding="utf-8", errors="ignore"):
                    wt_args.extend(["--profile", "AGY Quota Board"])
                wt_args.extend(["--suppressApplicationTitle", "--title", title, pwsh, "-NoProfile", "-ExecutionPolicy", "Bypass", "-EncodedCommand", encoded])
                subprocess.Popen(wt_args)
            else:
                subprocess.Popen(
                    [pwsh, "-NoProfile", "-ExecutionPolicy", "Bypass", "-EncodedCommand", encoded],
                    creationflags=getattr(subprocess, "CREATE_NEW_CONSOLE", 0),
                )
        elif platform.system().lower() == "darwin":
            escaped = cmd_str.replace("\\", "\\\\").replace('"', '\\"')
            countdown_sh = 'echo ""; for s in 5 4 3 2 1; do printf "\\r  ⏳ 执行完毕，窗口将在 %d 秒后自动关闭... " "$s"; sleep 1; done; exit 0'
            osa = f'tell application "Terminal" to activate\ntell application "Terminal" to do script "{escaped}; {countdown_sh.replace(chr(34), chr(92) + chr(34))}"'
            subprocess.Popen(["osascript", "-e", osa])
        else:
            for term in ("x-terminal-emulator", "gnome-terminal", "konsole", "xterm"):
                tp = shutil.which(term)
                if tp:
                    subprocess.Popen([tp, "-e", f"bash -lc '{cmd_str}; echo; for s in 5 4 3 2 1; do printf \"\\r  ⏳ Closing in %ds... \" \"$s\"; sleep 1; done'"])
                    break
        return {"ok": True, "agent": target["name"], "launchedCommand": cmd_str}
    except Exception as exc:
        return {"ok": False, "error": str(exc), "command": cmd_str}


def classify_google_pool(provider_id: str) -> str | None:
    p = (provider_id or "").strip().lower()
    if p in ULTRA_PROVIDER_IDS:
        return "ultra_plan"
    if p in API_KEY_PROVIDER_IDS:
        return "api_key"
    return None


def make_empty_pool_bucket() -> dict:
    return {
        "turns": 0,
        "sessions": 0,
        "inputTokens": 0,
        "outputTokens": 0,
        "reasoningTokens": 0,
        "cacheReadTokens": 0,
        "cacheWriteTokens": 0,
        "totalTokens": 0,
        "estimatedUsd": 0.0,
    }


def add_turn_to_agent_stat(
    agent_stat: dict,
    pool_key: str,
    session_key: str,
    model_label: str,
    inp: int,
    out: int,
    reas: int,
    cread: int,
    cwrite: int,
    cost: float,
    ts_ms: int | None,
) -> None:
    tot = inp + out + reas + cread + cwrite
    if tot <= 0 and cost <= 0:
        return
    bucket = agent_stat["pools"][pool_key]
    bucket["turns"] += 1
    bucket["inputTokens"] += inp
    bucket["outputTokens"] += out
    bucket["reasoningTokens"] += reas
    bucket["cacheReadTokens"] += cread
    bucket["cacheWriteTokens"] += cwrite
    bucket["totalTokens"] += tot
    bucket["estimatedUsd"] = round(bucket["estimatedUsd"] + cost, 4)

    agent_stat["_session_sets"][pool_key].add(session_key)
    agent_stat["_all_sessions"].add(session_key)
    agent_stat["totalTokens"] += tot
    agent_stat["totalTurns"] += 1
    agent_stat["estimatedUsd"] = round(agent_stat["estimatedUsd"] + cost, 4)

    if model_label:
        m_entry = agent_stat["models"].setdefault(
            model_label, {"model": model_label, "pool": pool_key, "totalTokens": 0, "turns": 0}
        )
        m_entry["totalTokens"] += tot
        m_entry["turns"] += 1

    if ts_ms and ts_ms > 0:
        if agent_stat["firstUsedMs"] is None or ts_ms < agent_stat["firstUsedMs"]:
            agent_stat["firstUsedMs"] = ts_ms
        if agent_stat["lastUsedMs"] is None or ts_ms > agent_stat["lastUsedMs"]:
            agent_stat["lastUsedMs"] = ts_ms


def init_agent_stat(meta: dict) -> dict:
    return {
        "id": meta["id"],
        "name": meta["name"],
        "vendor": meta["vendor"],
        "installed": shutil.which(meta["binary"]) is not None,
        "totalTokens": 0,
        "totalTurns": 0,
        "totalSessions": 0,
        "estimatedUsd": 0.0,
        "firstUsedMs": None,
        "lastUsedMs": None,
        "firstUsedAt": "",
        "lastUsedAt": "",
        "pools": {
            "ultra_plan": make_empty_pool_bucket(),
            "api_key": make_empty_pool_bucket(),
        },
        "models": {},
        "_session_sets": {"ultra_plan": set(), "api_key": set()},
        "_all_sessions": set(),
    }


def scan_opencode_sqlite(agent_stat: dict) -> None:
    home = Path.home()
    candidates = [
        home / ".local" / "share" / "opencode" / "opencode.db",
        home / "Library" / "Application Support" / "opencode" / "opencode.db",
    ]
    local_app = os.environ.get("LOCALAPPDATA")
    if local_app:
        candidates.append(Path(local_app) / "opencode" / "opencode.db")
    db_path = next((p for p in candidates if p.exists()), None)
    if not db_path:
        return
    try:
        conn = sqlite3.connect(f"file:{db_path.as_posix()}?mode=ro", uri=True)
        cur = conn.cursor()
        rows = cur.execute(
            "SELECT session_id, time_created, data FROM session_message WHERE type='assistant'"
        ).fetchall()
        for sid, ts_created, raw_data in rows:
            try:
                d = json.loads(raw_data)
            except Exception:
                continue
            model_obj = d.get("model") or {}
            pool_key = classify_google_pool(str(model_obj.get("providerID") or ""))
            if not pool_key:
                continue
            mid = str(model_obj.get("id") or "gemini")
            var = str(model_obj.get("variant") or "")
            model_label = f"{mid}#{var}" if var else mid
            tok = d.get("tokens") or {}
            cache = tok.get("cache") or {}
            add_turn_to_agent_stat(
                agent_stat=agent_stat,
                pool_key=pool_key,
                session_key=str(sid or ""),
                model_label=model_label,
                inp=int(tok.get("input") or 0),
                out=int(tok.get("output") or 0),
                reas=int(tok.get("reasoning") or 0),
                cread=int(cache.get("read") or 0),
                cwrite=int(cache.get("write") or 0),
                cost=float(d.get("cost") or 0.0),
                ts_ms=int(ts_created) if isinstance(ts_created, (int, float)) else None,
            )
        conn.close()
    except Exception:
        pass


def parse_timestamp_ms(val) -> int | None:
    if isinstance(val, (int, float)):
        return int(val * 1000) if val < 10_000_000_000 else int(val)
    if isinstance(val, str) and val.strip():
        try:
            dt = datetime.fromisoformat(val.replace("Z", "+00:00"))
            return int(dt.timestamp() * 1000)
        except Exception:
            return None
    return None


def scan_jsonl_agent_dirs(agent_stat: dict, dir_candidates: list[Path]) -> None:
    visited: set[Path] = set()
    for base in dir_candidates:
        if not base.exists():
            continue
        for fp in base.rglob("*"):
            if not fp.is_file() or fp.suffix.lower() not in (".jsonl", ".json") or fp in visited:
                continue
            if fp.stat().st_size > 25 * 1024 * 1024:
                continue
            visited.add(fp)
            try:
                text = fp.read_text(encoding="utf-8", errors="ignore")
            except Exception:
                continue
            lines = text.splitlines() if fp.suffix.lower() == ".jsonl" else [text]
            for line in lines:
                line_s = line.strip()
                if not line_s or ("google" not in line_s.lower() and "gemini" not in line_s.lower()):
                    continue
                try:
                    rec = json.loads(line_s)
                except Exception:
                    continue
                records = rec if isinstance(rec, list) else [rec]
                for item in records:
                    if not isinstance(item, dict):
                        continue
                    msg = item.get("message") if isinstance(item.get("message"), dict) else item
                    prov = (
                        msg.get("provider")
                        or msg.get("providerID")
                        or (msg.get("model") or {}).get("providerID")
                        if isinstance(msg.get("model"), dict)
                        else (msg.get("provider") or msg.get("providerID") or item.get("provider"))
                    )
                    pool_key = classify_google_pool(str(prov or ""))
                    if not pool_key:
                        continue
                    usage = msg.get("usage") or msg.get("tokens") or item.get("usage") or {}
                    if not isinstance(usage, dict):
                        continue
                    cache = usage.get("cache") if isinstance(usage.get("cache"), dict) else {}
                    inp = int(usage.get("input") or usage.get("inputTokens") or usage.get("prompt_tokens") or 0)
                    out = int(usage.get("output") or usage.get("outputTokens") or usage.get("completion_tokens") or 0)
                    reas = int(usage.get("reasoning") or usage.get("reasoningTokens") or 0)
                    cread = int(
                        cache.get("read")
                        or usage.get("cacheRead")
                        or usage.get("cacheReadTokens")
                        or usage.get("cache_read_input_tokens")
                        or 0
                    )
                    cwrite = int(cache.get("write") or usage.get("cacheWrite") or usage.get("cacheWriteTokens") or 0)
                    cost_val = usage.get("cost")
                    cost_num = float(cost_val.get("total") or 0.0) if isinstance(cost_val, dict) else float(cost_val or msg.get("cost") or 0.0)
                    m_raw = msg.get("model")
                    m_label = str(m_raw.get("id") or "gemini") if isinstance(m_raw, dict) else str(m_raw or item.get("model") or "gemini")
                    ts_ms = parse_timestamp_ms(msg.get("timestamp") or item.get("timestamp") or fp.stat().st_mtime)
                    add_turn_to_agent_stat(
                        agent_stat=agent_stat,
                        pool_key=pool_key,
                        session_key=fp.stem,
                        model_label=m_label,
                        inp=inp,
                        out=out,
                        reas=reas,
                        cread=cread,
                        cwrite=cwrite,
                        cost=cost_num,
                        ts_ms=ts_ms,
                    )


def format_ms(ts_ms: int | None) -> str:
    if not ts_ms:
        return ""
    try:
        return datetime.fromtimestamp(ts_ms / 1000.0).strftime("%Y-%m-%d %H:%M")
    except Exception:
        return ""


def collect_dual_pool_token_ledger() -> dict:
    home = Path.home()
    mac_app = home / "Library" / "Application Support"
    agent_dir_map: dict[str, list[Path]] = {
        "openclaw": [home / ".openclaw" / "agents", home / ".openclaw" / "sessions", mac_app / "openclaw"],
        "fx": [home / ".fx" / "sessions", home / ".local" / "share" / "fx", mac_app / "fx"],
        "pi": [home / ".pi" / "agent" / "sessions"],
        "omp": [home / ".omp" / "agent" / "sessions", home / ".omp" / "sessions"],
        "hermes": [home / ".hermes" / "sessions"],
        "amp": [home / ".local" / "share" / "amp", home / ".config" / "amp", mac_app / "amp"],
    }

    used_agents: list[dict] = []
    unused_agents: list[dict] = []
    grand_ultra = make_empty_pool_bucket()
    grand_api = make_empty_pool_bucket()

    for meta in SEVEN_OFFICIAL_AGENTS:
        st = init_agent_stat(meta)
        if meta["id"] == "opencode":
            scan_opencode_sqlite(st)
        else:
            scan_jsonl_agent_dirs(st, agent_dir_map.get(meta["id"], []))

        st["totalSessions"] = len(st["_all_sessions"])
        st["pools"]["ultra_plan"]["sessions"] = len(st["_session_sets"]["ultra_plan"])
        st["pools"]["api_key"]["sessions"] = len(st["_session_sets"]["api_key"])
        st["firstUsedAt"] = format_ms(st["firstUsedMs"])
        st["lastUsedAt"] = format_ms(st["lastUsedMs"])
        st["modelList"] = sorted(st["models"].values(), key=lambda x: x["totalTokens"], reverse=True)
        del st["models"]
        del st["_session_sets"]
        del st["_all_sessions"]

        if st["totalTokens"] > 0:
            used_agents.append(st)
            for k in ("turns", "sessions", "inputTokens", "outputTokens", "reasoningTokens", "cacheReadTokens", "cacheWriteTokens", "totalTokens"):
                grand_ultra[k] += st["pools"]["ultra_plan"][k]
                grand_api[k] += st["pools"]["api_key"][k]
            grand_ultra["estimatedUsd"] = round(grand_ultra["estimatedUsd"] + st["pools"]["ultra_plan"]["estimatedUsd"], 4)
            grand_api["estimatedUsd"] = round(grand_api["estimatedUsd"] + st["pools"]["api_key"]["estimatedUsd"], 4)
        else:
            unused_agents.append({"id": st["id"], "name": st["name"], "vendor": st["vendor"], "installed": st["installed"]})

    used_agents.sort(key=lambda a: (a["firstUsedMs"] or 9999999999999, -a["totalTokens"]))

    return {
        "scannedAt": datetime.now().strftime("%Y-%m-%d %H:%M:%S"),
        "grandTotalTokens": grand_ultra["totalTokens"] + grand_api["totalTokens"],
        "grandTotalTurns": grand_ultra["turns"] + grand_api["turns"],
        "grandTotalSessions": grand_ultra["sessions"] + grand_api["sessions"],
        "pools": {"ultra_plan": grand_ultra, "api_key": grand_api},
        "usedAgents": used_agents,
        "unusedAgents": unused_agents,
    }


def get_agents_catalog() -> dict:
    out = []
    for item in SEVEN_OFFICIAL_AGENTS:
        bin_path = shutil.which(item["binary"])
        out.append({**item, "installed": bin_path is not None, "binaryPath": bin_path or ""})
    return {"hostOs": detect_host_os(), "agents": out}


_AGY_USAGE_CACHE: dict = {"ts": 0.0, "data": None}
_AGY_USAGE_LOCK = threading.Lock()


def get_agy_quota_remaining(force_refresh: bool = False) -> dict:
    """Read official `agy usage --json` CLI output for 5-hour and weekly remaining quota percentages."""
    now = time.time()
    if not force_refresh and _AGY_USAGE_CACHE["data"] is not None and (now - _AGY_USAGE_CACHE["ts"]) < 60:
        return _AGY_USAGE_CACHE["data"]

    with _AGY_USAGE_LOCK:
        now = time.time()
        if not force_refresh and _AGY_USAGE_CACHE["data"] is not None and (now - _AGY_USAGE_CACHE["ts"]) < 60:
            return _AGY_USAGE_CACHE["data"]

        agy_bin = shutil.which("agy") or shutil.which("agy.exe")
        if not agy_bin:
            res = {"available": False}
            _AGY_USAGE_CACHE.update({"ts": now, "data": res})
            return res

        try:
            proc = subprocess.run(
                [agy_bin, "usage", "--json"],
                capture_output=True,
                text=True,
                encoding="utf-8",
                errors="ignore",
                timeout=12,
            )
            if proc.returncode == 0 and proc.stdout.strip():
                payload = json.loads(proc.stdout.strip())
                groups = (((payload.get("command") or {}).get("data") or {}).get("groups") or [])
                pct_5h = None
                pct_week = None
                for g in groups:
                    g_name = str(g.get("name") or "").lower()
                    if "gemini" in g_name or pct_5h is None:
                        for b in (g.get("buckets") or []):
                            win = str(b.get("window") or "").lower()
                            bid = str(b.get("id") or "").lower()
                            frac = b.get("remaining_fraction")
                            if isinstance(frac, (int, float)):
                                pct = int(round(max(0.0, min(1.0, float(frac))) * 100))
                                if win == "5h" or "5h" in bid:
                                    pct_5h = pct
                                elif win == "weekly" or "weekly" in bid:
                                    pct_week = pct
                        if "gemini" in g_name and (pct_5h is not None or pct_week is not None):
                            break
                if pct_5h is not None and pct_week is not None:
                    res = {"available": True, "fiveHourPct": pct_5h, "weeklyPct": pct_week}
                    _AGY_USAGE_CACHE.update({"ts": time.time(), "data": res})
                    return res
        except Exception:
            pass

        res = {"available": False}
        _AGY_USAGE_CACHE.update({"ts": time.time(), "data": res})
        return res


_API_KEY_STATUS_CACHE: dict = {"ts": 0.0, "data": None}


def mask_secret_key(raw_key: str) -> str:
    s = (raw_key or "").strip()
    if len(s) > 12:
        return f"{s[:6]}••••{s[-4:]}"
    return "••••••••" if s else ""


def get_api_key_status(force_refresh: bool = False) -> dict:
    """Check whether a Gemini API Key is already bound locally or inside OpenCode (returns masked preview only)."""
    local_file = get_local_api_key_path()
    if local_file.is_file():
        try:
            obj = json.loads(local_file.read_text(encoding="utf-8"))
            k = str(obj.get("apiKey") or "").strip()
            if k:
                return {"configured": True, "maskedKey": mask_secret_key(k), "source": "web_console"}
        except Exception:
            pass

    now = time.time()
    if not force_refresh and _API_KEY_STATUS_CACHE["data"] is not None and (now - _API_KEY_STATUS_CACHE["ts"]) < 30:
        return _API_KEY_STATUS_CACHE["data"]

    oc_bin = shutil.which("opencode") or shutil.which("opencode.cmd") or shutil.which("opencode.exe")
    if oc_bin:
        try:
            proc = subprocess.run(
                [oc_bin, "auth", "export", "--standalone"],
                capture_output=True,
                text=True,
                encoding="utf-8",
                errors="ignore",
                timeout=8,
            )
            if proc.returncode == 0 and proc.stdout.strip():
                items = json.loads(proc.stdout.strip())
                if isinstance(items, list):
                    for it in items:
                        if isinstance(it, dict) and it.get("integrationID") == "google":
                            val = it.get("value") or {}
                            k = str(val.get("key") or "").strip()
                            if k:
                                res = {"configured": True, "maskedKey": mask_secret_key(k), "source": "opencode"}
                                _API_KEY_STATUS_CACHE.update({"ts": time.time(), "data": res})
                                return res
        except Exception:
            pass

    res = {"configured": False, "maskedKey": "", "source": ""}
    _API_KEY_STATUS_CACHE.update({"ts": time.time(), "data": res})
    return res


def validate_candidate_api_key(candidate_key: str) -> dict:
    """Live-verify a candidate Gemini API Key against Google's endpoint before allowing save."""
    key = (candidate_key or "").strip()
    if len(key) < 16 or any(ch.isspace() for ch in key):
        return {"valid": False, "hasQuota": False, "error": "invalid_api_key"}

    url = f"https://generativelanguage.googleapis.com/v1beta/models/gemini-2.0-flash-lite:generateContent?key={urllib.parse.quote(key)}"
    body = json.dumps({"contents": [{"parts": [{"text": "1"}]}], "generationConfig": {"maxOutputTokens": 1}}).encode("utf-8")
    proxy_url = _detect_local_http_proxy()
    handlers = [urllib.request.ProxyHandler({"http": proxy_url, "https": proxy_url})] if proxy_url else []
    opener = urllib.request.build_opener(*handlers)
    req = urllib.request.Request(url, data=body, headers={"Content-Type": "application/json"}, method="POST")

    try:
        with opener.open(req, timeout=8) as resp:
            if 200 <= resp.status < 300:
                return {"valid": True, "hasQuota": True, "error": ""}
    except urllib.error.HTTPError as e:
        err_txt = ""
        try:
            err_txt = e.read().decode("utf-8", errors="ignore").lower()
        except Exception:
            pass
        if e.code in (400, 403) and any(w in err_txt for w in ("api_key_invalid", "api key not valid", "invalid argument", "unauthenticated", "permission_denied")):
            return {"valid": False, "hasQuota": False, "error": "invalid_api_key"}
        if e.code in (429, 402) or any(w in err_txt for w in ("spending cap", "spend cap", "quota", "resource_exhausted", "billing", "credit")):
            # Key authenticated successfully against the Google Cloud project; project is currently at spend/quota cap
            return {"valid": True, "hasQuota": False, "error": ""}
        return {"valid": False, "hasQuota": False, "error": "invalid_api_key"}
    except Exception:
        return {"valid": False, "hasQuota": False, "error": "network_error"}

    return {"valid": False, "hasQuota": False, "error": "invalid_api_key"}


def save_api_key_binding(raw_payload: dict) -> dict:
    """Verify candidate Gemini API Key live against Google; only persist & enable pool when valid."""
    key = str((raw_payload or {}).get("apiKey") or "").strip()
    ver = validate_candidate_api_key(key)
    if not ver["valid"]:
        return {"ok": False, "error": ver["error"] or "invalid_api_key"}

    key_path = get_local_api_key_path()
    key_path.parent.mkdir(parents=True, exist_ok=True)
    tmp_path = key_path.with_suffix(f".{os.getpid()}.tmp")
    payload = {
        "apiKey": key,
        "updatedAt": datetime.now(timezone.utc).astimezone().isoformat(timespec="seconds"),
    }
    tmp_path.write_text(json.dumps(payload, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
    try:
        os.chmod(tmp_path, 0o600)
    except Exception:
        pass
    os.replace(tmp_path, key_path)

    oc_synced = False
    oc_bin = shutil.which("opencode") or shutil.which("opencode.cmd") or shutil.which("opencode.exe")
    if oc_bin:
        try:
            exp = subprocess.run(
                [oc_bin, "auth", "export", "--standalone"],
                capture_output=True,
                text=True,
                encoding="utf-8",
                errors="ignore",
                timeout=8,
            )
            entries = json.loads(exp.stdout.strip()) if (exp.returncode == 0 and exp.stdout.strip()) else []
            if not isinstance(entries, list):
                entries = []
            updated_existing = False
            for it in entries:
                if isinstance(it, dict) and it.get("integrationID") == "google":
                    it["active"] = True
                    it["label"] = it.get("label") or "Gemini API key"
                    it["value"] = {"type": "key", "key": key}
                    updated_existing = True
                    break
            if not updated_existing:
                entries.append(
                    {
                        "id": f"cred_agy_{int(time.time())}",
                        "integrationID": "google",
                        "label": "Gemini API key",
                        "active": True,
                        "value": {"type": "key", "key": key},
                    }
                )
            imp = subprocess.run(
                [oc_bin, "auth", "import", "--standalone"],
                input=json.dumps(entries, ensure_ascii=False),
                capture_output=True,
                text=True,
                encoding="utf-8",
                errors="ignore",
                timeout=8,
            )
            oc_synced = imp.returncode == 0
        except Exception:
            pass

    masked = mask_secret_key(key)
    _API_KEY_STATUS_CACHE.update({"ts": time.time(), "data": {"configured": True, "maskedKey": masked, "source": "web_console"}})
    _API_KEY_QUOTA_CACHE.update({"ts": time.time(), "data": {"bound": True, "hasQuota": ver["hasQuota"], "invalidKey": False}})

    # Automatically enable api_key pool when a valid key is bound
    cur_pol = load_policy()
    for p in cur_pol.get("pools", []):
        if p.get("id") == "api_key":
            p["enabled"] = True
    saved_pol = save_policy(cur_pol)["policy"]
    return {"ok": True, "maskedKey": masked, "hasQuota": ver["hasQuota"], "opencodeSynced": oc_synced, "policy": saved_pol}


_API_KEY_QUOTA_CACHE: dict = {"ts": 0.0, "data": None}
_API_KEY_QUOTA_LOCK = threading.Lock()


def _subprocess_win_kwargs() -> dict:
    if os.name == "nt" and hasattr(subprocess, "CREATE_NO_WINDOW"):
        return {"creationflags": subprocess.CREATE_NO_WINDOW}
    return {}


def _resolve_raw_bound_api_key() -> str:
    local_file = get_local_api_key_path()
    if local_file.is_file():
        try:
            obj = json.loads(local_file.read_text(encoding="utf-8"))
            k = str(obj.get("apiKey") or "").strip()
            if k:
                return k
        except Exception:
            pass
    oc_bin = shutil.which("opencode") or shutil.which("opencode.cmd") or shutil.which("opencode.exe")
    if oc_bin:
        try:
            proc = subprocess.run(
                [oc_bin, "auth", "export", "--standalone"],
                capture_output=True,
                text=True,
                encoding="utf-8",
                errors="ignore",
                timeout=8,
                **_subprocess_win_kwargs(),
            )
            if proc.returncode == 0 and proc.stdout.strip():
                for it in json.loads(proc.stdout.strip()):
                    if isinstance(it, dict) and it.get("integrationID") == "google":
                        k = str(((it.get("value") or {}).get("key")) or "").strip()
                        if k:
                            return k
        except Exception:
            pass
    return ""


def _detect_local_http_proxy() -> str:
    for env_name in ("HTTPS_PROXY", "https_proxy", "HTTP_PROXY", "http_proxy", "ALL_PROXY"):
        val = (os.environ.get(env_name) or "").strip()
        if val.startswith("http://") or val.startswith("https://"):
            return val
    if os.name == "nt":
        try:
            import winreg
            with winreg.OpenKey(winreg.HKEY_CURRENT_USER, r"Software\Microsoft\Windows\CurrentVersion\Internet Settings") as key:
                enabled, _ = winreg.QueryValueEx(key, "ProxyEnable")
                server, _ = winreg.QueryValueEx(key, "ProxyServer")
                if int(enabled) == 1 and server:
                    m = re.search(r"(?:https=|http=|^)(?:https?://)?([^;:/\s]+):(\d+)", str(server).strip())
                    if m:
                        host, port = m.group(1), int(m.group(2))
                        with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as s:
                            s.settimeout(0.2)
                            if s.connect_ex((host, port)) == 0:
                                return f"http://{host}:{port}"
        except Exception:
            pass
    for port in (7890, 7897, 10808, 10809):
        try:
            with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as s:
                s.settimeout(0.2)
                if s.connect_ex(("127.0.0.1", port)) == 0:
                    return f"http://127.0.0.1:{port}"
        except Exception:
            pass
    return ""


def probe_api_key_quota(force_refresh: bool = False) -> dict:
    """Probe Gemini API with a 1-token lightweight call to determine whether quota/spend-cap is available."""
    now = time.time()
    if not force_refresh and _API_KEY_QUOTA_CACHE["data"] is not None and (now - _API_KEY_QUOTA_CACHE["ts"]) < 60:
        return _API_KEY_QUOTA_CACHE["data"]

    with _API_KEY_QUOTA_LOCK:
        now = time.time()
        if not force_refresh and _API_KEY_QUOTA_CACHE["data"] is not None and (now - _API_KEY_QUOTA_CACHE["ts"]) < 60:
            return _API_KEY_QUOTA_CACHE["data"]

        raw_key = _resolve_raw_bound_api_key()
        if not raw_key:
            res = {"bound": False, "hasQuota": None, "invalidKey": False}
            _API_KEY_QUOTA_CACHE.update({"ts": time.time(), "data": res})
            return res

        url = f"https://generativelanguage.googleapis.com/v1beta/models/gemini-2.0-flash-lite:generateContent?key={urllib.parse.quote(raw_key)}"
        body = json.dumps({"contents": [{"parts": [{"text": "1"}]}], "generationConfig": {"maxOutputTokens": 1}}).encode("utf-8")
        proxy_url = _detect_local_http_proxy()
        handlers = [urllib.request.ProxyHandler({"http": proxy_url, "https": proxy_url})] if proxy_url else []
        opener = urllib.request.build_opener(*handlers)
        req = urllib.request.Request(url, data=body, headers={"Content-Type": "application/json"}, method="POST")

        try:
            with opener.open(req, timeout=8) as resp:
                if 200 <= resp.status < 300:
                    res = {"bound": True, "hasQuota": True, "invalidKey": False}
                    _API_KEY_QUOTA_CACHE.update({"ts": time.time(), "data": res})
                    return res
        except urllib.error.HTTPError as e:
            err_txt = ""
            try:
                err_txt = e.read().decode("utf-8", errors="ignore").lower()
            except Exception:
                pass
            if e.code in (400, 403) and ("api_key_invalid" in err_txt or "api key not valid" in err_txt):
                res = {"bound": True, "hasQuota": False, "invalidKey": True}
            elif e.code in (429, 402) or any(w in err_txt for w in ("spending cap", "spend cap", "quota", "resource_exhausted", "billing", "credit")):
                res = {"bound": True, "hasQuota": False, "invalidKey": False}
            else:
                res = {"bound": True, "hasQuota": False, "invalidKey": False}
            _API_KEY_QUOTA_CACHE.update({"ts": time.time(), "data": res})
            return res
        except Exception:
            res = {"bound": True, "hasQuota": None, "invalidKey": False}
            _API_KEY_QUOTA_CACHE.update({"ts": time.time(), "data": res})
            return res

        res = {"bound": True, "hasQuota": None, "invalidKey": False}
        _API_KEY_QUOTA_CACHE.update({"ts": time.time(), "data": res})
        return res


_TP_MODELS_CACHE: dict = {"ts": 0.0, "data": None}
_TP_MODELS_LOCK = threading.Lock()
_FALLBACK_EFFORTS = {
    "gemini-4-neon": ["low", "medium", "high", "xhigh"],
    "gemini-4-carbon": ["low", "medium", "high"],
    "gemini-4-hydrogen": ["low", "medium", "high", "xhigh"],
    "gemini-3.5-flash-lite": ["minimal", "low", "medium", "high"],
    "gemini-flash-lite-latest": ["minimal", "low", "medium", "high"],
}


def _extract_opencode_binary_efforts(model_ids: list[str]) -> dict[str, list[str]]:
    """Inspect local OpenCode cached service binary (Windows/macOS/Linux) for exact per-model effort lists."""
    home = Path.home()
    candidates: list[Path] = []
    for cache_root in (home / ".cache" / "opencode", home / "Library" / "Caches" / "opencode"):
        if cache_root.is_dir():
            candidates.extend(sorted(cache_root.glob("opencode-service*"), key=lambda p: p.stat().st_mtime, reverse=True))
    if not candidates:
        return {}
    try:
        raw = candidates[0].read_bytes()
    except Exception:
        return {}

    found: dict[str, list[str]] = {}
    for mid in model_ids:
        pat = (re.escape(mid) + r'":\{capabilities:\{.{0,300}?effort:\[([^\]]+)\]').encode("utf-8")
        m = re.search(pat, raw)
        if m:
            items = [x.strip().strip('"').strip("'") for x in m.group(1).decode("utf-8", errors="ignore").split(",")]
            clean = [x for x in items if re.match(r"^[a-z0-9_-]+$", x)]
            if clean:
                found[mid] = clean
    return found


def get_third_party_models_state(force_refresh: bool = False) -> dict:
    """Live-check third-party agent login status and available Google AI Ultra models + thinking depths."""
    now = time.time()
    if not force_refresh and _TP_MODELS_CACHE["data"] is not None and (now - _TP_MODELS_CACHE["ts"]) < 45:
        return _TP_MODELS_CACHE["data"]

    with _TP_MODELS_LOCK:
        now = time.time()
        if not force_refresh and _TP_MODELS_CACHE["data"] is not None and (now - _TP_MODELS_CACHE["ts"]) < 45:
            return _TP_MODELS_CACHE["data"]

        oc_bin = shutil.which("opencode") or shutil.which("opencode.cmd") or shutil.which("opencode.exe")
        authed = False
        agent_name = ""

        if oc_bin:
            agent_name = "OpenCode"
            try:
                auth_proc = subprocess.run(
                    [oc_bin, "auth", "list"],
                    capture_output=True,
                    text=True,
                    encoding="utf-8",
                    errors="ignore",
                    timeout=8,
                    **_subprocess_win_kwargs(),
                )
                out_lower = (auth_proc.stdout or "").lower()
                if "google ai ultra" in out_lower and "stored" in out_lower:
                    authed = True
            except Exception:
                pass

        if not authed:
            # Check fallback auth state for other official agents (e.g. Pi / OpenClaw)
            pi_auth = Path.home() / ".pi" / "agent" / "auth.json"
            if pi_auth.is_file():
                try:
                    txt = pi_auth.read_text(encoding="utf-8", errors="ignore").lower()
                    if "google-ai-ultra" in txt or "google_ai_ultra" in txt:
                        authed = True
                        agent_name = "Pi"
                except Exception:
                    pass

        if not authed:
            res = {"authenticated": False, "agentName": agent_name, "models": []}
            _TP_MODELS_CACHE.update({"ts": time.time(), "data": res})
            return res

        model_ids: list[str] = []
        if oc_bin:
            try:
                m_proc = subprocess.run(
                    [oc_bin, "models"],
                    capture_output=True,
                    text=True,
                    encoding="utf-8",
                    errors="ignore",
                    timeout=10,
                    **_subprocess_win_kwargs(),
                )
                for line in (m_proc.stdout or "").splitlines():
                    s = line.strip()
                    if s.startswith("google-ai-plan/"):
                        mid = s.split("/", 1)[1].strip()
                        if mid and mid not in model_ids:
                            model_ids.append(mid)
            except Exception:
                pass

        if not model_ids:
            model_ids = ["gemini-4-neon", "gemini-4-carbon", "gemini-4-hydrogen", "gemini-3.5-flash-lite"]

        priority_order = {"gemini-4-neon": 0, "gemini-4-carbon": 1, "gemini-4-hydrogen": 2, "gemini-3.5-flash-lite": 3, "gemini-flash-lite-latest": 4}
        model_ids.sort(key=lambda x: (priority_order.get(x, 99), x))

        live_efforts = _extract_opencode_binary_efforts(model_ids)
        models_out = []
        for mid in model_ids:
            effs = live_efforts.get(mid) or _FALLBACK_EFFORTS.get(mid) or ["low", "medium", "high"]
            def_eff = "high" if "high" in effs else effs[-1]
            models_out.append({"id": mid, "efforts": effs, "defaultEffort": def_eff})

        res = {"authenticated": True, "agentName": agent_name, "source": "live_cli", "models": models_out}
        _TP_MODELS_CACHE.update({"ts": time.time(), "data": res})
        return res


_ULTRA_QUOTA_CACHE: dict = {"ts": 0.0, "data": None}
_ULTRA_QUOTA_LOCK = threading.Lock()


def _get_plan_cooldown_candidates() -> list[Path]:
    cands: list[Path] = []
    local_app = os.environ.get("LOCALAPPDATA")
    if local_app:
        cands.append(Path(local_app) / "opencode-visible-board" / "plan-quota-cooldown.json")
    home = Path.home()
    cands.append(home / "Library" / "Application Support" / "opencode-visible-board" / "plan-quota-cooldown.json")
    cands.append(home / ".cache" / "opencode-visible-board" / "plan-quota-cooldown.json")
    return cands


def classify_ultra_probe_output(returncode: int, combined_output: str, today_ymd: str = "") -> str:
    """Classify third-party direct probe output into deterministic UI status."""
    if returncode == 0:
        return "available"
    low = (combined_output or "").lower()
    if re.search(r"pilot.*ended|promotion.*ended|no longer available|discontinued|deprecated|\b410\b|model unavailable:\s*google-ai-plan|providermodelnotfounderror|not eligible for", low):
        return "pilot_ended"
    if re.search(r"sign-in expired|invalid_grant|invalid_dpop_proof|unauthenticated|asked to reconnect|token.*expired|re-authenticate|login required|\b401\b", low):
        return "auth_expired"
    if re.search(r"reached your monthly google ai ultra allowance|exceeded your current quota|provider\.quota|resource_exhausted|monthly allowance|rate-limited|quota exceeded|\b429\b", low):
        return "quota_exhausted"
    ymd = today_ymd or datetime.now().strftime("%Y-%m-%d")
    if ymd >= "2027-01-10" and re.search(r"\b403\b|\b404\b|forbidden|not found", low):
        return "pilot_ended"
    return "net_error"


def probe_ultra_plan_quota(force_refresh: bool = False) -> dict:
    """Live-check third-party agent direct channel status: available / not_logged_in / auth_expired / quota_exhausted / pilot_ended / net_error."""
    now = time.time()
    if not force_refresh and _ULTRA_QUOTA_CACHE["data"] is not None and (now - _ULTRA_QUOTA_CACHE["ts"]) < 60:
        return _ULTRA_QUOTA_CACHE["data"]

    with _ULTRA_QUOTA_LOCK:
        now = time.time()
        if not force_refresh and _ULTRA_QUOTA_CACHE["data"] is not None and (now - _ULTRA_QUOTA_CACHE["ts"]) < 60:
            return _ULTRA_QUOTA_CACHE["data"]

        tp_state = get_third_party_models_state(force_refresh=force_refresh)
        if not tp_state.get("authenticated"):
            res = {"status": "not_logged_in", "authenticated": False}
            _ULTRA_QUOTA_CACHE.update({"ts": time.time(), "data": res})
            return res

        today_str = datetime.now().strftime("%Y-%m-%d")
        cooldown_paths = _get_plan_cooldown_candidates()
        if not force_refresh:
            for cp in cooldown_paths:
                if cp.is_file():
                    try:
                        raw_cd = json.loads(cp.read_text(encoding="utf-8", errors="ignore"))
                        cd_date = str(raw_cd.get("date") or raw_cd.get("exhaustedDate") or raw_cd.get("cooldownDate") or "")[:10]
                        if not cd_date:
                            cd_date = datetime.fromtimestamp(cp.stat().st_mtime).strftime("%Y-%m-%d")
                        if cd_date == today_str:
                            res = {"status": "quota_exhausted", "authenticated": True, "source": "cooldown_cache"}
                            _ULTRA_QUOTA_CACHE.update({"ts": time.time(), "data": res})
                            return res
                    except Exception:
                        pass

        oc_bin = shutil.which("opencode") or shutil.which("opencode.cmd") or shutil.which("opencode.exe")
        if not oc_bin:
            res = {"status": "available", "authenticated": True, "source": "auth_file_only"}
            _ULTRA_QUOTA_CACHE.update({"ts": time.time(), "data": res})
            return res

        avail_ids = [m.get("id") for m in (tp_state.get("models") or []) if isinstance(m, dict)]
        if "gemini-3.5-flash-lite" in avail_ids:
            probe_model = "google-ai-plan/gemini-3.5-flash-lite#minimal"
        else:
            mv = str(load_policy().get("modelVariant") or "gemini-4-neon#high")
            probe_model = mv if mv.startswith("google-ai-plan/") else f"google-ai-plan/{mv}"

        env = os.environ.copy()
        proxy_url = _detect_local_http_proxy()
        if proxy_url:
            for k in ("HTTP_PROXY", "HTTPS_PROXY", "http_proxy", "https_proxy"):
                env[k] = proxy_url

        try:
            with tempfile.TemporaryDirectory(prefix="agy_ultra_probe_") as tmp_dir:
                proc = subprocess.run(
                    [oc_bin, "run", "--standalone", "--auto", "--archived", "--model", probe_model, "1"],
                    cwd=tmp_dir,
                    env=env,
                    stdin=subprocess.DEVNULL,
                    capture_output=True,
                    text=True,
                    encoding="utf-8",
                    errors="ignore",
                    timeout=18,
                    **_subprocess_win_kwargs(),
                )
            combined = f"{proc.stdout or ''}\n{proc.stderr or ''}"
            status = classify_ultra_probe_output(proc.returncode, combined, today_str)
            if status == "available":
                for cp in cooldown_paths:
                    try:
                        if cp.is_file():
                            cp.unlink()
                    except Exception:
                        pass
            res = {"status": status, "authenticated": status != "not_logged_in", "source": "live_probe"}
        except Exception:
            res = {"status": "net_error", "authenticated": True, "source": "probe_exception"}

        _ULTRA_QUOTA_CACHE.update({"ts": time.time(), "data": res})
        return res


HTML_PAGE = r"""<!DOCTYPE html>
<html>
<head>
<meta charset="UTF-8" />
<meta name="viewport" content="width=device-width, initial-scale=1.0" />
<title>AGY 隐藏额度开关</title>
<style>
  :root {
    --bg: #F8FAFC;
    --card: #FFFFFF;
    --subtle: #F1F5F9;
    --ink: #0F172A;
    --ink-2: #64748B;
    --muted: #94A3B8;
    --line: #E2E8F0;
    --blue: #2563EB;
    --blue-soft: #EFF6FF;
    --green: #059669;
    --green-soft: #ECFDF5;
    --amber: #D97706;
    --amber-soft: #FFFBEB;
    --red: #DC2626;
    --red-soft: #FEF2F2;
    --radius: 12px;
  }

  * { box-sizing: border-box; }

  body {
    margin: 0;
    background: var(--bg);
    color: var(--ink);
    font-family: "PingFang SC", "Hiragino Sans GB", "Microsoft YaHei UI", system-ui, -apple-system, sans-serif;
    font-size: 14px;
    -webkit-font-smoothing: antialiased;
  }

  .wrap {
    max-width: 680px;
    margin: 36px auto;
    padding: 0 16px;
  }

  html.clean-shot, html.clean-shot body {
    overflow: hidden !important;
    scrollbar-width: none !important;
  }
  html.clean-shot::-webkit-scrollbar, html.clean-shot body::-webkit-scrollbar {
    display: none !important;
    width: 0 !important;
    height: 0 !important;
  }
  html.clean-shot .wrap {
    margin: 22px auto;
  }

  /* Row 1: Brand Title on Left + Language Toggle on Far Right */
  .title-row {
    display: flex;
    align-items: center;
    justify-content: space-between;
    gap: 12px;
    margin-bottom: 14px;
  }

  .brand {
    font-size: 16px;
    font-weight: 760;
    letter-spacing: -0.01em;
    white-space: nowrap;
  }

  .lang-switch {
    display: inline-flex;
    background: var(--subtle);
    padding: 2px;
    border-radius: 8px;
    border: 1px solid var(--line);
    flex-shrink: 0;
  }

  .lang-btn {
    border: none;
    background: transparent;
    color: var(--ink-2);
    font-size: 12px;
    font-weight: 680;
    padding: 4px 10px;
    border-radius: 6px;
    cursor: pointer;
  }

  .lang-btn.active {
    background: var(--card);
    color: var(--blue);
    box-shadow: 0 1px 2px rgba(15, 23, 42, 0.06);
  }

  /* Row 2: Dedicated Main Menu Bar */
  .nav-row {
    margin-bottom: 18px;
  }

  .nav {
    display: flex;
    background: var(--subtle);
    padding: 4px;
    border-radius: 10px;
    gap: 4px;
  }

  .nav-btn {
    flex: 1;
    border: none;
    background: transparent;
    color: var(--ink-2);
    font-size: 13px;
    font-weight: 660;
    padding: 7px 12px;
    border-radius: 8px;
    cursor: pointer;
    transition: all 0.12s;
    white-space: nowrap;
    text-align: center;
  }

  .nav-btn:hover { color: var(--ink); }
  .nav-btn.active {
    background: var(--card);
    color: var(--ink);
    box-shadow: 0 1px 2px rgba(15, 23, 42, 0.08);
  }

  .panel { display: none; }
  .panel.active { display: block; }

  /* Tab 1: Guide */
  .guide-card {
    background: var(--card);
    border: 1px solid var(--line);
    border-radius: var(--radius);
    padding: 18px 20px;
  }

  .guide-sec { margin-bottom: 18px; }
  .guide-sec:last-child { margin-bottom: 0; }

  .guide-h {
    font-size: 14px;
    font-weight: 750;
    margin: 0 0 6px;
    color: var(--ink);
  }

  .guide-p {
    margin: 0;
    font-size: 13.5px;
    color: var(--ink-2);
    line-height: 1.6;
  }

  .guide-table-wrap { overflow-x: auto; margin-top: 8px; }

  .guide-table {
    width: 100%;
    border-collapse: collapse;
    font-size: 13px;
  }

  .guide-table th, .guide-table td {
    border: 1px solid var(--line);
    padding: 8px 11px;
    text-align: left;
  }

  .guide-table th {
    background: var(--bg);
    font-weight: 700;
    color: var(--ink);
  }

  .guide-link {
    color: var(--blue);
    text-decoration: none;
    font-weight: 700;
  }

  .guide-link:hover { text-decoration: underline; }

  /* Tab 2: Resource Pools — Prominent Blue Drag Prompt + 顺序 ①②③ */
  .drag-banner {
    font-size: 15.5px;
    font-weight: 750;
    color: var(--blue);
    background: var(--blue-soft);
    border: 1px solid #BFDBFE;
    padding: 10px 14px;
    border-radius: 10px;
    margin: 0 0 12px;
  }

  .usage-tip {
    font-size: 13px;
    color: var(--ink-2);
    margin: 0 0 12px 2px;
  }

  .pool-list {
    display: flex;
    flex-direction: column;
    gap: 8px;
  }

  .pool-item {
    background: var(--card);
    border: 1px solid var(--line);
    border-radius: var(--radius);
    cursor: grab;
    transition: border-color 0.12s, opacity 0.12s, box-shadow 0.12s;
  }

  .pool-item:active { cursor: grabbing; }
  .pool-item.off { opacity: 0.72; }
  .pool-item.drag-over { border-color: var(--blue); box-shadow: 0 0 0 3px rgba(37, 99, 235, 0.12); }

  .pool-bar {
    display: flex;
    align-items: center;
    justify-content: space-between;
    padding: 14px 16px;
    gap: 10px;
  }

  .pool-left {
    display: flex;
    align-items: center;
    gap: 9px;
    min-width: 0;
    flex-wrap: wrap;
  }

  .grip {
    user-select: none;
    color: var(--muted);
    font-size: 15px;
    padding: 0 2px;
  }

  .order-pill {
    font-size: 12px;
    font-weight: 750;
    padding: 2px 9px;
    border-radius: 999px;
    background: var(--subtle);
    color: var(--ink-2);
    flex-shrink: 0;
    white-space: nowrap;
  }

  .order-pill.on {
    background: var(--blue);
    color: #FFF;
  }

  .pool-name {
    font-size: 14.5px;
    font-weight: 680;
  }

  .quota-badge {
    font-size: 12px;
    font-weight: 600;
    color: var(--blue);
    background: var(--blue-soft);
    padding: 2px 8px;
    border-radius: 999px;
  }

  .model-badge {
    font-size: 11.5px;
    font-weight: 600;
    color: var(--ink-2);
    background: var(--subtle);
    padding: 2px 8px;
    border-radius: 999px;
  }

  .ok-mini-badge {
    font-size: 12px;
    font-weight: 680;
    color: var(--green);
    background: var(--green-soft);
    padding: 2px 8px;
    border-radius: 999px;
    white-space: nowrap;
  }

  .no-quota-badge {
    font-size: 12px;
    font-weight: 680;
    color: var(--red);
    background: var(--red-soft);
    padding: 2px 8px;
    border-radius: 999px;
    white-space: nowrap;
  }

  .warn-badge {
    font-size: 11.5px;
    font-weight: 650;
    color: var(--amber);
    background: var(--amber-soft);
    padding: 2px 8px;
    border-radius: 999px;
    white-space: nowrap;
  }

  .pool-note {
    font-size: 11.5px;
    color: var(--muted);
  }

  .pool-right {
    display: flex;
    align-items: center;
    gap: 7px;
    flex-shrink: 0;
  }

  .api-quota-box {
    display: inline-flex;
    align-items: center;
    gap: 4px;
  }

  .refresh-icon-btn {
    border: 1px solid var(--line);
    background: var(--card);
    color: var(--ink-2);
    width: 24px;
    height: 24px;
    border-radius: 50%;
    display: inline-flex;
    align-items: center;
    justify-content: center;
    cursor: pointer;
    padding: 0;
    transition: all 0.15s;
  }

  .refresh-icon-btn:hover {
    background: var(--blue-soft);
    color: var(--blue);
    border-color: #93C5FD;
  }

  @keyframes spin360 {
    from { transform: rotate(0deg); }
    to { transform: rotate(360deg); }
  }

  .refresh-icon-btn.spinning svg {
    animation: spin360 0.7s linear infinite;
  }

  .quiet-link, .quiet-btn {
    border: none;
    background: transparent;
    color: var(--ink-2);
    font-size: 12px;
    font-weight: 580;
    text-decoration: none;
    padding: 4px 8px;
    border-radius: 6px;
    cursor: pointer;
  }

  .quiet-link:hover, .quiet-btn:hover { background: var(--subtle); color: var(--blue); }

  .switch {
    position: relative;
    width: 40px;
    height: 22px;
    border-radius: 999px;
    border: none;
    background: #CBD5E1;
    cursor: pointer;
    padding: 0;
    transition: background 0.15s;
  }

  .switch::after {
    content: "";
    position: absolute;
    top: 2px;
    left: 2px;
    width: 18px;
    height: 18px;
    border-radius: 50%;
    background: #FFF;
    box-shadow: 0 1px 2px rgba(0,0,0,0.15);
    transition: transform 0.15s;
  }

  .switch.on { background: var(--green); }
  .switch.on::after { transform: translateX(18px); }

  .always-tag {
    font-size: 12px;
    font-weight: 650;
    color: var(--ink-2);
    background: var(--subtle);
    padding: 3px 9px;
    border-radius: 999px;
    border: none;
    cursor: default;
  }

  .drawer {
    display: none;
    padding: 16px 18px 18px 46px;
    border-top: 1px solid var(--subtle);
    font-size: 12.5px;
    color: var(--ink-2);
    cursor: default;
  }

  .drawer.open { display: block; }

  .opt-group { margin-bottom: 10px; }
  .opt-group:last-child { margin-bottom: 0; }

  .opt-head {
    display: flex;
    align-items: center;
    justify-content: space-between;
    font-size: 12px;
    font-weight: 680;
    color: var(--ink-2);
    margin-bottom: 6px;
  }

  .check-grid {
    display: flex;
    flex-wrap: wrap;
    gap: 6px;
  }

  .chk-option {
    display: inline-flex;
    align-items: center;
    gap: 5px;
    border: 1px solid var(--line);
    background: var(--bg);
    color: var(--ink);
    font-size: 12px;
    font-weight: 600;
    font-family: ui-monospace, "Cascadia Code", Consolas, monospace;
    padding: 5px 10px;
    border-radius: 7px;
    cursor: pointer;
    user-select: none;
    transition: all 0.12s;
  }

  .chk-option:hover { border-color: #93C5FD; }
  .chk-option.checked {
    background: var(--blue-soft);
    border-color: var(--blue);
    color: var(--blue);
    font-weight: 700;
  }

  .chk-box {
    width: 14px;
    height: 14px;
    border-radius: 4px;
    border: 1.5px solid var(--muted);
    display: inline-flex;
    align-items: center;
    justify-content: center;
    font-size: 10px;
    line-height: 1;
    color: transparent;
    background: #FFF;
  }

  .chk-option.checked .chk-box {
    border-color: var(--blue);
    background: var(--blue);
    color: #FFF;
  }

  .unauth-box {
    display: flex;
    align-items: center;
    justify-content: space-between;
    flex-wrap: wrap;
    gap: 10px;
    background: var(--amber-soft);
    border: 1px solid #FDE68A;
    color: var(--amber);
    padding: 9px 12px;
    border-radius: 8px;
    font-weight: 600;
  }

  .unauth-actions { display: flex; gap: 6px; }

  .key-bind-row {
    display: flex;
    align-items: center;
    gap: 8px;
    margin-bottom: 16px;
  }

  .key-input {
    flex: 1;
    min-width: 0;
    border: 1px solid var(--line);
    background: var(--bg);
    color: var(--ink);
    font-size: 12.5px;
    padding: 8px 11px;
    border-radius: 7px;
    outline: none;
  }

  .key-input:focus { border-color: var(--blue); background: #FFF; }
  .key-input.invalid { border-color: var(--red); background: var(--red-soft); }

  .key-err {
    display: none;
    color: var(--red);
    font-size: 12px;
    font-weight: 680;
    margin: -8px 0 14px;
  }

  .key-err.show { display: block; }

  .cap-hint {
    font-size: 12.5px;
    font-weight: 650;
    color: var(--red);
    line-height: 1.6;
    margin: 0 0 16px;
  }

  .links-inline {
    display: flex;
    flex-wrap: wrap;
    gap: 12px;
  }

  .links-inline a {
    color: var(--blue);
    text-decoration: none;
    font-size: 12px;
    font-weight: 600;
  }

  .links-inline a:hover { text-decoration: underline; }

  .foot-actions {
    display: flex;
    align-items: center;
    justify-content: space-between;
    margin-top: 14px;
  }

  .status-msg {
    font-size: 12.5px;
    color: var(--ink-2);
    margin-left: 6px;
  }

  .btn-save {
    border: none;
    background: var(--blue);
    color: #FFF;
    font-size: 13px;
    font-weight: 680;
    padding: 8px 18px;
    border-radius: 8px;
    cursor: pointer;
  }

  .btn-save.clean { background: var(--subtle); color: var(--muted); }
  .btn-save.saved { background: var(--green); color: #FFF; }

  /* Tab 3: Third-Party Agents */
  .pills {
    display: flex;
    flex-wrap: wrap;
    gap: 8px;
    margin-bottom: 20px;
  }

  .pill {
    border: 1px solid var(--line);
    background: var(--card);
    color: var(--ink-2);
    font-size: 12.5px;
    font-weight: 650;
    padding: 6px 12px;
    border-radius: 999px;
    cursor: pointer;
    display: inline-flex;
    align-items: center;
    gap: 5px;
  }

  .pill.active { background: var(--ink); color: #FFF; border-color: var(--ink); }
  .dot { width: 6px; height: 6px; border-radius: 50%; background: var(--green); }

  .os-row {
    display: flex;
    align-items: center;
    justify-content: space-between;
    margin-bottom: 12px;
  }

  .os-label {
    font-size: 12.5px;
    color: var(--ink-2);
    font-weight: 600;
  }

  .mini-seg {
    display: inline-flex;
    background: var(--subtle);
    padding: 3px;
    border-radius: 8px;
  }

  .mini-seg button {
    border: none;
    background: transparent;
    color: var(--ink-2);
    font-size: 12px;
    font-weight: 650;
    padding: 4px 11px;
    border-radius: 6px;
    cursor: pointer;
  }

  .mini-seg button.active { background: var(--card); color: var(--ink); box-shadow: 0 1px 2px rgba(0,0,0,0.06); }

  .tool-card {
    background: var(--card);
    border: 1px solid var(--line);
    border-radius: var(--radius);
    padding: 16px;
  }

  .tool-head {
    display: flex;
    align-items: center;
    justify-content: space-between;
    margin-bottom: 14px;
  }

  .tool-title { font-size: 15.5px; font-weight: 750; display: flex; align-items: center; gap: 8px; }
  .ok-tag { font-size: 11px; font-weight: 700; color: var(--green); background: var(--green-soft); padding: 2px 7px; border-radius: 999px; }

  .cmd-section { margin-bottom: 12px; }
  .cmd-section:last-child { margin-bottom: 0; }

  .cmd-top {
    display: flex;
    align-items: center;
    justify-content: space-between;
    font-size: 12px;
    color: var(--ink-2);
    font-weight: 650;
    margin-bottom: 6px;
  }

  .cmd-row {
    display: flex;
    align-items: center;
    justify-content: space-between;
    gap: 8px;
    background: var(--bg);
    border: 1px solid var(--line);
    border-radius: 8px;
    padding: 8px 10px;
  }

  .cmd-row code {
    font-family: ui-monospace, "Cascadia Code", Consolas, monospace;
    font-size: 12.5px;
    word-break: break-all;
  }

  .act-btn {
    border: 1px solid var(--line);
    background: var(--card);
    color: var(--ink);
    font-size: 12px;
    font-weight: 650;
    padding: 5px 11px;
    border-radius: 6px;
    cursor: pointer;
    white-space: nowrap;
  }

  .act-btn.blue { background: var(--blue); border-color: var(--blue); color: #FFF; }
  .act-btn.done { background: var(--green-soft); border-color: #6EE7B7; color: var(--green); }

  /* Tab 4: Usage Stats */
  .stats {
    display: grid;
    grid-template-columns: repeat(3, 1fr);
    gap: 8px;
    margin-bottom: 12px;
  }

  .stat-card {
    background: var(--card);
    border: 1px solid var(--line);
    border-radius: var(--radius);
    padding: 13px 14px;
  }

  .stat-k { font-size: 12px; color: var(--ink-2); margin-bottom: 4px; }
  .stat-v {
    font-size: 21px;
    font-weight: 780;
    font-family: inherit;
    font-variant-numeric: tabular-nums;
  }
  .tok-unit {
    font-size: 11.5px;
    font-weight: 550;
    color: var(--muted);
    margin-left: 4px;
    letter-spacing: 0;
  }
  .tok-unit-sm {
    font-size: 11px;
    font-weight: 520;
    color: var(--muted);
    margin-left: 3px;
  }
  .stat-s {
    font-size: 11.5px;
    color: var(--muted);
    margin-top: 2px;
    font-variant-numeric: tabular-nums;
  }

  .u-item {
    background: var(--card);
    border: 1px solid var(--line);
    border-radius: var(--radius);
    margin-bottom: 8px;
  }

  .u-bar {
    display: flex;
    align-items: center;
    justify-content: space-between;
    padding: 12px 15px;
  }

  .u-total {
    font-family: inherit;
    font-weight: 740;
    font-variant-numeric: tabular-nums;
  }

  .u-more {
    display: none;
    padding: 10px 15px 12px;
    border-top: 1px solid var(--subtle);
    font-size: 12px;
    color: var(--ink-2);
    line-height: 1.7;
    font-variant-numeric: tabular-nums;
  }

  .u-more.open { display: block; }

  /* Shared Concise GitHub Star Footer across all 4 tabs */
  .star-footer {
    margin-top: 22px;
    padding-top: 14px;
    border-top: 1px solid var(--line);
    display: flex;
    align-items: center;
    justify-content: center;
    gap: 10px;
    font-size: 12.5px;
    color: var(--ink-2);
    flex-wrap: wrap;
  }

  .star-cta {
    display: inline-flex;
    align-items: center;
    gap: 5px;
    background: var(--amber-soft);
    color: #B45309;
    border: 1px solid #FCD34D;
    font-size: 12px;
    font-weight: 700;
    padding: 4px 12px;
    border-radius: 999px;
    text-decoration: none;
    transition: all 0.14s;
  }

  .star-cta:hover {
    background: #FEF3C7;
    border-color: #F59E0B;
  }

  @media (max-width: 600px) {
    .wrap { margin: 18px auto; }
    .nav { overflow-x: auto; }
    .nav-btn { padding: 6px 8px; font-size: 12px; }
    .stats { grid-template-columns: 1fr; }
    .drawer { padding-left: 16px; }
    .pool-bar { flex-wrap: wrap; }
  }
</style>
</head>
<body>
  <div class="wrap">
    <!-- Row 1: Brand Title + Far-Right Language Toggle -->
    <header class="title-row" data-testid="title-row">
      <div class="brand" id="brandTitle"></div>
      <div class="lang-switch" role="group" aria-label="Language" data-testid="lang-switch">
        <button type="button" class="lang-btn" id="langZh" data-testid="lang-zh">中文</button>
        <button type="button" class="lang-btn" id="langEn" data-testid="lang-en">EN</button>
      </div>
    </header>

    <!-- Row 2: Dedicated Main Menu Bar (Tab 1 = 使用说明) -->
    <div class="nav-row" data-testid="nav-row">
      <nav class="nav" role="tablist">
        <button type="button" class="nav-btn active" data-tab="guide" data-testid="nav-tab-guide" role="tab"></button>
        <button type="button" class="nav-btn" data-tab="priority" data-testid="nav-tab-priority" role="tab"></button>
        <button type="button" class="nav-btn" data-tab="agents" data-testid="nav-tab-agents" role="tab"></button>
        <button type="button" class="nav-btn" data-tab="tokens" data-testid="nav-tab-tokens" role="tab"></button>
      </nav>
    </div>

    <!-- TAB 1: Guide -->
    <section id="panel-guide" class="panel active" data-testid="panel-guide">
      <div class="guide-card" id="guideContent"></div>
    </section>

    <!-- TAB 2: Resource Pools -->
    <section id="panel-priority" class="panel">
      <div class="drag-banner" id="dragTip" data-testid="drag-tip"></div>
      <div class="pool-list" id="poolList" data-testid="pool-card-list"></div>
      <div class="foot-actions">
        <div>
          <button type="button" class="quiet-btn" id="resetBtn" data-testid="reset-default-btn"></button>
          <span class="status-msg" id="statusMsg" data-testid="status-toast"></span>
        </div>
        <button type="button" class="btn-save clean" id="saveBtn" data-testid="save-policy-btn"></button>
      </div>
    </section>

    <!-- TAB 3: Third-Party Agents -->
    <section id="panel-agents" class="panel">
      <div class="pills" id="agentPills" data-testid="agent-pills"></div>
      <div class="os-row" id="osRow" data-testid="os-row">
        <span class="os-label" id="osLabel"></span>
        <div class="mini-seg">
          <button type="button" id="osWin" data-testid="os-btn-win">Windows</button>
          <button type="button" id="osMac" data-testid="os-btn-mac">macOS</button>
        </div>
      </div>
      <div id="agentStage" data-testid="agents-grid"></div>
    </section>

    <!-- TAB 4: Usage Stats -->
    <section id="panel-tokens" class="panel">
      <p class="usage-tip" id="usageTip" data-testid="usage-tip"></p>
      <div class="stats" id="kpiGrid" data-testid="token-kpi-grid"></div>
      <div id="usageList" data-testid="used-agents-ledger-list"></div>
    </section>

    <!-- Shared Footer across all 4 tabs -->
    <footer class="star-footer" id="starFooter" data-testid="star-footer">
      <span id="starText"></span>
      <a class="star-cta" id="starLink" data-testid="star-github-link" href="https://github.com/hongsedaima/agy-hidden-quota" target="_blank" rel="noopener noreferrer"></a>
    </footer>
  </div>

<script>
  const CIRCLED_NUMS = ["①", "②", "③", "④"];

  const I18N = {
    zh: {
      brand: "⚡ AGY 隐藏额度开关",
      tabs: { guide: "使用说明", priority: "资源池配置", agents: "第三方Agent", tokens: "用量统计" },
      dragTip: "↕ 上下拖动对资源池进行排序，排在上面的资源优先使用。",
      orderLabel: (idx) => `顺序 ${CIRCLED_NUMS[idx] || (idx + 1)}`,
      pools: {
        ultra_plan: "第三方Agent直连",
        api_key: "API KEY 赠金",
        agy_native: "AGY 自有额度"
      },
      agyAvail: (h, w) => `可用：5小时${h}%、本周${w}%`,
      holdNote: "排在 AGY 后·留存不用",
      settings: "设置",
      alwaysOn: "常驻",
      defaultModel: "默认模型（现场读取）",
      thinkingDepth: "思考深度",
      refreshModels: "↻ 刷新读取",
      loadingModels: "正在读取本地工具模型...",
      unauthMsg: "检测到第三方工具尚未登录，请先完成授权登录。",
      expiredMsg: "检测到 7 天登录授权已到期，请重新登录续期。",
      pilotEndedMsg: "官方第三方直连试点已结束或通道已停用，请改用下方 API KEY 赠金或 AGY 自有额度。",
      quotaExhaustedBanner: "检测到当月第三方直连赠送额度已用尽，任务会自动顺延至下一顺位资源池。",
      notloggedBadge: "未登录",
      ultraExpiredBadge: "登录过期",
      ultraPilotEndedBadge: "通道已停用",
      ultraNetErrBadge: "连接失败",
      goLogin: "去登录 →",
      recheckLogin: "重新检测",
      apiHasQuota: "有额度",
      apiNoQuota: "无额度",
      apiChecking: "检测中",
      apiNoKey: "未绑 Key",
      apiInvalidKey: "Key 无效",
      apiRefreshTitle: "点击立即刷新额度状态",
      keyPlaceholderBound: (m) => `已绑定 (${m})，粘贴新 API Key 可覆盖`,
      keyPlaceholderEmpty: "在此直接粘贴 AI Studio API Key",
      bindKeyBtn: "验证并保存",
      bindingKey: "验证中...",
      keySaved: "✓ 验证通过已保存",
      keyInvalidErr: "❌ API Key 验证无效，未能通过 Google 接口校验，未保存。",
      keyNetErr: "❌ 无法连接验证接口，未保存，请检查网络或代理。",
      capNotice: "防超支提示：请在官方「设消费封顶」将月度上限设为不超过当月赠金额度。",
      claimCredits: "领赠金 ↗",
      getApiKey: "拿 API Key ↗",
      setCap: "设消费封顶 ↗",
      checkBal: "查余额 ↗",
      reset: "恢复默认",
      save: "保存",
      active: "已生效",
      saving: "保存中",
      saved: "✓ 已生效",
      saveFail: "保存失败",
      clickSaveHint: "点右侧保存生效",
      osLabel: "命令行系统",
      installed: "已安装",
      website: "官网 ↗",
      stepInstall: "1. 安装",
      stepLogin: "2. 登录",
      ultraKeyless: "Ultra 免 Key",
      apiKeyMode: "API Key",
      copy: "复制",
      copied: "已复制",
      installBtn: "安装",
      starting: "启动中",
      started: "已启动",
      copyFallback: "请复制",
      kpiTotal: "合计",
      kpiAgent: "第三方Agent",
      kpiApi: "API 赠金",
      usageTip: "仅统计使用本项目免费薅到的额度，不含AGY默认套餐额度。",
      sessions: "会话",
      deducted: "抵扣",
      details: "明细",
      detailUltra: "Ultra 直连",
      detailApi: "API 赠金",
      inTok: "输入",
      outTok: "输出",
      cacheTok: "缓存",
      starPrompt: "觉得好用？回 GitHub 点亮一颗 Star 支持持续更新",
      starBtn: "⭐ 去点 Star ↗",
      guideHtml: `
        <div class="guide-sec">
          <h2 class="guide-h">1. 能干什么</h2>
          <p class="guide-p">挖掘出自己 AGY 套餐额度之外的隐藏额度。</p>
        </div>
        <div class="guide-sec">
          <h2 class="guide-h">2. 有哪些额度</h2>
          <div class="guide-table-wrap">
            <table class="guide-table">
              <thead>
                <tr>
                  <th>资源池</th>
                  <th>Google AI Ultra</th>
                  <th>Google AI Pro</th>
                  <th>配置方法</th>
                </tr>
              </thead>
              <tbody>
                <tr>
                  <td><a class="guide-link" data-testid="guide-link-ultra" href="https://ai.dev/connect" target="_blank" rel="noopener noreferrer">第三方Agent直连 ↗</a></td>
                  <td>✅ 可用（试点至 2027.01.09）</td>
                  <td>—</td>
                  <td><strong>绑定第三方Agent</strong></td>
                </tr>
                <tr>
                  <td><a class="guide-link" data-testid="guide-link-api" href="https://developers.google.com/program/plans-and-pricing" target="_blank" rel="noopener noreferrer">API KEY 赠金 ↗</a></td>
                  <td>✅ 可用（$40 或 $100/月）</td>
                  <td>✅ 可用（$10/月）</td>
                  <td><strong>绑定API KEY</strong></td>
                </tr>
                <tr>
                  <td><strong>AGY 自有额度</strong></td>
                  <td>✅ 可用</td>
                  <td>✅ 可用</td>
                  <td>客户端自带</td>
                </tr>
              </tbody>
            </table>
          </div>
        </div>
        <div class="guide-sec">
          <h2 class="guide-h">3. 怎么用</h2>
          <p class="guide-p">领取资源（人工） → 配置绑定 → 拖动排序，Agent 自动调用。</p>
        </div>
      `
    },
    en: {
      brand: "⚡ AGY Hidden Quota Switch",
      tabs: { guide: "Guide", priority: "Resource Pools", agents: "3P Agents", tokens: "Usage" },
      dragTip: "↕ Drag up or down to reorder resource pools. Higher pools are used first.",
      orderLabel: (idx) => `Order ${CIRCLED_NUMS[idx] || (idx + 1)}`,
      pools: {
        ultra_plan: "Third-Party Agent Direct",
        api_key: "API KEY Credits",
        agy_native: "AGY Native Quota"
      },
      agyAvail: (h, w) => `Available: 5h ${h}%, Weekly ${w}%`,
      holdNote: "Below AGY · Preserved",
      settings: "Settings",
      alwaysOn: "Always On",
      defaultModel: "Default Model (Live Read)",
      thinkingDepth: "Thinking Depth",
      refreshModels: "↻ Refresh",
      loadingModels: "Reading models from local agent...",
      unauthMsg: "Third-party agent is not signed in yet. Please sign in first.",
      expiredMsg: "7-day sign-in authorization has expired. Please sign in again to renew.",
      pilotEndedMsg: "Official third-party direct pilot has ended or channel is discontinued. Use API KEY Credits or AGY Native Quota below.",
      quotaExhaustedBanner: "Monthly third-party direct allowance is exhausted. Tasks will automatically fall back to the next pool.",
      notloggedBadge: "Not signed in",
      ultraExpiredBadge: "Auth Expired",
      ultraPilotEndedBadge: "Discontinued",
      ultraNetErrBadge: "Offline",
      goLogin: "Sign In →",
      recheckLogin: "Re-check",
      apiHasQuota: "Available",
      apiNoQuota: "No Quota",
      apiChecking: "Checking",
      apiNoKey: "No Key",
      apiInvalidKey: "Invalid Key",
      apiRefreshTitle: "Click to refresh quota status now",
      keyPlaceholderBound: (m) => `Bound (${m}) — paste a new API Key to replace`,
      keyPlaceholderEmpty: "Paste your AI Studio API Key directly here",
      bindKeyBtn: "Verify & Save",
      bindingKey: "Verifying...",
      keySaved: "✓ Verified & Saved",
      keyInvalidErr: "❌ Invalid API Key — failed Google API verification, not saved.",
      keyNetErr: "❌ Verification request failed — check network/proxy, not saved.",
      capNotice: "Overage protection: Set your official AI Studio Monthly Spend Cap at or below your monthly credit.",
      claimCredits: "Claim Credits ↗",
      getApiKey: "Get API Key ↗",
      setCap: "Set Spend Cap ↗",
      checkBal: "Check Balance ↗",
      reset: "Reset",
      save: "Save",
      active: "Active",
      saving: "Saving",
      saved: "✓ Saved",
      saveFail: "Save failed",
      clickSaveHint: "Click Save to apply",
      osLabel: "Terminal OS",
      installed: "Installed",
      website: "Website ↗",
      stepInstall: "1. Install",
      stepLogin: "2. Sign In",
      ultraKeyless: "Ultra Keyless",
      apiKeyMode: "API Key",
      copy: "Copy",
      copied: "Copied",
      installBtn: "Install",
      starting: "Starting",
      started: "Launched",
      copyFallback: "Copy cmd",
      kpiTotal: "Total",
      kpiAgent: "Third-Party Agent",
      kpiApi: "API Credits",
      usageTip: "Only counts free bonus quota unlocked via this project, excluding built-in AGY plan quota.",
      sessions: "sessions",
      deducted: "Credits used",
      details: "Details",
      detailUltra: "Ultra Direct",
      detailApi: "API Credits",
      inTok: "In",
      outTok: "Out",
      cacheTok: "Cache",
      starPrompt: "Find this useful? Star it on GitHub to support future updates",
      starBtn: "⭐ Star on GitHub ↗",
      guideHtml: `
        <div class="guide-sec">
          <h2 class="guide-h">1. What It Does</h2>
          <p class="guide-p">Unlock hidden official quotas beyond your built-in AGY plan allowance.</p>
        </div>
        <div class="guide-sec">
          <h2 class="guide-h">2. Available Quota Pools</h2>
          <div class="guide-table-wrap">
            <table class="guide-table">
              <thead>
                <tr>
                  <th>Resource Pool</th>
                  <th>Google AI Ultra</th>
                  <th>Google AI Pro</th>
                  <th>Method</th>
                </tr>
              </thead>
              <tbody>
                <tr>
                  <td><a class="guide-link" data-testid="guide-link-ultra" href="https://ai.dev/connect" target="_blank" rel="noopener noreferrer">Third-Party Agent Direct ↗</a></td>
                  <td>✅ Available (Pilot thru Jan 9, 2027)</td>
                  <td>—</td>
                  <td><strong>Bind Third-Party Agent</strong></td>
                </tr>
                <tr>
                  <td><a class="guide-link" data-testid="guide-link-api" href="https://developers.google.com/program/plans-and-pricing" target="_blank" rel="noopener noreferrer">API KEY Credits ↗</a></td>
                  <td>✅ Available ($40 or $100/mo)</td>
                  <td>✅ Available ($10/mo)</td>
                  <td><strong>Bind API KEY</strong></td>
                </tr>
                <tr>
                  <td><strong>AGY Native Quota</strong></td>
                  <td>✅ Available</td>
                  <td>✅ Available</td>
                  <td>Built-in</td>
                </tr>
              </tbody>
            </table>
          </div>
        </div>
        <div class="guide-sec">
          <h2 class="guide-h">3. How to Use</h2>
          <p class="guide-p">Claim resources (manual) → Configure &amp; bind → Drag to sort, and Agent calls automatically.</p>
        </div>
      `
    }
  };

  const REFRESH_SVG = `<svg width="13" height="13" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.4" stroke-linecap="round" stroke-linejoin="round"><path d="M21 12a9 9 0 1 1-2.64-6.36"/><polyline points="21 3 21 9 15 9"/></svg>`;

  function detectBrowserLang() {
    const manual = sessionStorage.getItem("agy_lang_manual");
    if (manual === "zh" || manual === "en") return manual;
    const list = (navigator.languages && navigator.languages.length) ? navigator.languages : [navigator.language || ""];
    for (const item of list) {
      if (!item) continue;
      return String(item).toLowerCase().startsWith("zh") ? "zh" : "en";
    }
    return "en";
  }

  let lang = detectBrowserLang();
  let state = { modelVariant: "gemini-4-neon#high", pools: [] };
  let agyUsage = null;
  let tpModelsState = null;
  let ultraQuotaState = { loading: true, status: "checking" };
  let apiKeyStatus = { configured: false, maskedKey: "" };
  let apiQuotaState = { loading: true, bound: false, hasQuota: null, invalidKey: false };
  let dirty = false;
  let statusKey = "";
  let openDrawerId = null;
  let agents = [];
  let curAgentId = "opencode";
  let curOs = "win";
  let curLogin = "ultra";
  let ledger = null;
  let openUsage = {};
  let dragIdx = null;

  function t() { return I18N[lang]; }

  function parseModelVariant(mv) {
    const raw = String(mv || "gemini-4-neon#high");
    if (raw.includes("#")) {
      const [m, eff] = raw.split("#", 2);
      return { model: m, effort: eff };
    }
    return { model: raw, effort: "high" };
  }

  function fmt(n) {
    const v = Number(n || 0);
    if (lang === "en") {
      if (v >= 1e9) return (v / 1e9).toFixed(1) + "B";
      if (v >= 1e6) return (v / 1e6).toFixed(1) + "M";
      if (v >= 1e3) return (v / 1e3).toFixed(1) + "K";
      return v.toLocaleString("en-US");
    }
    if (v >= 1e8) return (v / 1e8).toFixed(1) + " 亿";
    if (v >= 1e4) return (v / 1e4).toFixed(1) + " 万";
    return v.toLocaleString("zh-CN");
  }

  async function copy(txt, btn) {
    try {
      await navigator.clipboard.writeText(txt);
    } catch (_) {
      const ta = document.createElement("textarea");
      ta.value = txt; document.body.appendChild(ta); ta.select(); document.execCommand("copy"); ta.remove();
    }
    btn.classList.add("done");
    btn.textContent = t().copied;
    setTimeout(() => { btn.classList.remove("done"); btn.textContent = t().copy; }, 1200);
  }

  function switchTab(tab) {
    document.querySelectorAll(".nav-btn").forEach(x => x.classList.toggle("active", x.dataset.tab === tab));
    document.querySelectorAll(".panel").forEach(p => p.classList.toggle("active", p.id === `panel-${tab}`));
    if (tab === "tokens" && !ledger) loadTokens();
  }

  document.querySelectorAll(".nav-btn").forEach(b => {
    b.addEventListener("click", () => switchTab(b.dataset.tab));
  });

  function setLang(nextLang, isManual = true) {
    lang = nextLang === "en" ? "en" : "zh";
    if (isManual) sessionStorage.setItem("agy_lang_manual", lang);
    document.documentElement.lang = lang === "en" ? "en" : "zh-CN";
    document.getElementById("langZh").classList.toggle("active", lang === "zh");
    document.getElementById("langEn").classList.toggle("active", lang === "en");
    renderAll();
  }

  document.getElementById("langZh").addEventListener("click", () => setLang("zh", true));
  document.getElementById("langEn").addEventListener("click", () => setLang("en", true));

  function computeChain(pools) {
    let agySeen = false, n = 0;
    return pools.map((p, i) => {
      const on = p.id === "agy_native" ? true : Boolean(p.enabled);
      if (!on) return { ...p, i, mode: "off", order: null };
      if (agySeen) return { ...p, i, mode: "hold", order: null };
      n += 1;
      if (p.id === "agy_native") agySeen = true;
      return { ...p, i, mode: "on", order: n };
    });
  }

  function markDirty(flag, key = "") {
    dirty = flag;
    statusKey = key;
    syncSaveBar();
  }

  function syncSaveBar() {
    const L = t();
    const btn = document.getElementById("saveBtn");
    document.getElementById("resetBtn").textContent = L.reset;
    document.getElementById("statusMsg").textContent = statusKey ? (L[statusKey] || "") : "";
    if (!btn.classList.contains("saved")) {
      btn.className = dirty ? "btn-save" : "btn-save clean";
      btn.textContent = dirty ? L.save : L.active;
    }
  }

  function move(from, to) {
    if (to < 0 || to >= state.pools.length || from === to) return;
    const arr = [...state.pools];
    const [m] = arr.splice(from, 1);
    arr.splice(to, 0, m);
    state.pools = arr;
    markDirty(true);
    renderPools();
  }

  async function loadThirdPartyModels(forceRefresh = false) {
    const url = `/api/third-party-models?refresh=${forceRefresh ? "1" : "0"}`;
    try {
      const r = await fetch(url, { cache: "no-store" });
      tpModelsState = await r.json();
    } catch (_) {
      tpModelsState = { authenticated: false };
    }
    renderPools();
  }

  async function refreshUltraQuota(forceRefresh = false) {
    ultraQuotaState = { ...ultraQuotaState, loading: true };
    renderPools();
    try {
      const r = await fetch(`/api/ultra-plan-quota?refresh=${forceRefresh ? "1" : "0"}`, { cache: "no-store" });
      const d = await r.json();
      ultraQuotaState = {
        loading: false,
        status: d.status || (d.authenticated ? "available" : "not_logged_in")
      };
    } catch (_) {
      ultraQuotaState = {
        loading: false,
        status: (tpModelsState && tpModelsState.authenticated) ? "net_error" : "not_logged_in"
      };
    }
    renderPools();
  }

  async function loadApiKeyStatus() {
    try {
      const r = await fetch("/api/api-key-status", { cache: "no-store" });
      apiKeyStatus = await r.json();
    } catch (_) {
      apiKeyStatus = { configured: false, maskedKey: "" };
    }
    renderPools();
  }

  async function refreshApiQuota(forceRefresh = false) {
    apiQuotaState = { ...apiQuotaState, loading: true };
    renderPools();
    try {
      const r = await fetch(`/api/api-key-quota?refresh=${forceRefresh ? "1" : "0"}`, { cache: "no-store" });
      const d = await r.json();
      apiQuotaState = {
        loading: false,
        bound: Boolean(d.bound),
        hasQuota: d.hasQuota,
        invalidKey: Boolean(d.invalidKey),
        remainingText: d.remainingText || ""
      };
    } catch (_) {
      apiQuotaState = { loading: false, bound: Boolean(apiKeyStatus.configured), hasQuota: null, invalidKey: false };
    }
    renderPools();
  }

  function buildUltraDrawerHtml(L) {
    if (!tpModelsState) {
      return `<div>${L.loadingModels}</div>`;
    }
    if (ultraQuotaState.status === "pilot_ended") {
      return `
        <div class="unauth-box" data-testid="ultra-pilot-ended-box">
          <span style="color:var(--red);font-weight:650;">${L.pilotEndedMsg}</span>
          <div class="unauth-actions">
            <button type="button" class="act-btn" data-act="recheck-auth" data-testid="ultra-recheck-btn">${L.recheckLogin}</button>
          </div>
        </div>
      `;
    }
    if (ultraQuotaState.status === "auth_expired" || !tpModelsState.authenticated || !tpModelsState.models || !tpModelsState.models.length) {
      const msg = ultraQuotaState.status === "auth_expired" ? L.expiredMsg : L.unauthMsg;
      return `
        <div class="unauth-box" data-testid="ultra-unauth-box">
          <span>${msg}</span>
          <div class="unauth-actions">
            <button type="button" class="act-btn" data-act="recheck-auth" data-testid="ultra-recheck-btn">${L.recheckLogin}</button>
            <button type="button" class="act-btn blue" data-act="goto-login" data-testid="ultra-goto-login-btn">${L.goLogin}</button>
          </div>
        </div>
      `;
    }

    const quotaNoticeHtml = ultraQuotaState.status === "quota_exhausted"
      ? `<p class="cap-hint" style="margin-top:0;margin-bottom:12px;" data-testid="ultra-exhausted-banner">${L.quotaExhaustedBanner}</p>`
      : "";

    const cur = parseModelVariant(state.modelVariant);
    const matchedModel = tpModelsState.models.find(m => m.id === cur.model) || tpModelsState.models[0];
    const validEfforts = (matchedModel.efforts && matchedModel.efforts.length) ? matchedModel.efforts : ["low", "medium", "high"];
    const curEffort = validEfforts.includes(cur.effort) ? cur.effort : (matchedModel.defaultEffort || validEfforts[validEfforts.length - 1]);

    const modelOptionsHtml = tpModelsState.models.map(m => {
      const checked = m.id === matchedModel.id;
      return `
        <button type="button" class="chk-option ${checked ? "checked" : ""}" data-select-model="${m.id}" data-testid="chk-model-${m.id}" role="checkbox" aria-checked="${checked}">
          <span class="chk-box">✓</span>
          <span>${m.id}</span>
        </button>
      `;
    }).join("");

    const effortOptionsHtml = validEfforts.map(eff => {
      const checked = eff === curEffort;
      return `
        <button type="button" class="chk-option ${checked ? "checked" : ""}" data-select-effort="${eff}" data-testid="chk-effort-${eff}" role="checkbox" aria-checked="${checked}">
          <span class="chk-box">✓</span>
          <span>${eff}</span>
        </button>
      `;
    }).join("");

    return `
      ${quotaNoticeHtml}
      <div class="opt-group" data-testid="ultra-model-picker">
        <div class="opt-head">
          <span>${L.defaultModel}</span>
          <button type="button" class="quiet-btn" data-act="refresh-models" data-testid="refresh-tp-models-btn">${L.refreshModels}</button>
        </div>
        <div class="check-grid">${modelOptionsHtml}</div>
      </div>
      <div class="opt-group" data-testid="ultra-effort-picker">
        <div class="opt-head"><span>${L.thinkingDepth}</span></div>
        <div class="check-grid">${effortOptionsHtml}</div>
      </div>
    `;
  }

  function renderPools() {
    const L = t();
    document.getElementById("dragTip").textContent = L.dragTip;
    const el = document.getElementById("poolList");
    el.innerHTML = "";
    const chain = computeChain(state.pools);
    const curMV = parseModelVariant(state.modelVariant);

    chain.forEach((item, idx) => {
      const div = document.createElement("div");
      div.className = `pool-item ${item.mode === "off" ? "off" : ""}`;
      div.draggable = true;
      div.setAttribute("data-pool-id", item.id);
      div.setAttribute("data-testid", `pool-card-${item.id}`);

      div.addEventListener("dragstart", e => {
        if (e.target && e.target.closest && e.target.closest(".drawer")) {
          e.preventDefault();
          return;
        }
        dragIdx = idx;
        if (e.dataTransfer) {
          e.dataTransfer.effectAllowed = "move";
          e.dataTransfer.setData("text/plain", String(idx));
        }
      });
      div.addEventListener("dragover", e => { e.preventDefault(); div.classList.add("drag-over"); });
      div.addEventListener("dragleave", () => div.classList.remove("drag-over"));
      div.addEventListener("drop", e => {
        e.preventDefault();
        div.classList.remove("drag-over");
        const raw = e.dataTransfer ? e.dataTransfer.getData("text/plain") : "";
        const from = dragIdx !== null ? dragIdx : Number(raw);
        dragIdx = null;
        if (!Number.isNaN(from)) move(from, idx);
      });
      div.addEventListener("dragend", () => { dragIdx = null; div.classList.remove("drag-over"); });

      const isAgy = item.id === "agy_native";
      const isApi = item.id === "api_key";
      const isUltra = item.id === "ultra_plan";
      const isOn = isAgy ? true : Boolean(item.enabled);
      const isOpen = openDrawerId === item.id;
      const note = item.mode === "hold" ? `<span class="pool-note">${L.holdNote}</span>` : "";

      let leftBadge = "";
      if (isAgy && agyUsage && agyUsage.available) {
        leftBadge = `<span class="quota-badge" data-testid="agy-quota-badge">${L.agyAvail(agyUsage.fiveHourPct, agyUsage.weeklyPct)}</span>`;
      } else if (isUltra && !ultraQuotaState.loading && ultraQuotaState.status === "available") {
        leftBadge = `<span class="model-badge" data-testid="ultra-model-badge">${curMV.model} · ${curMV.effort}</span>`;
      }

      let rightStatusHtml = "";
      if (isUltra) {
        let uBadge = "";
        if (ultraQuotaState.loading) {
          uBadge = `<span class="model-badge" data-testid="ultra-quota-status">${L.apiChecking}...</span>`;
        } else if (ultraQuotaState.status === "available") {
          uBadge = `<span class="ok-mini-badge" data-testid="ultra-quota-status">${L.apiHasQuota}</span>`;
        } else if (ultraQuotaState.status === "not_logged_in") {
          uBadge = `<span class="warn-badge" data-testid="ultra-quota-status">${L.notloggedBadge}</span>`;
        } else if (ultraQuotaState.status === "auth_expired") {
          uBadge = `<span class="warn-badge" data-testid="ultra-quota-status">${L.ultraExpiredBadge}</span>`;
        } else if (ultraQuotaState.status === "quota_exhausted") {
          uBadge = `<span class="no-quota-badge" data-testid="ultra-quota-status">${L.apiNoQuota}</span>`;
        } else if (ultraQuotaState.status === "pilot_ended") {
          uBadge = `<span class="no-quota-badge" data-testid="ultra-quota-status">${L.ultraPilotEndedBadge}</span>`;
        } else {
          uBadge = `<span class="warn-badge" data-testid="ultra-quota-status">${L.ultraNetErrBadge}</span>`;
        }
        rightStatusHtml = `
          <span class="api-quota-box">
            ${uBadge}
            <button type="button" class="refresh-icon-btn ${ultraQuotaState.loading ? "spinning" : ""}" data-act="refresh-ultra-quota" data-testid="ultra-quota-refresh-btn" title="${L.apiRefreshTitle}" aria-label="${L.apiRefreshTitle}">${REFRESH_SVG}</button>
          </span>
        `;
      } else if (isApi) {
        let qBadge = "";
        if (apiQuotaState.loading) {
          qBadge = `<span class="model-badge" data-testid="api-quota-status">${L.apiChecking}...</span>`;
        } else if (!apiQuotaState.bound && !apiKeyStatus.configured) {
          qBadge = `<span class="warn-badge" data-testid="api-quota-status">${L.apiNoKey}</span>`;
        } else if (apiQuotaState.remainingText) {
          qBadge = `<span class="ok-mini-badge" data-testid="api-quota-status">${apiQuotaState.remainingText}</span>`;
        } else if (apiQuotaState.invalidKey) {
          qBadge = `<span class="no-quota-badge" data-testid="api-quota-status">${L.apiInvalidKey}</span>`;
        } else if (apiQuotaState.hasQuota === true) {
          qBadge = `<span class="ok-mini-badge" data-testid="api-quota-status">${L.apiHasQuota}</span>`;
        } else if (apiQuotaState.hasQuota === false) {
          qBadge = `<span class="no-quota-badge" data-testid="api-quota-status">${L.apiNoQuota}</span>`;
        } else {
          qBadge = `<span class="model-badge" data-testid="api-quota-status">—</span>`;
        }
        rightStatusHtml = `
          <span class="api-quota-box">
            ${qBadge}
            <button type="button" class="refresh-icon-btn ${apiQuotaState.loading ? "spinning" : ""}" data-act="refresh-api-quota" data-testid="api-quota-refresh-btn" title="${L.apiRefreshTitle}" aria-label="${L.apiRefreshTitle}">${REFRESH_SVG}</button>
          </span>
        `;
      }

      let extraRight = "";
      if (isUltra || isApi) {
        extraRight = `<button type="button" class="quiet-btn" data-act="drawer" data-testid="drawer-btn-${item.id}">${L.settings} ${isOpen ? "▴" : "▾"}</button>`;
      }

      const toggleHtml = isAgy
        ? `<button type="button" class="always-tag" data-act="toggle" data-testid="toggle-agy_native" aria-pressed="true">${L.alwaysOn}</button>`
        : `<button type="button" class="switch ${isOn ? "on" : ""}" data-act="toggle" data-testid="toggle-${item.id}" aria-pressed="${isOn}"></button>`;

      let drawerHtml = "";
      if (isUltra) {
        drawerHtml = `<div class="drawer ${isOpen ? "open" : ""}" data-testid="drawer-ultra_plan">${buildUltraDrawerHtml(L)}</div>`;
      } else if (isApi) {
        const ph = (apiKeyStatus && apiKeyStatus.configured)
          ? L.keyPlaceholderBound(apiKeyStatus.maskedKey)
          : L.keyPlaceholderEmpty;
        drawerHtml = `
          <div class="drawer ${isOpen ? "open" : ""}" data-testid="drawer-api_key">
            <div class="key-bind-row" data-testid="key-bind-row">
              <input type="password" class="key-input" data-testid="api-key-input" placeholder="${ph}" autocomplete="off" />
              <button type="button" class="act-btn blue" data-testid="api-key-save-btn">${L.bindKeyBtn}</button>
            </div>
            <div class="key-err" data-testid="api-key-error"></div>
            <p class="cap-hint" data-testid="cap-hint">${L.capNotice}</p>
            <div class="links-inline" data-testid="api-links-row">
              <a href="https://developers.google.com/program/my-benefits" target="_blank" rel="noopener noreferrer">${L.claimCredits}</a>
              <a href="https://aistudio.google.com/api-keys" target="_blank" rel="noopener noreferrer">${L.getApiKey}</a>
              <a href="https://aistudio.google.com/spend" target="_blank" rel="noopener noreferrer">${L.setCap}</a>
              <a href="https://aistudio.google.com/billing" target="_blank" rel="noopener noreferrer">${L.checkBal}</a>
            </div>
          </div>
        `;
      }

      div.innerHTML = `
        <div class="pool-bar">
          <div class="pool-left">
            <span class="grip">⋮⋮</span>
            <span class="order-pill ${item.mode === "on" ? "on" : ""}" data-testid="order-pill-${idx}">${L.orderLabel(idx)}</span>
            <span class="pool-name">${L.pools[item.id]}</span>
            ${leftBadge}
            ${note}
          </div>
          <div class="pool-right">
            ${rightStatusHtml}
            ${extraRight}
            ${toggleHtml}
          </div>
        </div>
        ${drawerHtml}
      `;

      div.querySelector('[data-act="toggle"]').addEventListener("click", e => {
        e.stopPropagation();
        if (isAgy) return;
        state.pools[idx].enabled = !state.pools[idx].enabled;
        markDirty(true);
        renderPools();
      });

      if (isUltra || isApi) {
        div.querySelector('[data-act="drawer"]').addEventListener("click", e => {
          e.stopPropagation();
          openDrawerId = openDrawerId === item.id ? null : item.id;
          renderPools();
        });
      }

      if (isUltra) {
        const uRefBtn = div.querySelector('[data-act="refresh-ultra-quota"]');
        if (uRefBtn) {
          uRefBtn.addEventListener("click", e => {
            e.stopPropagation();
            loadThirdPartyModels(true);
            refreshUltraQuota(true);
          });
        }
        const gotoBtn = div.querySelector('[data-act="goto-login"]');
        if (gotoBtn) gotoBtn.addEventListener("click", () => switchTab("agents"));
        const recheckBtn = div.querySelector('[data-act="recheck-auth"]');
        if (recheckBtn) recheckBtn.addEventListener("click", () => { loadThirdPartyModels(true); refreshUltraQuota(true); });
        const refBtn = div.querySelector('[data-act="refresh-models"]');
        if (refBtn) refBtn.addEventListener("click", () => { loadThirdPartyModels(true); refreshUltraQuota(true); });

        div.querySelectorAll("[data-select-model]").forEach(b => {
          b.addEventListener("click", () => {
            const nextM = b.getAttribute("data-select-model");
            const meta = (tpModelsState.models || []).find(x => x.id === nextM);
            const cur = parseModelVariant(state.modelVariant);
            const efforts = (meta && meta.efforts && meta.efforts.length) ? meta.efforts : ["low", "medium", "high"];
            const nextEff = efforts.includes(cur.effort) ? cur.effort : (meta && meta.defaultEffort ? meta.defaultEffort : efforts[efforts.length - 1]);
            state.modelVariant = `${nextM}#${nextEff}`;
            markDirty(true);
            renderPools();
          });
        });

        div.querySelectorAll("[data-select-effort]").forEach(b => {
          b.addEventListener("click", () => {
            const nextEff = b.getAttribute("data-select-effort");
            const cur = parseModelVariant(state.modelVariant);
            state.modelVariant = `${cur.model}#${nextEff}`;
            markDirty(true);
            renderPools();
          });
        });
      }

      if (isApi) {
        const qRefBtn = div.querySelector('[data-act="refresh-api-quota"]');
        if (qRefBtn) {
          qRefBtn.addEventListener("click", e => {
            e.stopPropagation();
            refreshApiQuota(true);
          });
        }
        const inp = div.querySelector('[data-testid="api-key-input"]');
        const sBtn = div.querySelector('[data-testid="api-key-save-btn"]');
        const errEl = div.querySelector('[data-testid="api-key-error"]');
        const submitKey = async () => {
          const val = (inp.value || "").trim();
          errEl.classList.remove("show");
          inp.classList.remove("invalid");
          if (!val) { inp.focus(); return; }
          sBtn.disabled = true;
          sBtn.textContent = L.bindingKey;
          try {
            const r = await fetch("/api/api-key", {
              method: "POST",
              headers: { "Content-Type": "application/json" },
              body: JSON.stringify({ apiKey: val })
            });
            const d = await r.json();
            if (d.ok) {
              apiKeyStatus = { configured: true, maskedKey: d.maskedKey };
              if (d.policy) state = d.policy;
              apiQuotaState = {
                loading: false,
                bound: true,
                hasQuota: d.hasQuota,
                invalidKey: false,
                remainingText: ""
              };
              inp.value = "";
              sBtn.classList.add("done");
              sBtn.textContent = L.keySaved;
              setTimeout(() => renderPools(), 900);
              return;
            }
            inp.classList.add("invalid");
            errEl.textContent = d.error === "network_error" ? L.keyNetErr : L.keyInvalidErr;
            errEl.classList.add("show");
          } catch (_) {
            inp.classList.add("invalid");
            errEl.textContent = L.keyNetErr;
            errEl.classList.add("show");
          }
          sBtn.disabled = false;
          sBtn.textContent = L.bindKeyBtn;
        };
        sBtn.addEventListener("click", submitKey);
        inp.addEventListener("keydown", ev => { if (ev.key === "Enter") submitKey(); });
      }
      el.appendChild(div);
    });
    syncSaveBar();
  }

  function renderAgents() {
    const L = t();
    document.getElementById("osLabel").textContent = L.osLabel;
    const pills = document.getElementById("agentPills");
    const stage = document.getElementById("agentStage");
    pills.innerHTML = "";
    stage.innerHTML = "";
    if (!agents.length) return;

    const cur = agents.find(a => a.id === curAgentId) || agents[0];
    curAgentId = cur.id;

    agents.forEach(a => {
      const b = document.createElement("button");
      b.type = "button";
      b.className = `pill ${a.id === cur.id ? "active" : ""}`;
      b.setAttribute("data-testid", `agent-pill-${a.id}`);
      b.innerHTML = `${a.installed ? '<span class="dot"></span>' : ""}${a.name}`;
      b.addEventListener("click", () => { curAgentId = a.id; renderAgents(); });
      pills.appendChild(b);
    });

    const instCmd = curOs === "mac" ? cur.installCmdMac : cur.installCmdWin;
    const logCmd = curLogin === "ultra" ? cur.ultraLoginCmd : cur.apiLoginCmd;

    stage.innerHTML = `
      <div class="tool-card" data-testid="agent-card-${cur.id}">
        <div class="tool-head">
          <div class="tool-title">
            <span>${cur.name}</span>
            ${cur.installed ? `<span class="ok-tag" data-testid="installed-badge-${cur.id}">${L.installed}</span>` : ""}
          </div>
          <a class="quiet-link" href="${cur.website}" target="_blank" rel="noopener noreferrer">${L.website}</a>
        </div>

        <div class="cmd-section">
          <div class="cmd-top"><span>${L.stepInstall}</span></div>
          <div class="cmd-row">
            <code data-testid="install-cmd-text">${instCmd}</code>
            <div style="display:flex;gap:6px;">
              <button type="button" class="act-btn" id="cpInst" data-testid="copy-install-${cur.id}">${L.copy}</button>
              <button type="button" class="act-btn blue" id="runInst" data-testid="auto-install-${cur.id}">${L.installBtn}</button>
            </div>
          </div>
        </div>

        <div class="cmd-section">
          <div class="cmd-top">
            <span>${L.stepLogin}</span>
            <div class="mini-seg">
              <button type="button" class="${curLogin === "ultra" ? "active" : ""}" id="lgUltra" data-testid="login-mode-ultra">${L.ultraKeyless}</button>
              <button type="button" class="${curLogin === "api" ? "active" : ""}" id="lgApi" data-testid="login-mode-api">${L.apiKeyMode}</button>
            </div>
          </div>
          <div class="cmd-row">
            <code data-testid="login-cmd-text">${logCmd}</code>
            <button type="button" class="act-btn" id="cpLog" data-testid="copy-login-${cur.id}">${L.copy}</button>
          </div>
        </div>
      </div>
    `;

    document.getElementById("cpInst").addEventListener("click", e => copy(instCmd, e.currentTarget));
    document.getElementById("cpLog").addEventListener("click", e => copy(logCmd, e.currentTarget));
    document.getElementById("lgUltra").addEventListener("click", () => { curLogin = "ultra"; renderAgents(); });
    document.getElementById("lgApi").addEventListener("click", () => { curLogin = "api"; renderAgents(); });
    document.getElementById("runInst").addEventListener("click", async e => {
      const b = e.currentTarget;
      b.disabled = true; b.textContent = L.starting;
      try {
        const r = await fetch("/api/install-agent", { method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify({ agentId: cur.id }) });
        const d = await r.json();
        b.textContent = d.ok ? L.started : L.copyFallback;
      } catch (_) { b.textContent = L.copyFallback; }
      setTimeout(() => { b.disabled = false; b.textContent = t().installBtn; }, 1800);
    });
  }

  function setOs(os) {
    curOs = os === "mac" ? "mac" : "win";
    document.getElementById("osWin").classList.toggle("active", curOs === "win");
    document.getElementById("osMac").classList.toggle("active", curOs === "mac");
    renderAgents();
  }

  document.getElementById("osWin").addEventListener("click", () => setOs("win"));
  document.getElementById("osMac").addEventListener("click", () => setOs("mac"));

  function renderTokens() {
    const L = t();
    document.getElementById("usageTip").textContent = L.usageTip;
    if (!ledger) return;
    const u = ledger.pools.ultra_plan, a = ledger.pools.api_key;
    document.getElementById("kpiGrid").innerHTML = `
      <div class="stat-card" data-testid="kpi-grand-total">
        <div class="stat-k">${L.kpiTotal}</div>
        <div class="stat-v" data-testid="kpi-grand-val">${fmt(ledger.grandTotalTokens)}<span class="tok-unit">tokens</span></div>
        <div class="stat-s">${ledger.grandTotalSessions} ${L.sessions}</div>
      </div>
      <div class="stat-card" data-testid="kpi-ultra-pool">
        <div class="stat-k" data-testid="kpi-agent-title">${L.kpiAgent}</div>
        <div class="stat-v" style="color:var(--blue);">${fmt(u.totalTokens)}<span class="tok-unit">tokens</span></div>
        <div class="stat-s">$0.0</div>
      </div>
      <div class="stat-card" data-testid="kpi-api-pool">
        <div class="stat-k">${L.kpiApi}</div>
        <div class="stat-v" style="color:var(--green);">${fmt(a.totalTokens)}<span class="tok-unit">tokens</span></div>
        <div class="stat-s">${L.deducted} $${a.estimatedUsd.toFixed(1)}</div>
      </div>
    `;

    const list = document.getElementById("usageList");
    list.innerHTML = "";
    (ledger.usedAgents || []).forEach(ag => {
      const open = Boolean(openUsage[ag.id]);
      const up = ag.pools.ultra_plan, ap = ag.pools.api_key;
      const item = document.createElement("div");
      item.className = "u-item";
      item.setAttribute("data-testid", `ledger-agent-${ag.id}`);
      item.innerHTML = `
        <div class="u-bar">
          <strong>${ag.name}</strong>
          <div style="display:flex;align-items:center;gap:10px;">
            <strong class="u-total" data-testid="agent-total-${ag.id}">${fmt(ag.totalTokens)}<span class="tok-unit-sm">tokens</span></strong>
            <button type="button" class="quiet-btn" data-testid="toggle-usage-detail-${ag.id}">${L.details} ${open ? "▴" : "▾"}</button>
          </div>
        </div>
        <div class="u-more ${open ? "open" : ""}" data-testid="usage-detail-${ag.id}">
          <div>${L.detailUltra}：${fmt(up.totalTokens)}<span class="tok-unit-sm">tokens</span>（${L.inTok} ${fmt(up.inputTokens)} · ${L.outTok} ${fmt(up.outputTokens + up.reasoningTokens)} · ${L.cacheTok} ${fmt(up.cacheReadTokens)}）</div>
          <div>${L.detailApi}：${fmt(ap.totalTokens)}<span class="tok-unit-sm">tokens</span>（${L.inTok} ${fmt(ap.inputTokens)} · ${L.outTok} ${fmt(ap.outputTokens + ap.reasoningTokens)} · ${L.cacheTok} ${fmt(ap.cacheReadTokens)}）</div>
        </div>
      `;
      item.querySelector(`[data-testid="toggle-usage-detail-${ag.id}"]`).addEventListener("click", () => {
        openUsage[ag.id] = !openUsage[ag.id];
        renderTokens();
      });
      list.appendChild(item);
    });
  }

  function renderGuide() {
    document.getElementById("guideContent").innerHTML = t().guideHtml;
  }

  function renderAll() {
    const L = t();
    document.title = L.brand.replace("⚡ ", "");
    document.getElementById("brandTitle").textContent = L.brand;
    document.getElementById("starText").textContent = L.starPrompt;
    document.getElementById("starLink").textContent = L.starBtn;
    document.querySelectorAll(".nav-btn").forEach(b => {
      b.textContent = L.tabs[b.dataset.tab] || "";
    });
    renderGuide();
    renderPools();
    renderAgents();
    renderTokens();
  }

  async function loadTokens() {
    const r = await fetch("/api/tokens", { cache: "no-store" });
    ledger = await r.json();
    const _qs = new URLSearchParams(window.location.search);
    if (_qs.get("expand_usage") === "1" && ledger && ledger.usedAgents && ledger.usedAgents.length) {
      openUsage[ledger.usedAgents[0].id] = true;
    }
    renderTokens();
  }

  document.getElementById("resetBtn").addEventListener("click", () => {
    const hasBoundKey = Boolean((apiKeyStatus && apiKeyStatus.configured) || (apiQuotaState && apiQuotaState.bound));
    state.modelVariant = "gemini-4-neon#high";
    state.pools = [
      { id: "ultra_plan", enabled: true },
      { id: "api_key", enabled: hasBoundKey },
      { id: "agy_native", enabled: true, lockedOn: true }
    ];
    markDirty(true, "clickSaveHint");
    renderPools();
  });

  document.getElementById("saveBtn").addEventListener("click", async () => {
    if (!dirty) return;
    const L = t();
    const btn = document.getElementById("saveBtn");
    btn.disabled = true; btn.textContent = L.saving;
    try {
      const r = await fetch("/api/policy", { method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify(state) });
      const d = await r.json();
      state = d.policy;
      dirty = false;
      statusKey = "";
      renderPools();
      btn.className = "btn-save saved";
      btn.textContent = t().saved;
      setTimeout(() => {
        btn.classList.remove("saved");
        syncSaveBar();
      }, 1200);
    } catch (_) {
      markDirty(true, "saveFail");
    } finally {
      btn.disabled = false;
    }
  });

  (async () => {
    const _qs = new URLSearchParams(window.location.search);
    const _hd = Number(_qs.get("hidpi") || "0");
    if (_hd >= 1.1 && _hd <= 4) { document.documentElement.style.zoom = String(_hd); }
    if (_qs.get("hide_footer") === "1") {
      document.documentElement.classList.add("clean-shot");
      document.getElementById("starFooter").style.display = "none";
    }
    try { localStorage.removeItem("agy_quota_lang"); } catch (_) {}
    const _qLang = _qs.get("lang");
    if (_qLang === "zh" || _qLang === "en") {
      setLang(_qLang, true);
    } else {
      setLang(detectBrowserLang(), false);
    }

    const [p, a] = await Promise.all([fetch("/api/policy"), fetch("/api/agents")]);
    state = (await p.json()).policy;
    const ad = await a.json();
    agents = ad.agents || [];
    const inst = agents.find(x => x.installed);
    if (inst) curAgentId = inst.id;
    curOs = ad.hostOs || (navigator.userAgent.toLowerCase().includes("mac") ? "mac" : "win");
    document.getElementById("osWin").classList.toggle("active", curOs === "win");
    document.getElementById("osMac").classList.toggle("active", curOs === "mac");
    renderAll();
    const _qTab = _qs.get("tab");
    if (_qTab === "guide" || _qTab === "priority" || _qTab === "agents" || _qTab === "tokens") {
      switchTab(_qTab);
    }

    loadThirdPartyModels(false);
    refreshUltraQuota(false);
    loadApiKeyStatus();
    refreshApiQuota(false);
    fetch("/api/agy-usage", { cache: "no-store" })
      .then(r => r.json())
      .then(u => { agyUsage = u; renderPools(); })
      .catch(() => {});
  })();
</script>
</body>
</html>"""


class ConfigHandler(BaseHTTPRequestHandler):
    def log_message(self, fmt: str, *args) -> None:
        return

    def _send_json(self, code: int, payload: dict) -> None:
        raw = json.dumps(payload, ensure_ascii=False).encode("utf-8")
        self.send_response(code)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Cache-Control", "no-store")
        self.send_header("Content-Length", str(len(raw)))
        self.end_headers()
        self.wfile.write(raw)

    def do_GET(self) -> None:
        if self.path == "/api/health":
            self._send_json(200, {"ok": True, "service": "agy-hidden-quota-config", "version": 2})
            return
        if self.path.startswith("/api/policy"):
            self._send_json(200, {"policy": load_policy()})
            return
        if self.path.startswith("/api/agents"):
            self._send_json(200, get_agents_catalog())
            return
        if self.path.startswith("/api/agy-usage"):
            self._send_json(200, get_agy_quota_remaining())
            return
        if self.path.startswith("/api/api-key-status"):
            self._send_json(200, get_api_key_status())
            return
        if self.path.startswith("/api/api-key-quota"):
            parsed_url = urllib.parse.urlparse(self.path)
            qs = urllib.parse.parse_qs(parsed_url.query)
            force = (qs.get("refresh") or ["0"])[0] == "1"
            self._send_json(200, probe_api_key_quota(force_refresh=force))
            return
        if self.path.startswith("/api/ultra-plan-quota"):
            parsed_url = urllib.parse.urlparse(self.path)
            qs = urllib.parse.parse_qs(parsed_url.query)
            force = (qs.get("refresh") or ["0"])[0] == "1"
            self._send_json(200, probe_ultra_plan_quota(force_refresh=force))
            return
        if self.path.startswith("/api/third-party-models"):
            parsed_url = urllib.parse.urlparse(self.path)
            qs = urllib.parse.parse_qs(parsed_url.query)
            force = (qs.get("refresh") or ["0"])[0] == "1"
            self._send_json(200, get_third_party_models_state(force_refresh=force))
            return
        if self.path.startswith("/api/tokens"):
            self._send_json(200, collect_dual_pool_token_ledger())
            return
        if urllib.parse.urlparse(self.path).path in ("/", "/index.html"):
            raw = HTML_PAGE.encode("utf-8")
            self.send_response(200)
            self.send_header("Content-Type", "text/html; charset=utf-8")
            self.send_header("Cache-Control", "no-store")
            self.send_header("Content-Length", str(len(raw)))
            self.end_headers()
            self.wfile.write(raw)
            return
        self._send_json(404, {"error": "not_found"})

    def do_POST(self) -> None:
        length = int(self.headers.get("Content-Length") or "0")
        body = self.rfile.read(length).decode("utf-8") if length > 0 else "{}"
        try:
            parsed = json.loads(body)
        except Exception:
            self._send_json(400, {"error": "invalid_json"})
            return

        if self.path == "/api/policy":
            self._send_json(200, save_policy(parsed))
            return
        if self.path == "/api/api-key":
            self._send_json(200, save_api_key_binding(parsed))
            return
        if self.path == "/api/install-agent":
            self._send_json(200, trigger_local_cli_install(str(parsed.get("agentId") or "")))
            return
        self._send_json(404, {"error": "not_found"})


def is_existing_server_alive(port: int) -> bool:
    url = f"http://127.0.0.1:{port}/api/health"
    opener = urllib.request.build_opener(urllib.request.ProxyHandler({}))
    try:
        with opener.open(url, timeout=1.2) as resp:
            data = json.loads(resp.read().decode("utf-8"))
            return bool(data.get("ok")) and data.get("service") == "agy-hidden-quota-config" and data.get("version") == 2
    except Exception:
        return False


def pick_port(preferred: int) -> int:
    with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as s:
        if s.connect_ex(("127.0.0.1", preferred)) != 0:
            return preferred
    with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as s:
        s.bind(("127.0.0.1", 0))
        return int(s.getsockname()[1])


def main() -> int:
    parser = argparse.ArgumentParser(description="Launch AGY Hidden Quota Cross-Platform Local Web Console.")
    parser.add_argument("--port", type=int, default=DEFAULT_PORT, help="Local port (default: 18765)")
    parser.add_argument("--open", action="store_true", help="Open system browser automatically")
    parser.add_argument("--init-only", action="store_true", help="Initialize default policy file and exit")
    args = parser.parse_args()

    load_policy()
    if args.init_only:
        print(f"Initialized policy at {get_policy_path()}")
        return 0

    if is_existing_server_alive(args.port):
        url = f"http://127.0.0.1:{args.port}/"
        print(f"AGY_CONFIG_UI_READY={url} (reused running server)", flush=True)
        if args.open:
            webbrowser.open(url)
        return 0

    port = pick_port(args.port)
    threading.Thread(target=get_agy_quota_remaining, daemon=True).start()
    threading.Thread(target=get_third_party_models_state, daemon=True).start()
    threading.Thread(target=probe_ultra_plan_quota, daemon=True).start()
    threading.Thread(target=probe_api_key_quota, daemon=True).start()
    server = ThreadingHTTPServer(("127.0.0.1", port), ConfigHandler)
    url = f"http://127.0.0.1:{port}/"
    print(f"AGY_CONFIG_UI_READY={url}", flush=True)
    if args.open:
        webbrowser.open(url)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        server.server_close()
    return 0


if __name__ == "__main__":
    sys.exit(main())

#!/usr/bin/env python3
"""Zero-dependency cross-platform (Windows & macOS & Linux) local Web Console for agy-hidden-quota."""

from __future__ import annotations

import argparse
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


def get_opencode_config_path() -> Path:
    return Path.home() / ".config" / "opencode" / "opencode.json"


def get_gemini_md_path() -> Path:
    return Path.home() / ".gemini" / "GEMINI.md"


def default_policy() -> dict:
    return {
        "version": 1,
        "updatedAt": datetime.now(timezone.utc).astimezone().isoformat(timespec="seconds"),
        "modelVariant": "gemini-4-neon#high",
        "pools": [
            {"id": "ultra_plan", "enabled": True},
            {"id": "api_key", "enabled": False, "protectPrepayCash": True},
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
                        "protectPrepayCash": bool(item.get("protectPrepayCash", True)),
                    }
                )
            else:
                normalized_pools.append({"id": "ultra_plan", "enabled": bool(item.get("enabled", True))})

    for fallback_item in base["pools"]:
        if fallback_item["id"] not in seen:
            normalized_pools.append(dict(fallback_item))

    variant = str(raw.get("modelVariant") or "gemini-4-neon#high").strip()
    if variant not in ("gemini-4-neon#high", "gemini-4-neon", "gemini-4-carbon#high", "gemini-4-hydrogen"):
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
            inner = f"Write-Host '正在执行官方安装命令: {cmd_str}' -ForegroundColor Cyan; {cmd_str}; Write-Host ''; Write-Host '安装流程结束，按回车关闭此标签页...' -ForegroundColor Green; Read-Host"
            if wt:
                subprocess.Popen([wt, "-w", "0", "new-tab", "--title", title, pwsh, "-NoProfile", "-Command", inner])
            else:
                subprocess.Popen([pwsh, "-NoProfile", "-Command", inner], creationflags=getattr(subprocess, "CREATE_NEW_CONSOLE", 0))
        elif platform.system().lower() == "darwin":
            escaped = cmd_str.replace("\\", "\\\\").replace('"', '\\"')
            osa = f'tell application "Terminal" to activate\ntell application "Terminal" to do script "{escaped}"'
            subprocess.Popen(["osascript", "-e", osa])
        else:
            for term in ("x-terminal-emulator", "gnome-terminal", "konsole", "xterm"):
                tp = shutil.which(term)
                if tp:
                    subprocess.Popen([tp, "-e", f"bash -lc '{cmd_str}; read -p \"Done. Press Enter...\"'"])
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


HTML_PAGE = r"""<!DOCTYPE html>
<html lang="zh-CN">
<head>
<meta charset="UTF-8" />
<meta name="viewport" content="width=device-width, initial-scale=1.0" />
<title>AGY 隐藏额度开关 · 本地控制台</title>
<style>
  :root {
    --bg-canvas: #F4F7FB;
    --bg-surface: #FFFFFF;
    --bg-subtle: #EEF2F8;
    --ink-primary: #0F172A;
    --ink-secondary: #475569;
    --ink-muted: #64748B;
    --line-border: #DCE3EE;
    --line-strong: #CBD5E1;
    --accent-cobalt: #1D4ED8;
    --accent-cobalt-soft: #EFF6FF;
    --accent-emerald: #047857;
    --accent-emerald-soft: #ECFDF5;
    --accent-amber: #B45309;
    --accent-amber-soft: #FFFBEB;
    --accent-slate-soft: #F1F5F9;
    --shadow-card: 0 2px 8px rgba(15, 23, 42, 0.05), 0 1px 2px rgba(15, 23, 42, 0.04);
    --shadow-drag: 0 14px 30px rgba(29, 78, 216, 0.14), 0 4px 10px rgba(15, 23, 42, 0.08);
    --radius-lg: 14px;
    --radius-md: 10px;
  }

  * { box-sizing: border-box; }

  body {
    margin: 0;
    padding: 0;
    background-color: var(--bg-canvas);
    background-image: radial-gradient(#DCE3EE 1px, transparent 1px);
    background-size: 20px 20px;
    color: var(--ink-primary);
    font-family: "PingFang SC", "Hiragino Sans GB", "Microsoft YaHei UI", "Segoe UI", system-ui, -apple-system, sans-serif;
    line-height: 1.55;
    -webkit-font-smoothing: antialiased;
  }

  .shell { max-width: 980px; margin: 0 auto; padding: 24px 20px 115px; }

  .topbar {
    display: flex;
    flex-wrap: wrap;
    align-items: flex-start;
    justify-content: space-between;
    gap: 14px;
    margin-bottom: 16px;
  }

  .brand-eyebrow {
    display: inline-flex;
    align-items: center;
    gap: 8px;
    font-size: 12px;
    font-weight: 650;
    color: var(--accent-cobalt);
    background: var(--accent-cobalt-soft);
    border: 1px solid #BFDBFE;
    padding: 4px 11px;
    border-radius: 999px;
    margin-bottom: 6px;
  }

  .brand-title { margin: 0; font-size: 23px; font-weight: 760; letter-spacing: -0.02em; }
  .brand-sub { margin: 4px 0 0; font-size: 13.5px; color: var(--ink-secondary); }

  /* 3-Step Self-Check Quick Strip (Structured, Never Cluttered) */
  .quick-check-strip {
    display: grid;
    grid-template-columns: repeat(auto-fit, minmax(270px, 1fr));
    gap: 10px;
    margin-bottom: 18px;
  }

  .quick-step-card {
    background: var(--bg-surface);
    border: 1px solid var(--line-border);
    border-radius: var(--radius-md);
    padding: 10px 13px;
    box-shadow: var(--shadow-card);
    display: flex;
    flex-direction: column;
    gap: 6px;
  }

  .quick-step-head {
    font-size: 12px;
    font-weight: 750;
    color: var(--ink-muted);
    display: flex;
    align-items: center;
    gap: 6px;
  }

  .quick-step-links {
    display: flex;
    flex-wrap: wrap;
    gap: 6px;
  }

  .nav-tabs {
    display: flex;
    flex-wrap: wrap;
    gap: 8px;
    background: var(--bg-surface);
    border: 1.5px solid var(--line-border);
    padding: 6px;
    border-radius: 12px;
    box-shadow: var(--shadow-card);
    margin-bottom: 20px;
  }

  .nav-tab {
    flex: 1;
    min-width: 200px;
    padding: 10px 14px;
    border: none;
    border-radius: 9px;
    background: transparent;
    color: var(--ink-secondary);
    font-size: 14px;
    font-weight: 700;
    cursor: pointer;
    display: inline-flex;
    align-items: center;
    justify-content: center;
    gap: 8px;
    transition: all 0.14s ease;
  }

  .nav-tab:hover { background: var(--bg-subtle); color: var(--ink-primary); }
  .nav-tab.active { background: var(--accent-cobalt); color: #FFFFFF; box-shadow: 0 2px 6px rgba(29, 78, 216, 0.25); }

  .tab-panel { display: none; }
  .tab-panel.active { display: block; }

  .panel1-toolbar {
    display: flex;
    flex-wrap: wrap;
    align-items: center;
    justify-content: space-between;
    gap: 12px;
    margin-bottom: 12px;
  }

  .model-select-box {
    display: inline-flex;
    align-items: center;
    gap: 10px;
    background: var(--bg-surface);
    border: 1px solid var(--line-border);
    border-radius: var(--radius-md);
    padding: 7px 12px;
    box-shadow: var(--shadow-card);
  }

  .model-select-label { font-size: 12.5px; font-weight: 650; color: var(--ink-muted); white-space: nowrap; }

  .model-select {
    font-size: 13px;
    font-weight: 650;
    color: var(--ink-primary);
    background: var(--bg-subtle);
    border: 1px solid var(--line-strong);
    border-radius: 7px;
    padding: 5px 10px;
    cursor: pointer;
  }

  .circuit-banner {
    background: var(--bg-surface);
    border: 1.5px solid #BFDBFE;
    border-radius: var(--radius-lg);
    padding: 15px 18px;
    margin-bottom: 16px;
    box-shadow: var(--shadow-card);
  }

  .circuit-header {
    display: flex;
    align-items: center;
    justify-content: space-between;
    flex-wrap: wrap;
    gap: 8px;
    margin-bottom: 9px;
  }

  .circuit-title { font-size: 13px; font-weight: 700; color: var(--accent-cobalt); display: flex; align-items: center; gap: 7px; }
  .pulse-dot { width: 8px; height: 8px; border-radius: 50%; background: var(--accent-emerald); box-shadow: 0 0 0 4px rgba(4, 120, 87, 0.15); }
  .circuit-updated { font-size: 12px; color: var(--ink-muted); font-family: ui-monospace, Consolas, monospace; }

  .circuit-flow { display: flex; flex-wrap: wrap; align-items: center; gap: 8px; margin-bottom: 9px; }

  .flow-node { display: inline-flex; align-items: center; gap: 6px; padding: 5px 11px; border-radius: 8px; font-size: 13px; font-weight: 650; }
  .flow-node.active { background: var(--accent-emerald-soft); color: var(--accent-emerald); border: 1px solid #A7F3D0; }
  .flow-node.preserved { background: var(--accent-amber-soft); color: var(--accent-amber); border: 1px dashed #FCD34D; }
  .flow-node.disabled { background: var(--accent-slate-soft); color: var(--ink-muted); border: 1px solid var(--line-border); text-decoration: line-through; }
  .flow-arrow { color: var(--ink-muted); font-weight: 700; font-size: 14px; }

  .circuit-explain { margin: 0; font-size: 13.5px; color: var(--ink-secondary); background: var(--bg-subtle); padding: 9px 12px; border-radius: 8px; }

  .pool-list { display: flex; flex-direction: column; gap: 14px; }

  .pool-card {
    background: var(--bg-surface);
    border: 1.5px solid var(--line-border);
    border-radius: var(--radius-lg);
    padding: 18px;
    box-shadow: var(--shadow-card);
    transition: transform 0.14s ease, box-shadow 0.14s ease, border-color 0.14s ease;
  }

  .pool-card.is-active { border-color: #93C5FD; }
  .pool-card.is-preserved { border-color: #FCD34D; background: #FFFEFA; }
  .pool-card.is-disabled { opacity: 0.82; background: #FAFBFD; }
  .pool-card.dragging { opacity: 0.65; box-shadow: var(--shadow-drag); border-color: var(--accent-cobalt); }
  .pool-card.drag-over { border-color: var(--accent-cobalt); box-shadow: 0 0 0 3px rgba(29, 78, 216, 0.15); }

  .card-top { display: flex; align-items: flex-start; justify-content: space-between; gap: 12px; }
  .card-left { display: flex; align-items: flex-start; gap: 12px; flex: 1; min-width: 0; }

  .drag-handle {
    cursor: grab;
    user-select: none;
    display: flex;
    align-items: center;
    justify-content: center;
    width: 34px;
    height: 44px;
    border-radius: 8px;
    background: var(--bg-subtle);
    border: 1px solid var(--line-border);
    color: var(--ink-muted);
    font-size: 16px;
    font-weight: 700;
    flex-shrink: 0;
  }

  .drag-handle:hover { color: var(--accent-cobalt); border-color: #93C5FD; background: var(--accent-cobalt-soft); }

  .rank-pill { display: inline-flex; align-items: center; font-size: 12px; font-weight: 700; padding: 2px 9px; border-radius: 999px; margin-bottom: 5px; }
  .rank-pill.active { background: var(--accent-cobalt); color: #FFFFFF; }
  .rank-pill.preserved { background: var(--accent-amber-soft); color: var(--accent-amber); border: 1px solid #FCD34D; }
  .rank-pill.disabled { background: var(--bg-subtle); color: var(--ink-muted); }

  .pool-name { margin: 0; font-size: 16.5px; font-weight: 730; }
  .pool-desc { margin: 5px 0 0; font-size: 13.5px; color: var(--ink-secondary); }

  .card-controls { display: flex; align-items: center; gap: 8px; flex-shrink: 0; }
  .move-btns { display: flex; gap: 4px; }

  .move-btn {
    background: var(--bg-subtle);
    border: 1px solid var(--line-border);
    color: var(--ink-secondary);
    border-radius: 7px;
    width: 30px;
    height: 30px;
    font-size: 13px;
    font-weight: 700;
    cursor: pointer;
  }

  .move-btn:hover:not(:disabled) { background: var(--accent-cobalt-soft); color: var(--accent-cobalt); border-color: #93C5FD; }
  .move-btn:disabled { opacity: 0.35; cursor: not-allowed; }

  .switch-btn {
    display: inline-flex;
    align-items: center;
    gap: 8px;
    padding: 6px 12px;
    border-radius: 999px;
    border: 1.5px solid var(--line-strong);
    background: var(--bg-subtle);
    color: var(--ink-secondary);
    font-size: 13px;
    font-weight: 700;
    cursor: pointer;
  }

  .switch-btn.on { background: var(--accent-emerald-soft); border-color: #34D399; color: var(--accent-emerald); }
  .switch-btn.locked { background: #EFF6FF; border-color: #93C5FD; color: var(--accent-cobalt); }

  .switch-dot { width: 10px; height: 10px; border-radius: 50%; background: #94A3B8; }
  .switch-btn.on .switch-dot { background: #059669; }
  .switch-btn.locked .switch-dot { background: var(--accent-cobalt); }

  .guard-row {
    margin-top: 12px;
    margin-left: 46px;
    padding: 10px 12px;
    background: var(--bg-subtle);
    border-radius: 9px;
    border: 1px solid var(--line-border);
    display: flex;
    align-items: center;
    gap: 9px;
    font-size: 13px;
  }

  .guard-row input[type="checkbox"] { width: 16px; height: 16px; accent-color: var(--accent-cobalt); cursor: pointer; flex-shrink: 0; }

  /* Structured 2-Group Link Footer per Card */
  .structured-links-grid {
    margin-top: 13px;
    margin-left: 46px;
    padding-top: 11px;
    border-top: 1px dashed var(--line-border);
    display: grid;
    grid-template-columns: repeat(auto-fit, minmax(240px, 1fr));
    gap: 10px;
  }

  .link-group-box {
    display: flex;
    flex-direction: column;
    gap: 5px;
  }

  .link-group-title {
    font-size: 11.5px;
    font-weight: 700;
    color: var(--ink-muted);
  }

  .link-pills-wrap {
    display: flex;
    flex-wrap: wrap;
    gap: 6px;
  }

  .ext-link {
    display: inline-flex;
    align-items: center;
    gap: 4px;
    font-size: 12.5px;
    font-weight: 600;
    color: var(--accent-cobalt);
    background: var(--accent-cobalt-soft);
    border: 1px solid #DBEAFE;
    padding: 4px 10px;
    border-radius: 7px;
    text-decoration: none;
  }

  .ext-link:hover { background: #DBEAFE; border-color: #93C5FD; }

  /* Panel 2: 7 Agents + OS Toggle + 1-Click Install */
  .agents-toolbar {
    display: flex;
    flex-wrap: wrap;
    align-items: center;
    justify-content: space-between;
    gap: 12px;
    background: var(--bg-surface);
    border: 1px solid var(--line-border);
    border-radius: var(--radius-md);
    padding: 12px 16px;
    margin-bottom: 16px;
    box-shadow: var(--shadow-card);
  }

  .os-switch {
    display: inline-flex;
    background: var(--bg-subtle);
    padding: 3px;
    border-radius: 8px;
    border: 1px solid var(--line-border);
    gap: 4px;
  }

  .os-btn {
    border: none;
    background: transparent;
    padding: 6px 12px;
    border-radius: 6px;
    font-size: 12.5px;
    font-weight: 700;
    color: var(--ink-secondary);
    cursor: pointer;
  }

  .os-btn.active {
    background: var(--bg-surface);
    color: var(--accent-cobalt);
    box-shadow: 0 1px 3px rgba(15, 23, 42, 0.08);
  }

  .agents-grid { display: grid; grid-template-columns: repeat(auto-fill, minmax(440px, 1fr)); gap: 14px; }

  .agent-card {
    background: var(--bg-surface);
    border: 1.5px solid var(--line-border);
    border-radius: var(--radius-lg);
    padding: 16px;
    box-shadow: var(--shadow-card);
    display: flex;
    flex-direction: column;
    gap: 11px;
  }

  .agent-card.recommended { border-color: #93C5FD; }
  .agent-title-row { display: flex; align-items: center; flex-wrap: wrap; gap: 7px; }
  .agent-name { margin: 0; font-size: 17px; font-weight: 750; }
  .agent-vendor { font-size: 12px; color: var(--ink-muted); font-weight: 600; }

  .badge-installed { font-size: 11.5px; font-weight: 700; padding: 2px 8px; border-radius: 999px; background: var(--accent-emerald-soft); color: var(--accent-emerald); border: 1px solid #A7F3D0; }
  .badge-not-installed { font-size: 11.5px; font-weight: 600; padding: 2px 8px; border-radius: 999px; background: var(--bg-subtle); color: var(--ink-muted); }
  .badge-rec { font-size: 11.5px; font-weight: 700; padding: 2px 8px; border-radius: 999px; background: var(--accent-cobalt); color: #FFFFFF; }
  .agent-tagline { margin: 4px 0 0; font-size: 13px; color: var(--ink-secondary); }

  .cmd-group { display: flex; flex-direction: column; gap: 7px; }

  .cmd-box {
    background: #F8FAFC;
    border: 1px solid var(--line-border);
    border-radius: 8px;
    padding: 7px 10px;
    display: flex;
    align-items: center;
    justify-content: space-between;
    gap: 8px;
  }

  .cmd-meta { min-width: 0; flex: 1; }
  .cmd-label { display: block; font-size: 11.5px; font-weight: 700; color: var(--ink-muted); margin-bottom: 2px; }
  .cmd-code { display: block; font-family: ui-monospace, "Cascadia Code", Consolas, monospace; font-size: 12.5px; color: var(--ink-primary); word-break: break-all; }

  .cmd-actions { display: flex; align-items: center; gap: 6px; flex-shrink: 0; }

  .copy-btn, .install-cli-btn {
    background: var(--bg-surface);
    border: 1px solid var(--line-strong);
    color: var(--ink-primary);
    font-size: 12px;
    font-weight: 700;
    padding: 5px 10px;
    border-radius: 6px;
    cursor: pointer;
  }

  .install-cli-btn {
    background: var(--accent-cobalt);
    border-color: var(--accent-cobalt);
    color: #FFFFFF;
  }

  .install-cli-btn:hover { background: #1E40AF; }
  .copy-btn:hover { background: var(--accent-cobalt-soft); color: var(--accent-cobalt); border-color: #93C5FD; }
  .copy-btn.copied, .install-cli-btn.copied { background: var(--accent-emerald-soft); color: var(--accent-emerald); border-color: #34D399; }

  .agent-links { display: flex; flex-wrap: wrap; gap: 8px; padding-top: 6px; border-top: 1px dashed var(--line-border); }

  /* Panel 3: Token Ledger */
  .section-note {
    background: var(--bg-surface);
    border: 1px solid var(--line-border);
    border-radius: var(--radius-md);
    padding: 13px 16px;
    margin-bottom: 16px;
    font-size: 13.5px;
    color: var(--ink-secondary);
    box-shadow: var(--shadow-card);
  }

  .kpi-grid { display: grid; grid-template-columns: repeat(auto-fit, minmax(260px, 1fr)); gap: 14px; margin-bottom: 18px; }
  .kpi-card { background: var(--bg-surface); border: 1.5px solid var(--line-border); border-radius: var(--radius-lg); padding: 16px 18px; box-shadow: var(--shadow-card); }
  .kpi-card.highlight { border-color: #93C5FD; }
  .kpi-label { font-size: 12.5px; font-weight: 700; color: var(--ink-muted); margin-bottom: 6px; }
  .kpi-value { font-size: 26px; font-weight: 800; font-family: ui-monospace, Consolas, monospace; }
  .kpi-sub { margin-top: 6px; font-size: 12.5px; color: var(--ink-secondary); }

  .ledger-toolbar { display: flex; flex-wrap: wrap; align-items: center; justify-content: space-between; gap: 10px; margin-bottom: 12px; }
  .sort-group { display: inline-flex; gap: 6px; flex-wrap: wrap; }
  .sort-btn { padding: 6px 12px; border-radius: 8px; border: 1px solid var(--line-strong); background: var(--bg-surface); color: var(--ink-secondary); font-size: 12.5px; font-weight: 650; cursor: pointer; }
  .sort-btn.active { background: var(--accent-cobalt-soft); color: var(--accent-cobalt); border-color: #93C5FD; }

  .ledger-agent-card { background: var(--bg-surface); border: 1.5px solid var(--line-border); border-radius: var(--radius-lg); padding: 18px; box-shadow: var(--shadow-card); margin-bottom: 14px; }
  .ledger-agent-head { display: flex; flex-wrap: wrap; align-items: center; justify-content: space-between; gap: 10px; padding-bottom: 12px; border-bottom: 1px solid var(--bg-subtle); margin-bottom: 14px; }
  .pool-split-grid { display: grid; grid-template-columns: repeat(auto-fit, minmax(280px, 1fr)); gap: 12px; margin-bottom: 12px; }
  .pool-stat-box { background: #F8FAFC; border: 1px solid var(--line-border); border-radius: 10px; padding: 12px 14px; }
  .pool-stat-title { font-size: 13px; font-weight: 750; margin-bottom: 6px; display: flex; justify-content: space-between; }
  .stat-kv-row { display: flex; flex-wrap: wrap; gap: 10px 14px; font-size: 12.5px; color: var(--ink-secondary); }
  .model-chips { display: flex; flex-wrap: wrap; gap: 7px; padding-top: 10px; border-top: 1px dashed var(--line-border); }
  .model-chip { font-size: 12px; font-family: ui-monospace, Consolas, monospace; background: var(--bg-subtle); border: 1px solid var(--line-border); padding: 3px 9px; border-radius: 6px; }

  .save-dock {
    position: fixed;
    left: 0;
    right: 0;
    bottom: 0;
    background: rgba(255, 255, 255, 0.95);
    backdrop-filter: blur(8px);
    border-top: 1px solid var(--line-strong);
    padding: 12px 20px;
    z-index: 50;
  }

  .save-dock.hidden { display: none; }
  .save-dock-inner { max-width: 980px; margin: 0 auto; display: flex; align-items: center; justify-content: space-between; gap: 12px; flex-wrap: wrap; }
  .status-toast { font-size: 13.5px; font-weight: 650; color: var(--ink-secondary); }
  .status-toast.dirty { color: var(--accent-amber); }
  .status-toast.saved { color: var(--accent-emerald); }
  .dock-actions { display: flex; align-items: center; gap: 10px; }
  .reset-btn { padding: 9px 14px; border-radius: 9px; border: 1px solid var(--line-strong); background: var(--bg-surface); color: var(--ink-secondary); font-size: 13.5px; font-weight: 650; cursor: pointer; }
  .save-btn { padding: 9px 20px; border-radius: 9px; border: none; background: var(--accent-cobalt); color: #FFFFFF; font-size: 14px; font-weight: 700; cursor: pointer; box-shadow: 0 2px 6px rgba(29, 78, 216, 0.25); }
  .save-btn:hover { background: #1E40AF; }

  @media (max-width: 640px) {
    .shell { padding: 16px 12px 135px; }
    .agents-grid { grid-template-columns: 1fr; }
    .card-top { flex-direction: column; }
    .card-controls { width: 100%; justify-content: space-between; padding-left: 46px; }
    .guard-row, .structured-links-grid { margin-left: 0; }
  }
</style>
</head>
<body>
  <main class="shell">
    <header class="topbar">
      <div>
        <div class="brand-eyebrow">⚡ AGY 隐藏额度开关 · 本地可视化控制台（兼容 Windows &amp; macOS）</div>
        <h1 class="brand-title">多资源池顺位调度 · 7大官方Agent · 双池账单</h1>
        <p class="brand-sub">100% Google 官方合规权益，自由拖动决定每一轮先消耗哪个池子、保留哪个池子。</p>
      </div>
    </header>

    <!-- Structured 3-Step Self-Check Bar -->
    <section class="quick-check-strip" aria-label="官方账号与权益三步速查" data-testid="quick-check-strip">
      <div class="quick-step-card">
        <div class="quick-step-head">① 确认订阅档位（我是 Pro 还是 Ultra？）</div>
        <div class="quick-step-links">
          <a class="ext-link" href="https://one.google.com/settings" target="_blank" rel="noopener noreferrer">查当前 Google One 档位 ↗</a>
          <a class="ext-link" href="https://one.google.com/about/google-ai-plans/" target="_blank" rel="noopener noreferrer">Pro / Ultra 权益对比 ↗</a>
        </div>
      </div>
      <div class="quick-step-card">
        <div class="quick-step-head">② 领取每月 $100 / $40 官方云赠金</div>
        <div class="quick-step-links">
          <a class="ext-link" href="https://developers.google.com/program/my-benefits" target="_blank" rel="noopener noreferrer">一键领取开发者月度赠金 ↗</a>
          <a class="ext-link" href="https://console.cloud.google.com/billing" target="_blank" rel="noopener noreferrer">GCP 赠金明细与到期日 ↗</a>
        </div>
      </div>
      <div class="quick-step-card">
        <div class="quick-step-head">③ 申请 API Key 与锁死月度消费上限</div>
        <div class="quick-step-links">
          <a class="ext-link" href="https://aistudio.google.com/api-keys" target="_blank" rel="noopener noreferrer">申请 API Key ↗</a>
          <a class="ext-link" href="https://aistudio.google.com/spend" target="_blank" rel="noopener noreferrer">设 Spend 月度封顶 ↗</a>
          <a class="ext-link" href="https://aistudio.google.com/billing" target="_blank" rel="noopener noreferrer">查赠金余额 ↗</a>
        </div>
      </div>
    </section>

    <nav class="nav-tabs" role="tablist" aria-label="主功能菜单">
      <button type="button" class="nav-tab active" data-tab="priority" data-testid="nav-tab-priority" role="tab" aria-selected="true">
        ⚡ 额度顺位与开关
      </button>
      <button type="button" class="nav-tab" data-tab="agents" data-testid="nav-tab-agents" role="tab" aria-selected="false">
        🧰 7大官方Agent · 安装与登录
      </button>
      <button type="button" class="nav-tab" data-tab="tokens" data-testid="nav-tab-tokens" role="tab" aria-selected="false">
        📊 双池 Token 消耗账单
      </button>
    </nav>

    <!-- MENU 1: Priority & Switch -->
    <section id="panel-priority" class="tab-panel active" role="tabpanel">
      <div class="panel1-toolbar">
        <span style="font-size:13px;color:var(--ink-muted);">↕ 按住左侧把手上下拖动（或点 ↑↓）调序；点右下角保存后，Agent 下一轮立即按新顺位调用</span>
        <div class="model-select-box">
          <label class="model-select-label" for="modelVariantSelect">外部池默认模型</label>
          <select id="modelVariantSelect" class="model-select" data-testid="model-variant-select">
            <option value="gemini-4-neon#high">Gemini 4 Neon High（推荐满血）</option>
            <option value="gemini-4-neon">Gemini 4 Neon（标准档）</option>
            <option value="gemini-4-carbon#high">Gemini 4 Carbon High</option>
            <option value="gemini-4-hydrogen">Gemini 4 Hydrogen</option>
          </select>
        </div>
      </div>

      <section class="circuit-banner" aria-live="polite" data-testid="live-circuit-banner">
        <div class="circuit-header">
          <div class="circuit-title"><span class="pulse-dot"></span> 下一轮任务实际调用链路预览</div>
          <div class="circuit-updated" id="updatedAtLabel">读取中...</div>
        </div>
        <div class="circuit-flow" id="circuitFlowNodes"></div>
        <p class="circuit-explain" id="circuitPlainExplain"></p>
      </section>

      <div class="pool-list" id="poolList" data-testid="pool-card-list"></div>
    </section>

    <!-- MENU 2: 7 Official Agents Hub -->
    <section id="panel-agents" class="tab-panel" role="tabpanel">
      <div class="agents-toolbar">
        <div style="font-size:13.5px;color:var(--ink-secondary);">
          💡 支持<strong>一键拉起本机终端自动安装 CLI</strong>与<strong>一键复制登录指令</strong>（已自动匹配当前系统命令行语法，也可手动切换）：
        </div>
        <div class="os-switch" role="group" aria-label="命令行操作系统切换">
          <button type="button" class="os-btn" data-os="mac" id="osBtnMac" data-testid="os-btn-mac">🍎 macOS / Linux</button>
          <button type="button" class="os-btn" data-os="win" id="osBtnWin" data-testid="os-btn-win">🪟 Windows</button>
        </div>
      </div>
      <div class="agents-grid" id="agentsGrid" data-testid="agents-grid"></div>
    </section>

    <!-- MENU 3: Dual-Pool Token Ledger -->
    <section id="panel-tokens" class="tab-panel" role="tabpanel">
      <div class="section-note">
        🔒 <strong>统计边界</strong>：自动汇总本机 7 款第三方 Agent 的历史本地记录，<strong>100% 仅统计来自「Ultra 免Key直连池」与「Google API Key 赠金池」两大资源池的 Token</strong>（非此二池的其它模型已全部剔除）；用过多款工具时按顺序全部列出。
      </div>

      <div class="kpi-grid" id="tokenKpiGrid" data-testid="token-kpi-grid"></div>

      <div class="ledger-toolbar">
        <div style="font-size:13.5px;font-weight:700;" id="usedAgentsCountLabel">已产生双池消耗的工具明细</div>
        <div class="sort-group">
          <button type="button" class="sort-btn active" id="sortByOrderBtn" data-testid="sort-by-order-btn">按首次启用先后顺序</button>
          <button type="button" class="sort-btn" id="sortByTokensBtn" data-testid="sort-by-tokens-btn">按总消耗从高到低</button>
          <button type="button" class="sort-btn" id="refreshTokensBtn" data-testid="refresh-tokens-btn">↻ 刷新数据</button>
        </div>
      </div>

      <div id="usedAgentsLedgerList" data-testid="used-agents-ledger-list"></div>
      <div id="unusedAgentsFootnote" class="section-note" style="margin-top:14px;"></div>
    </section>
  </main>

  <footer class="save-dock" id="saveDock">
    <div class="save-dock-inner">
      <div class="status-toast" id="statusToast" data-testid="status-toast">当前显示为已生效配置</div>
      <div class="dock-actions">
        <button type="button" class="reset-btn" id="resetDefaultBtn" data-testid="reset-default-btn">恢复推荐顺序</button>
        <button type="button" class="save-btn" id="savePolicyBtn" data-testid="save-policy-btn">保存配置（下一轮立即生效）</button>
      </div>
    </div>
  </footer>

<script>
  const POOL_META = {
    ultra_plan: {
      title: "Ultra 免 Key 直连套餐池（7 大第三方 Agent 独立月度池）",
      desc: "Google 官方给 OpenCode、OpenClaw、fx、Pi 等 7 款工具单独开的免 Key 满血池，完全不扣 AGY 自身周限额；满 7 天登录到期时会自动无缝接力并弹桌面提醒重登。",
      applyGroupTitle: "资格核验与官方接入",
      applyLinks: [
        { label: "查我是 Pro 还是 Ultra ↗", url: "https://one.google.com/settings" },
        { label: "开通/升级 Google AI Ultra ↗", url: "https://one.google.com/about/google-ai-plans/" }
      ],
      manageGroupTitle: "第三方连接与权限管理",
      manageLinks: [
        { label: "7 大 Agent 官方接入文档 (ai.dev/connect) ↗", url: "https://ai.dev/connect" },
        { label: "管理/续期已连接的第三方应用 ↗", url: "https://myaccount.google.com/connections" }
      ]
    },
    api_key: {
      title: "API Key 池（含每月赠送的 $100 / $140 开发者云赠金）",
      desc: "通过 AI Studio API Key 抵扣每月赠送的 $100（Ultra）/ $40（Pro）GCP 赠金；需要把 API Key 留给其它场景时，可随时关闭它或将它拖到 AGY 后面保留不消耗。",
      applyGroupTitle: "领赠金与申请密钥",
      applyLinks: [
        { label: "一键领取每月 $100/$40 赠金 ↗", url: "https://developers.google.com/program/my-benefits" },
        { label: "申请/管理 AI Studio API Key ↗", url: "https://aistudio.google.com/api-keys" }
      ],
      manageGroupTitle: "额度上限与余额查询",
      manageLinks: [
        { label: "查看/设置 Spend 月度消费封顶 ↗", url: "https://aistudio.google.com/spend" },
        { label: "查可用赠金与预存余额 (Billing) ↗", url: "https://aistudio.google.com/billing" },
        { label: "GCP 赠金明细总表 ↗", url: "https://console.cloud.google.com/billing" }
      ]
    },
    agy_native: {
      title: "AGY 自有套餐额度（Antigravity 客户端内置模型）",
      desc: "保底必选项（锁定开启不可关），支持自由拖动顺位：拖到第 1 位即全程只用 AGY；拖到 API Key 前面即可优先用 AGY、把 API Key 完整留存。",
      applyGroupTitle: "客户端与套餐说明",
      applyLinks: [
        { label: "Antigravity 官方网站与额度说明 ↗", url: "https://antigravity.google/" }
      ],
      manageGroupTitle: "订阅账单周期",
      manageLinks: [
        { label: "查看 Google One 续订与账单日 ↗", url: "https://one.google.com/settings" }
      ]
    }
  };

  let state = { modelVariant: "gemini-4-neon#high", updatedAt: "", pools: [] };
  let agentsCatalog = [];
  let selectedOs = "win";
  let tokenLedger = null;
  let tokenSortMode = "order";
  let dragSrcIndex = null;

  function formatCompactCn(n) {
    const num = Number(n || 0);
    if (num >= 100000000) return (num / 100000000).toFixed(2) + " 亿";
    if (num >= 10000) return (num / 10000).toFixed(1) + " 万";
    return num.toLocaleString("zh-CN");
  }

  function formatExact(n) {
    return Number(n || 0).toLocaleString("zh-CN");
  }

  async function copyTextWithFeedback(text, btnEl) {
    try {
      if (navigator.clipboard && navigator.clipboard.writeText) {
        await navigator.clipboard.writeText(text);
      } else {
        const ta = document.createElement("textarea");
        ta.value = text;
        document.body.appendChild(ta);
        ta.select();
        document.execCommand("copy");
        document.body.removeChild(ta);
      }
      const oldText = btnEl.textContent;
      btnEl.classList.add("copied");
      btnEl.textContent = "✓ 已复制";
      setTimeout(() => {
        btnEl.classList.remove("copied");
        btnEl.textContent = oldText;
      }, 1500);
    } catch (e) {
      btnEl.textContent = "复制失败";
    }
  }

  function setOsMode(osMode) {
    selectedOs = osMode === "mac" ? "mac" : "win";
    document.getElementById("osBtnMac").classList.toggle("active", selectedOs === "mac");
    document.getElementById("osBtnWin").classList.toggle("active", selectedOs === "win");
    renderAgentsCatalog();
  }

  document.getElementById("osBtnMac").addEventListener("click", () => setOsMode("mac"));
  document.getElementById("osBtnWin").addEventListener("click", () => setOsMode("win"));

  document.querySelectorAll(".nav-tab").forEach(tabBtn => {
    tabBtn.addEventListener("click", () => {
      const target = tabBtn.getAttribute("data-tab");
      document.querySelectorAll(".nav-tab").forEach(b => {
        const active = b.getAttribute("data-tab") === target;
        b.classList.toggle("active", active);
        b.setAttribute("aria-selected", String(active));
      });
      document.querySelectorAll(".tab-panel").forEach(p => {
        p.classList.toggle("active", p.id === `panel-${target}`);
      });
      document.getElementById("saveDock").classList.toggle("hidden", target !== "priority");
      if (target === "tokens" && !tokenLedger) loadTokenLedger();
    });
  });

  function computeChain(pools) {
    const out = [];
    let agyReached = false;
    let activeIdx = 0;
    pools.forEach((p, i) => {
      const enabled = p.id === "agy_native" ? true : Boolean(p.enabled);
      if (!enabled) {
        out.push({ ...p, index: i, status: "disabled", activeOrder: null });
      } else if (agyReached) {
        out.push({ ...p, index: i, status: "preserved", activeOrder: null });
      } else {
        activeIdx += 1;
        out.push({ ...p, index: i, status: "active", activeOrder: activeIdx });
        if (p.id === "agy_native") agyReached = true;
      }
    });
    return out;
  }

  function markDirty(msg) {
    const toast = document.getElementById("statusToast");
    toast.className = "status-toast dirty";
    toast.textContent = msg || "已调整顺位或开关，请点击右侧「保存配置」立即生效";
  }

  function renderCircuit() {
    const chain = computeChain(state.pools);
    const flowEl = document.getElementById("circuitFlowNodes");
    flowEl.innerHTML = "";
    const shortName = { ultra_plan: "Ultra 免Key直连池", api_key: "API Key（赠金/密钥）", agy_native: "AGY 自有额度" };

    chain.forEach((item, idx) => {
      if (idx > 0) {
        const arrow = document.createElement("span");
        arrow.className = "flow-arrow";
        arrow.textContent = "→";
        flowEl.appendChild(arrow);
      }
      const badge = document.createElement("span");
      if (item.status === "active") {
        badge.className = "flow-node active";
        badge.textContent = `第 ${item.activeOrder} 顺位：${shortName[item.id]}`;
      } else if (item.status === "preserved") {
        badge.className = "flow-node preserved";
        badge.textContent = `保留不消耗：${shortName[item.id]}`;
      } else {
        badge.className = "flow-node disabled";
        badge.textContent = `已关闭：${shortName[item.id]}`;
      }
      flowEl.appendChild(badge);
    });

    const activeOnes = chain.filter(c => c.status === "active");
    const preservedOnes = chain.filter(c => c.status === "preserved");
    const explainEl = document.getElementById("circuitPlainExplain");

    if (activeOnes.length === 1 && activeOnes[0].id === "agy_native") {
      const extra = preservedOnes.length > 0
        ? `（排在 AGY 后面的 ${preservedOnes.map(p => shortName[p.id]).join("、")} 不会被调用，额度完整保留）`
        : "（外部资源池均已关闭，不再尝试外部调用）";
      explainEl.textContent = `下一轮任务将直接由 AGY 自有额度完成 ${extra}。`;
    } else {
      const stepsText = activeOnes.map((a, idx) =>
        idx === 0 ? `优先调用「${shortName[a.id]}」` : `不可用时 0 打断切到「${shortName[a.id]}」（7 天登录到期会同步弹桌面显性提醒重登）`
      ).join("，");
      const preserveNote = preservedOnes.length > 0
        ? `；排在 AGY 后面的「${preservedOnes.map(p => shortName[p.id]).join("、")}」将被完整保留不消耗。`
        : "。";
      explainEl.textContent = `下一轮任务将${stepsText}${preserveNote}`;
    }

    document.getElementById("updatedAtLabel").textContent = state.updatedAt ? `上次保存: ${state.updatedAt}` : "";
  }

  function movePool(fromIdx, toIdx) {
    if (toIdx < 0 || toIdx >= state.pools.length || fromIdx === toIdx) return;
    const copy = [...state.pools];
    const [moved] = copy.splice(fromIdx, 1);
    copy.splice(toIdx, 0, moved);
    state.pools = copy;
    markDirty();
    renderPriorityPanel();
  }

  function renderCards() {
    const listEl = document.getElementById("poolList");
    listEl.innerHTML = "";
    const chain = computeChain(state.pools);

    chain.forEach((item, idx) => {
      const meta = POOL_META[item.id];
      const card = document.createElement("article");
      card.className = `pool-card is-${item.status}`;
      card.setAttribute("draggable", "true");
      card.setAttribute("data-pool-id", item.id);
      card.setAttribute("data-testid", `pool-card-${item.id}`);

      card.addEventListener("dragstart", (e) => {
        dragSrcIndex = idx;
        card.classList.add("dragging");
        e.dataTransfer.effectAllowed = "move";
        e.dataTransfer.setData("text/plain", String(idx));
      });
      card.addEventListener("dragend", () => {
        dragSrcIndex = null;
        card.classList.remove("dragging");
        document.querySelectorAll(".pool-card").forEach(el => el.classList.remove("drag-over"));
      });
      card.addEventListener("dragover", (e) => { e.preventDefault(); card.classList.add("drag-over"); });
      card.addEventListener("dragleave", () => card.classList.remove("drag-over"));
      card.addEventListener("drop", (e) => {
        e.preventDefault();
        card.classList.remove("drag-over");
        const from = dragSrcIndex !== null ? dragSrcIndex : Number(e.dataTransfer.getData("text/plain"));
        if (!Number.isNaN(from) && from !== idx) movePool(from, idx);
      });

      let rankLabel = "";
      if (item.status === "active") {
        rankLabel = `<span class="rank-pill active" data-testid="rank-pill-${item.id}">第 ${item.activeOrder} 顺位出场</span>`;
      } else if (item.status === "preserved") {
        rankLabel = `<span class="rank-pill preserved" data-testid="rank-pill-${item.id}">排在 AGY 之后 · 额度自动保留</span>`;
      } else {
        rankLabel = `<span class="rank-pill disabled" data-testid="rank-pill-${item.id}">已关闭 · 不参与调用</span>`;
      }

      const isLocked = item.id === "agy_native";
      const isOn = isLocked ? true : Boolean(item.enabled);
      const toggleClass = isLocked ? "switch-btn locked" : (isOn ? "switch-btn on" : "switch-btn");
      const toggleText = isLocked ? "🔒 常驻开启（不可关）" : (isOn ? "已开启" : "已关闭");

      const guardHtml = item.id === "api_key" ? `
        <label class="guard-row" data-testid="prepay-guard-row">
          <input type="checkbox" data-testid="prepay-guard-checkbox" ${item.protectPrepayCash !== false ? "checked" : ""} />
          <span><strong>保护自费预存零钱</strong>：当官方 $100/$40 赠金用完为 $0 时保持关闭，防止月度封顶清零后误扣 Prepay 余额</span>
        </label>
      ` : "";

      const applyLinksHtml = meta.applyLinks.map(lk => `<a class="ext-link" href="${lk.url}" target="_blank" rel="noopener noreferrer">${lk.label}</a>`).join("");
      const manageLinksHtml = meta.manageLinks.map(lk => `<a class="ext-link" href="${lk.url}" target="_blank" rel="noopener noreferrer">${lk.label}</a>`).join("");

      card.innerHTML = `
        <div class="card-top">
          <div class="card-left">
            <div class="drag-handle" title="按住上下拖动调整顺位" aria-label="按住上下拖动">⋮⋮</div>
            <div>
              ${rankLabel}
              <h2 class="pool-name">${meta.title}</h2>
              <p class="pool-desc">${meta.desc}</p>
            </div>
          </div>
          <div class="card-controls">
            <div class="move-btns">
              <button type="button" class="move-btn" data-action="up" data-testid="move-up-${item.id}" title="上移一位" ${idx === 0 ? "disabled" : ""}>↑</button>
              <button type="button" class="move-btn" data-action="down" data-testid="move-down-${item.id}" title="下移一位" ${idx === chain.length - 1 ? "disabled" : ""}>↓</button>
            </div>
            <button type="button" class="${toggleClass}" data-action="toggle" data-testid="toggle-${item.id}" aria-pressed="${isOn}">
              <span class="switch-dot"></span>
              <span>${toggleText}</span>
            </button>
          </div>
        </div>
        ${guardHtml}
        <div class="structured-links-grid">
          <div class="link-group-box">
            <span class="link-group-title">${meta.applyGroupTitle}</span>
            <div class="link-pills-wrap">${applyLinksHtml}</div>
          </div>
          <div class="link-group-box">
            <span class="link-group-title">${meta.manageGroupTitle}</span>
            <div class="link-pills-wrap">${manageLinksHtml}</div>
          </div>
        </div>
      `;

      card.querySelector('[data-action="up"]').addEventListener("click", () => movePool(idx, idx - 1));
      card.querySelector('[data-action="down"]').addEventListener("click", () => movePool(idx, idx + 1));
      card.querySelector('[data-action="toggle"]').addEventListener("click", () => {
        if (isLocked) {
          const toast = document.getElementById("statusToast");
          toast.className = "status-toast dirty";
          toast.textContent = "提示：AGY 自有额度作为保底必选项常驻开启；你可通过上下拖动决定它排第几顺位出场。";
          return;
        }
        state.pools[idx].enabled = !state.pools[idx].enabled;
        markDirty();
        renderPriorityPanel();
      });

      if (item.id === "api_key") {
        card.querySelector('[data-testid="prepay-guard-checkbox"]').addEventListener("change", (ev) => {
          state.pools[idx].protectPrepayCash = ev.target.checked;
          markDirty();
        });
      }
      listEl.appendChild(card);
    });
  }

  function renderPriorityPanel() {
    document.getElementById("modelVariantSelect").value = state.modelVariant || "gemini-4-neon#high";
    renderCircuit();
    renderCards();
  }

  function renderAgentsCatalog() {
    const grid = document.getElementById("agentsGrid");
    grid.innerHTML = "";
    const osLabel = selectedOs === "mac" ? "macOS / Linux" : "Windows";

    agentsCatalog.forEach((ag, index) => {
      const card = document.createElement("article");
      card.className = `agent-card ${ag.recommended ? "recommended" : ""}`;
      card.setAttribute("data-testid", `agent-card-${ag.id}`);

      const installCmd = selectedOs === "mac" ? ag.installCmdMac : ag.installCmdWin;
      const installBadge = ag.installed
        ? `<span class="badge-installed" data-testid="installed-badge-${ag.id}">✅ 本机已安装</span>`
        : `<span class="badge-not-installed">未检测到本地命令</span>`;
      const recBadge = ag.recommended ? `<span class="badge-rec">主力推荐</span>` : "";
      const ghLabel = ag.githubLabel || "GitHub 仓库 ↗";

      card.innerHTML = `
        <div>
          <div class="agent-title-row">
            <h3 class="agent-name">${index + 1}. ${ag.name}</h3>
            <span class="agent-vendor">by ${ag.vendor}</span>
            ${recBadge}
            ${installBadge}
          </div>
          <p class="agent-tagline">${ag.tagline}</p>
        </div>

        <div class="cmd-group">
          <div class="cmd-box">
            <div class="cmd-meta">
              <span class="cmd-label">${osLabel} 安装命令</span>
              <code class="cmd-code">${installCmd}</code>
            </div>
            <div class="cmd-actions">
              <button type="button" class="copy-btn" data-copy="${encodeURIComponent(installCmd)}" data-testid="copy-install-${ag.id}">复制</button>
              <button type="button" class="install-cli-btn" data-install-id="${ag.id}" data-testid="auto-install-${ag.id}">⚡ 一键安装</button>
            </div>
          </div>

          <div class="cmd-box">
            <div class="cmd-meta">
              <span class="cmd-label" style="color:var(--accent-cobalt);">Ultra 免 Key 直连池登录命令（池子 ①）</span>
              <code class="cmd-code">${ag.ultraLoginCmd}</code>
            </div>
            <div class="cmd-actions">
              <button type="button" class="copy-btn" data-copy="${encodeURIComponent(ag.ultraLoginCmd)}" data-testid="copy-ultra-login-${ag.id}">复制登录</button>
            </div>
          </div>

          <div class="cmd-box">
            <div class="cmd-meta">
              <span class="cmd-label" style="color:var(--accent-emerald);">Pro / Ultra 赠金 API Key 登录（池子 ②）</span>
              <code class="cmd-code">${ag.apiLoginCmd}</code>
            </div>
            <div class="cmd-actions">
              <button type="button" class="copy-btn" data-copy="${encodeURIComponent(ag.apiLoginCmd)}" data-testid="copy-api-login-${ag.id}">复制登录</button>
            </div>
          </div>
        </div>

        <div style="font-size:12px;color:var(--ink-muted);">说明：${ag.loginNote}</div>

        <div class="agent-links">
          <a class="ext-link" href="${ag.website}" target="_blank" rel="noopener noreferrer">官方网站 ↗</a>
          <a class="ext-link" href="${ag.github}" target="_blank" rel="noopener noreferrer">${ghLabel}</a>
        </div>
      `;

      card.querySelectorAll(".copy-btn").forEach(btn => {
        btn.addEventListener("click", () => copyTextWithFeedback(decodeURIComponent(btn.getAttribute("data-copy")), btn));
      });

      const instBtn = card.querySelector("[data-install-id]");
      instBtn.addEventListener("click", async () => {
        instBtn.disabled = true;
        const orig = instBtn.textContent;
        instBtn.textContent = "拉起终端中...";
        try {
          const resp = await fetch("/api/install-agent", {
            method: "POST",
            headers: { "Content-Type": "application/json" },
            body: JSON.stringify({ agentId: ag.id })
          });
          const res = await resp.json();
          if (res.ok) {
            instBtn.classList.add("copied");
            instBtn.textContent = "✓ 已在终端启动";
          } else {
            instBtn.textContent = "请复制命令安装";
          }
        } catch (e) {
          instBtn.textContent = "请复制命令安装";
        } finally {
          setTimeout(() => {
            instBtn.disabled = false;
            instBtn.classList.remove("copied");
            instBtn.textContent = orig;
          }, 2500);
        }
      });

      grid.appendChild(card);
    });
  }

  function renderTokenLedger() {
    if (!tokenLedger) return;
    const kpiGrid = document.getElementById("tokenKpiGrid");
    const uPool = tokenLedger.pools.ultra_plan;
    const aPool = tokenLedger.pools.api_key;

    kpiGrid.innerHTML = `
      <div class="kpi-card highlight" data-testid="kpi-grand-total">
        <div class="kpi-label">双池历史累计总消耗 Token</div>
        <div class="kpi-value">${formatCompactCn(tokenLedger.grandTotalTokens)}</div>
        <div class="kpi-sub">精确 ${formatExact(tokenLedger.grandTotalTokens)} Tokens · 共 ${formatExact(tokenLedger.grandTotalSessions)} 个会话 / ${formatExact(tokenLedger.grandTotalTurns)} 轮</div>
      </div>
      <div class="kpi-card" data-testid="kpi-ultra-pool">
        <div class="kpi-label" style="color:var(--accent-cobalt);">池子 ①：Ultra 免 Key 直连池累计</div>
        <div class="kpi-value" style="color:var(--accent-cobalt);">${formatCompactCn(uPool.totalTokens)}</div>
        <div class="kpi-sub">输入 ${formatCompactCn(uPool.inputTokens)} · 输出/思考 ${formatCompactCn(uPool.outputTokens + uPool.reasoningTokens)} · 缓存读 ${formatCompactCn(uPool.cacheReadTokens)} · 账单 $0.00</div>
      </div>
      <div class="kpi-card" data-testid="kpi-api-pool">
        <div class="kpi-label" style="color:var(--accent-emerald);">池子 ②：API Key 赠金池累计</div>
        <div class="kpi-value" style="color:var(--accent-emerald);">${formatCompactCn(aPool.totalTokens)}</div>
        <div class="kpi-sub">输入 ${formatCompactCn(aPool.inputTokens)} · 输出/思考 ${formatCompactCn(aPool.outputTokens + aPool.reasoningTokens)} · 缓存读 ${formatCompactCn(aPool.cacheReadTokens)} · 赠金抵扣估值 $${aPool.estimatedUsd.toFixed(2)}</div>
      </div>
    `;

    const listEl = document.getElementById("usedAgentsLedgerList");
    listEl.innerHTML = "";

    const sorted = [...tokenLedger.usedAgents];
    if (tokenSortMode === "tokens") {
      sorted.sort((a, b) => b.totalTokens - a.totalTokens);
    } else {
      sorted.sort((a, b) => (a.firstUsedMs || 9999999999999) - (b.firstUsedMs || 9999999999999));
    }

    document.getElementById("usedAgentsCountLabel").textContent =
      `已产生双池消耗的第三方 Agent（共 ${sorted.length} 款 · 扫描时间 ${tokenLedger.scannedAt}）`;

    if (sorted.length === 0) {
      listEl.innerHTML = `<div class="section-note">本机暂未检出这两大 Google 资源池的历史记录；使用任一支持工具调用一次后会自动按序展示。</div>`;
    } else {
      sorted.forEach((ag, idx) => {
        const up = ag.pools.ultra_plan;
        const ap = ag.pools.api_key;
        const chipsHtml = (ag.modelList || []).map(m => {
          const pTag = m.pool === "ultra_plan" ? "Ultra直连" : "API赠金";
          return `<span class="model-chip">[${pTag}] ${m.model}: ${formatCompactCn(m.totalTokens)} (${m.turns}轮)</span>`;
        }).join("");

        const box = document.createElement("article");
        box.className = "ledger-agent-card";
        box.setAttribute("data-testid", `ledger-agent-${ag.id}`);
        box.innerHTML = `
          <div class="ledger-agent-head">
            <div>
              <span class="rank-pill active" style="margin-right:6px;">#${idx + 1}</span>
              <strong style="font-size:17px;">${ag.name}</strong>
              <span style="font-size:12.5px;color:var(--ink-muted);margin-left:6px;">${ag.vendor}</span>
              <div style="font-size:12px;color:var(--ink-muted);margin-top:3px;">
                记录区间：${ag.firstUsedAt || "-"} 至 ${ag.lastUsedAt || "-"} · ${formatExact(ag.totalSessions)} 个会话 / ${formatExact(ag.totalTurns)} 轮
              </div>
            </div>
            <div style="text-align:right;">
              <div style="font-size:12px;color:var(--ink-muted);">该工具双池合计</div>
              <div style="font-size:21px;font-weight:800;font-family:ui-monospace,Consolas,monospace;color:var(--accent-cobalt);">
                ${formatCompactCn(ag.totalTokens)} <span style="font-size:12px;font-weight:600;">(${formatExact(ag.totalTokens)})</span>
              </div>
            </div>
          </div>
          <div class="pool-split-grid">
            <div class="pool-stat-box">
              <div class="pool-stat-title"><span style="color:var(--accent-cobalt);">池子 ① Ultra 免 Key 直连池</span><span>${formatCompactCn(up.totalTokens)}</span></div>
              <div class="stat-kv-row">
                <span>会话: <strong>${formatExact(up.sessions)}</strong></span>
                <span>轮次: <strong>${formatExact(up.turns)}</strong></span>
                <span>输入: <strong>${formatCompactCn(up.inputTokens)}</strong></span>
                <span>输出: <strong>${formatCompactCn(up.outputTokens)}</strong></span>
                <span>思考: <strong>${formatCompactCn(up.reasoningTokens)}</strong></span>
                <span>缓存读: <strong>${formatCompactCn(up.cacheReadTokens)}</strong></span>
              </div>
            </div>
            <div class="pool-stat-box">
              <div class="pool-stat-title"><span style="color:var(--accent-emerald);">池子 ② API Key 赠金池</span><span>${formatCompactCn(ap.totalTokens)}</span></div>
              <div class="stat-kv-row">
                <span>会话: <strong>${formatExact(ap.sessions)}</strong></span>
                <span>轮次: <strong>${formatExact(ap.turns)}</strong></span>
                <span>输入: <strong>${formatCompactCn(ap.inputTokens)}</strong></span>
                <span>输出: <strong>${formatCompactCn(ap.outputTokens)}</strong></span>
                <span>思考: <strong>${formatCompactCn(ap.reasoningTokens)}</strong></span>
                <span>缓存读: <strong>${formatCompactCn(ap.cacheReadTokens)}</strong></span>
                <span>折算抵扣: <strong>$${ap.estimatedUsd.toFixed(2)}</strong></span>
              </div>
            </div>
          </div>
          <div class="model-chips">${chipsHtml}</div>
        `;
        listEl.appendChild(box);
      });
    }

    const unusedNames = (tokenLedger.unusedAgents || []).map(u => `${u.name}${u.installed ? "（已安装·暂无双池记录）" : "（未安装）"}`).join("、");
    document.getElementById("unusedAgentsFootnote").textContent =
      unusedNames ? `其余暂未在本机检出双池消耗记录的官方支持工具：${unusedNames}。使用任意多款工具后均会在此按顺序完整列出。` : "";
  }

  async function loadTokenLedger() {
    const resp = await fetch("/api/tokens", { cache: "no-store" });
    tokenLedger = await resp.json();
    renderTokenLedger();
  }

  async function bootstrap() {
    const [polResp, agResp] = await Promise.all([
      fetch("/api/policy", { cache: "no-store" }),
      fetch("/api/agents", { cache: "no-store" })
    ]);
    const polData = await polResp.json();
    const agData = await agResp.json();
    state = polData.policy;
    agentsCatalog = agData.agents || [];
    const ua = navigator.userAgent.toLowerCase();
    const defaultOs = agData.hostOs || (ua.includes("mac") ? "mac" : "win");
    renderPriorityPanel();
    setOsMode(defaultOs);
    loadTokenLedger();
  }

  document.getElementById("sortByOrderBtn").addEventListener("click", () => {
    tokenSortMode = "order";
    document.getElementById("sortByOrderBtn").classList.add("active");
    document.getElementById("sortByTokensBtn").classList.remove("active");
    renderTokenLedger();
  });

  document.getElementById("sortByTokensBtn").addEventListener("click", () => {
    tokenSortMode = "tokens";
    document.getElementById("sortByTokensBtn").classList.add("active");
    document.getElementById("sortByOrderBtn").classList.remove("active");
    renderTokenLedger();
  });

  document.getElementById("refreshTokensBtn").addEventListener("click", () => loadTokenLedger());

  document.getElementById("modelVariantSelect").addEventListener("change", (e) => {
    state.modelVariant = e.target.value;
    markDirty();
    renderCircuit();
  });

  document.getElementById("resetDefaultBtn").addEventListener("click", () => {
    state.modelVariant = "gemini-4-neon#high";
    state.pools = [
      { id: "ultra_plan", enabled: true },
      { id: "api_key", enabled: false, protectPrepayCash: true },
      { id: "agy_native", enabled: true, lockedOn: true }
    ];
    markDirty("已恢复推荐顺序，点击右侧「保存配置」即可生效");
    renderPriorityPanel();
  });

  document.getElementById("savePolicyBtn").addEventListener("click", async () => {
    const btn = document.getElementById("savePolicyBtn");
    const toast = document.getElementById("statusToast");
    btn.disabled = true;
    btn.textContent = "保存中...";
    try {
      const resp = await fetch("/api/policy", {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify(state)
      });
      if (!resp.ok) throw new Error(`HTTP ${resp.status}`);
      const saved = await resp.json();
      state = saved.policy;
      renderPriorityPanel();
      toast.className = "status-toast saved";
      toast.textContent = `✅ 已保存并同步生效！下一轮顺序：${saved.sync.activeChainText}`;
    } catch (err) {
      toast.className = "status-toast dirty";
      toast.textContent = `❌ 保存失败：${err.message}`;
    } finally {
      btn.disabled = false;
      btn.textContent = "保存配置（下一轮立即生效）";
    }
  });

  bootstrap();
</script>
</body>
</html>
"""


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
        if self.path.startswith("/api/tokens"):
            self._send_json(200, collect_dual_pool_token_ledger())
            return
        if self.path in ("/", "/index.html"):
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

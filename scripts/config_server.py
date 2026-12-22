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
<title>AGY 额度开关</title>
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
    --green: #10B981;
    --green-soft: #ECFDF5;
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
    max-width: 640px;
    margin: 44px auto;
    padding: 0 16px;
  }

  /* Minimal Top Segmented Menu */
  .top-bar {
    display: flex;
    align-items: center;
    justify-content: space-between;
    gap: 12px;
    margin-bottom: 20px;
  }

  .brand {
    font-size: 15px;
    font-weight: 750;
    letter-spacing: -0.01em;
  }

  .nav {
    display: inline-flex;
    background: var(--subtle);
    padding: 3px;
    border-radius: 10px;
    gap: 2px;
  }

  .nav-btn {
    border: none;
    background: transparent;
    color: var(--ink-2);
    font-size: 13px;
    font-weight: 650;
    padding: 6px 14px;
    border-radius: 8px;
    cursor: pointer;
    transition: all 0.12s;
  }

  .nav-btn:hover { color: var(--ink); }
  .nav-btn.active {
    background: var(--card);
    color: var(--ink);
    box-shadow: 0 1px 2px rgba(15, 23, 42, 0.08);
  }

  .panel { display: none; }
  .panel.active { display: block; }

  /* Menu 1: 3 Ultra-Clean Draggable Rows */
  .pool-list {
    display: flex;
    flex-direction: column;
    gap: 8px;
  }

  .pool-item {
    background: var(--card);
    border: 1px solid var(--line);
    border-radius: var(--radius);
    transition: border-color 0.12s, opacity 0.12s;
  }

  .pool-item.off { opacity: 0.6; }
  .pool-item.drag-over { border-color: var(--blue); box-shadow: 0 0 0 3px rgba(37, 99, 235, 0.1); }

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
    gap: 10px;
    min-width: 0;
  }

  .grip {
    cursor: grab;
    user-select: none;
    color: var(--muted);
    font-size: 15px;
    padding: 0 3px;
  }

  .rank {
    width: 20px;
    height: 20px;
    border-radius: 50%;
    font-size: 11.5px;
    font-weight: 750;
    display: inline-flex;
    align-items: center;
    justify-content: center;
    background: var(--subtle);
    color: var(--muted);
    flex-shrink: 0;
  }

  .rank.on { background: var(--blue); color: #FFF; }

  .pool-name {
    font-size: 14.5px;
    font-weight: 680;
  }

  .pool-note {
    font-size: 11.5px;
    color: var(--muted);
  }

  .pool-right {
    display: flex;
    align-items: center;
    gap: 8px;
    flex-shrink: 0;
  }

  .quiet-link, .quiet-btn {
    border: none;
    background: transparent;
    color: var(--ink-2);
    font-size: 12px;
    font-weight: 550;
    text-decoration: none;
    padding: 4px 7px;
    border-radius: 6px;
    cursor: pointer;
  }

  .quiet-link:hover, .quiet-btn:hover { background: var(--subtle); color: var(--blue); }

  .arr-group { display: inline-flex; gap: 2px; }
  .arr-btn {
    border: none;
    background: transparent;
    color: var(--muted);
    width: 22px;
    height: 22px;
    border-radius: 5px;
    cursor: pointer;
    font-size: 12px;
  }
  .arr-btn:hover:not(:disabled) { background: var(--subtle); color: var(--ink); }
  .arr-btn:disabled { opacity: 0.25; cursor: default; }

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

  /* Progressive Drawer (API Key only) */
  .drawer {
    display: none;
    padding: 10px 16px 12px 46px;
    border-top: 1px solid var(--subtle);
    font-size: 12.5px;
    color: var(--ink-2);
  }

  .drawer.open { display: block; }

  .check-line {
    display: flex;
    align-items: center;
    gap: 7px;
    margin-bottom: 8px;
    cursor: pointer;
  }

  .check-line input { accent-color: var(--blue); }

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

  /* Menu 2: 7 Pills + 1 Clean Card */
  .sub-bar {
    display: flex;
    align-items: center;
    justify-content: space-between;
    gap: 8px;
    margin-bottom: 12px;
    flex-wrap: wrap;
  }

  .pills { display: flex; flex-wrap: wrap; gap: 6px; }

  .pill {
    border: 1px solid var(--line);
    background: var(--card);
    color: var(--ink-2);
    font-size: 12.5px;
    font-weight: 650;
    padding: 5px 11px;
    border-radius: 999px;
    cursor: pointer;
    display: inline-flex;
    align-items: center;
    gap: 5px;
  }

  .pill.active { background: var(--ink); color: #FFF; border-color: var(--ink); }
  .dot { width: 6px; height: 6px; border-radius: 50%; background: var(--green); }

  .mini-seg {
    display: inline-flex;
    background: var(--subtle);
    padding: 2px;
    border-radius: 7px;
  }

  .mini-seg button {
    border: none;
    background: transparent;
    color: var(--ink-2);
    font-size: 11.5px;
    font-weight: 650;
    padding: 4px 9px;
    border-radius: 5px;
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
    margin-bottom: 5px;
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
    padding: 4px 10px;
    border-radius: 6px;
    cursor: pointer;
    white-space: nowrap;
  }

  .act-btn.blue { background: var(--blue); border-color: var(--blue); color: #FFF; }
  .act-btn.done { background: var(--green-soft); border-color: #6EE7B7; color: var(--green); }

  /* Menu 3: 3 Numbers + Progressive Rows */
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
  .stat-v { font-size: 21px; font-weight: 800; font-family: ui-monospace, Consolas, monospace; }
  .stat-s { font-size: 11.5px; color: var(--muted); margin-top: 2px; }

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

  .u-more {
    display: none;
    padding: 10px 15px 12px;
    border-top: 1px solid var(--subtle);
    font-size: 12px;
    color: var(--ink-2);
    line-height: 1.7;
  }

  .u-more.open { display: block; }

  @media (max-width: 560px) {
    .wrap { margin: 18px auto; }
    .top-bar { flex-direction: column; align-items: stretch; }
    .nav { width: 100%; }
    .nav-btn { flex: 1; text-align: center; }
    .stats { grid-template-columns: 1fr; }
    .drawer { padding-left: 16px; }
  }
</style>
</head>
<body>
  <div class="wrap">
    <header class="top-bar">
      <div class="brand">⚡ AGY 额度开关</div>
      <nav class="nav" role="tablist">
        <button type="button" class="nav-btn active" data-tab="priority" data-testid="nav-tab-priority" role="tab">额度顺序</button>
        <button type="button" class="nav-btn" data-tab="agents" data-testid="nav-tab-agents" role="tab">工具登录</button>
        <button type="button" class="nav-btn" data-tab="tokens" data-testid="nav-tab-tokens" role="tab">用量统计</button>
      </nav>
    </header>

    <!-- MENU 1: Priority & Switches -->
    <section id="panel-priority" class="panel active">
      <div class="pool-list" id="poolList" data-testid="pool-card-list"></div>
      <div class="foot-actions">
        <div>
          <button type="button" class="quiet-btn" id="resetBtn" data-testid="reset-default-btn">恢复默认</button>
          <span class="status-msg" id="statusMsg" data-testid="status-toast"></span>
        </div>
        <button type="button" class="btn-save clean" id="saveBtn" data-testid="save-policy-btn">已生效</button>
      </div>
    </section>

    <!-- MENU 2: Single Selected Agent -->
    <section id="panel-agents" class="panel">
      <div class="sub-bar">
        <div class="pills" id="agentPills"></div>
        <div class="mini-seg">
          <button type="button" id="osWin" data-testid="os-btn-win">Windows</button>
          <button type="button" id="osMac" data-testid="os-btn-mac">macOS</button>
        </div>
      </div>
      <div id="agentStage" data-testid="agents-grid"></div>
    </section>

    <!-- MENU 3: Dual-Pool Tokens -->
    <section id="panel-tokens" class="panel">
      <div class="stats" id="kpiGrid" data-testid="token-kpi-grid"></div>
      <div id="usageList" data-testid="used-agents-ledger-list"></div>
    </section>
  </div>

<script>
  const NAMES = {
    ultra_plan: "Ultra 免 Key 直连",
    api_key: "API Key 赠金池",
    agy_native: "AGY 自有额度"
  };

  let state = { modelVariant: "gemini-4-neon#high", pools: [] };
  let dirty = false;
  let apiDrawerOpen = false;
  let agents = [];
  let curAgentId = "opencode";
  let curOs = "win";
  let curLogin = "ultra";
  let ledger = null;
  let openUsage = {};
  let dragIdx = null;

  function fmt(n) {
    const v = Number(n || 0);
    if (v >= 1e8) return (v / 1e8).toFixed(2) + " 亿";
    if (v >= 1e4) return (v / 1e4).toFixed(1) + " 万";
    return v.toLocaleString("zh-CN");
  }

  async function copy(txt, btn) {
    try {
      await navigator.clipboard.writeText(txt);
    } catch (_) {
      const t = document.createElement("textarea");
      t.value = txt; document.body.appendChild(t); t.select(); document.execCommand("copy"); t.remove();
    }
    const old = btn.textContent;
    btn.classList.add("done");
    btn.textContent = "已复制";
    setTimeout(() => { btn.classList.remove("done"); btn.textContent = old; }, 1200);
  }

  document.querySelectorAll(".nav-btn").forEach(b => {
    b.addEventListener("click", () => {
      const tab = b.dataset.tab;
      document.querySelectorAll(".nav-btn").forEach(x => x.classList.toggle("active", x.dataset.tab === tab));
      document.querySelectorAll(".panel").forEach(p => p.classList.toggle("active", p.id === `panel-${tab}`));
      if (tab === "tokens" && !ledger) loadTokens();
    });
  });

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

  function markDirty(flag, msg = "") {
    dirty = flag;
    const btn = document.getElementById("saveBtn");
    document.getElementById("statusMsg").textContent = msg;
    btn.className = flag ? "btn-save" : "btn-save clean";
    btn.textContent = flag ? "保存" : "已生效";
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

  function renderPools() {
    const el = document.getElementById("poolList");
    el.innerHTML = "";
    const chain = computeChain(state.pools);

    chain.forEach((item, idx) => {
      const div = document.createElement("div");
      div.className = `pool-item ${item.mode === "off" ? "off" : ""}`;
      div.draggable = true;
      div.setAttribute("data-testid", `pool-card-${item.id}`);

      div.addEventListener("dragstart", e => { dragIdx = idx; e.dataTransfer.setData("text/plain", String(idx)); });
      div.addEventListener("dragover", e => { e.preventDefault(); div.classList.add("drag-over"); });
      div.addEventListener("dragleave", () => div.classList.remove("drag-over"));
      div.addEventListener("drop", e => {
        e.preventDefault();
        div.classList.remove("drag-over");
        const from = dragIdx !== null ? dragIdx : Number(e.dataTransfer.getData("text/plain"));
        if (!Number.isNaN(from)) move(from, idx);
      });

      const isAgy = item.id === "agy_native";
      const isApi = item.id === "api_key";
      const isUltra = item.id === "ultra_plan";
      const isOn = isAgy ? true : Boolean(item.enabled);
      const note = item.mode === "hold" ? `<span class="pool-note">排在 AGY 后·留存不用</span>` : "";

      let extraRight = "";
      if (isUltra) {
        extraRight = `<a class="quiet-link" href="https://one.google.com/settings" target="_blank" rel="noopener noreferrer">查档位 ↗</a>`;
      } else if (isApi) {
        extraRight = `<button type="button" class="quiet-btn" data-act="drawer" data-testid="drawer-btn-api_key">设置 ${apiDrawerOpen ? "▴" : "▾"}</button>`;
      }

      const toggleHtml = isAgy
        ? `<button type="button" class="always-tag" data-act="toggle" data-testid="toggle-agy_native" aria-pressed="true">常驻</button>`
        : `<button type="button" class="switch ${isOn ? "on" : ""}" data-act="toggle" data-testid="toggle-${item.id}" aria-pressed="${isOn}"></button>`;

      const drawerHtml = isApi ? `
        <div class="drawer ${apiDrawerOpen ? "open" : ""}" data-testid="drawer-api_key">
          <label class="check-line">
            <input type="checkbox" data-testid="prepay-guard-checkbox" ${item.protectPrepayCash !== false ? "checked" : ""} />
            <span>赠金为 $0 时禁扣自费余额</span>
          </label>
          <div class="links-inline">
            <a href="https://developers.google.com/program/my-benefits" target="_blank" rel="noopener noreferrer">领赠金 ↗</a>
            <a href="https://aistudio.google.com/api-keys" target="_blank" rel="noopener noreferrer">拿 API Key ↗</a>
            <a href="https://aistudio.google.com/spend" target="_blank" rel="noopener noreferrer">设消费封顶 ↗</a>
            <a href="https://aistudio.google.com/billing" target="_blank" rel="noopener noreferrer">查余额 ↗</a>
          </div>
        </div>
      ` : "";

      div.innerHTML = `
        <div class="pool-bar">
          <div class="pool-left">
            <span class="grip" title="拖动排序">⋮⋮</span>
            <span class="rank ${item.mode === "on" ? "on" : ""}">${item.order || "–"}</span>
            <span class="pool-name">${NAMES[item.id]}</span>
            ${note}
          </div>
          <div class="pool-right">
            ${extraRight}
            <span class="arr-group">
              <button type="button" class="arr-btn" data-act="up" data-testid="move-up-${item.id}" ${idx === 0 ? "disabled" : ""}>↑</button>
              <button type="button" class="arr-btn" data-act="down" data-testid="move-down-${item.id}" ${idx === chain.length - 1 ? "disabled" : ""}>↓</button>
            </span>
            ${toggleHtml}
          </div>
        </div>
        ${drawerHtml}
      `;

      div.querySelector('[data-act="up"]').addEventListener("click", () => move(idx, idx - 1));
      div.querySelector('[data-act="down"]').addEventListener("click", () => move(idx, idx + 1));
      div.querySelector('[data-act="toggle"]').addEventListener("click", () => {
        if (isAgy) return;
        state.pools[idx].enabled = !state.pools[idx].enabled;
        markDirty(true);
        renderPools();
      });

      if (isApi) {
        div.querySelector('[data-act="drawer"]').addEventListener("click", () => {
          apiDrawerOpen = !apiDrawerOpen;
          renderPools();
        });
        div.querySelector('[data-testid="prepay-guard-checkbox"]').addEventListener("change", e => {
          state.pools[idx].protectPrepayCash = e.target.checked;
          markDirty(true);
        });
      }
      el.appendChild(div);
    });
  }

  function renderAgents() {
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
            ${cur.installed ? `<span class="ok-tag" data-testid="installed-badge-${cur.id}">已安装</span>` : ""}
          </div>
          <a class="quiet-link" href="${cur.website}" target="_blank" rel="noopener noreferrer">官网 ↗</a>
        </div>

        <div class="cmd-section">
          <div class="cmd-top"><span>1. 安装</span></div>
          <div class="cmd-row">
            <code data-testid="install-cmd-text">${instCmd}</code>
            <div style="display:flex;gap:6px;">
              <button type="button" class="act-btn" id="cpInst" data-testid="copy-install-${cur.id}">复制</button>
              <button type="button" class="act-btn blue" id="runInst" data-testid="auto-install-${cur.id}">安装</button>
            </div>
          </div>
        </div>

        <div class="cmd-section">
          <div class="cmd-top">
            <span>2. 登录</span>
            <div class="mini-seg">
              <button type="button" class="${curLogin === "ultra" ? "active" : ""}" id="lgUltra" data-testid="login-mode-ultra">Ultra 免 Key</button>
              <button type="button" class="${curLogin === "api" ? "active" : ""}" id="lgApi" data-testid="login-mode-api">API Key</button>
            </div>
          </div>
          <div class="cmd-row">
            <code data-testid="login-cmd-text">${logCmd}</code>
            <button type="button" class="act-btn" id="cpLog" data-testid="copy-login-${cur.id}">复制</button>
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
      b.disabled = true; b.textContent = "启动中";
      try {
        const r = await fetch("/api/install-agent", { method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify({ agentId: cur.id }) });
        const d = await r.json();
        b.textContent = d.ok ? "已启动" : "请复制";
      } catch (_) { b.textContent = "请复制"; }
      setTimeout(() => { b.disabled = false; b.textContent = "安装"; }, 1800);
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
    if (!ledger) return;
    const u = ledger.pools.ultra_plan, a = ledger.pools.api_key;
    document.getElementById("kpiGrid").innerHTML = `
      <div class="stat-card" data-testid="kpi-grand-total">
        <div class="stat-k">合计</div>
        <div class="stat-v">${fmt(ledger.grandTotalTokens)}</div>
        <div class="stat-s">${ledger.grandTotalSessions} 会话</div>
      </div>
      <div class="stat-card" data-testid="kpi-ultra-pool">
        <div class="stat-k">Ultra 直连</div>
        <div class="stat-v" style="color:var(--blue);">${fmt(u.totalTokens)}</div>
        <div class="stat-s">$0.00</div>
      </div>
      <div class="stat-card" data-testid="kpi-api-pool">
        <div class="stat-k">API 赠金</div>
        <div class="stat-v" style="color:var(--green);">${fmt(a.totalTokens)}</div>
        <div class="stat-s">抵扣 $${a.estimatedUsd.toFixed(2)}</div>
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
            <strong style="font-family:ui-monospace,Consolas,monospace;">${fmt(ag.totalTokens)}</strong>
            <button type="button" class="quiet-btn" data-testid="toggle-usage-detail-${ag.id}">明细 ${open ? "▴" : "▾"}</button>
          </div>
        </div>
        <div class="u-more ${open ? "open" : ""}" data-testid="usage-detail-${ag.id}">
          <div>Ultra 直连：${fmt(up.totalTokens)}（输入 ${fmt(up.inputTokens)} · 输出 ${fmt(up.outputTokens + up.reasoningTokens)} · 缓存 ${fmt(up.cacheReadTokens)}）</div>
          <div>API 赠金：${fmt(ap.totalTokens)}（输入 ${fmt(ap.inputTokens)} · 输出 ${fmt(ap.outputTokens + ap.reasoningTokens)} · 缓存 ${fmt(ap.cacheReadTokens)}）</div>
        </div>
      `;
      item.querySelector(`[data-testid="toggle-usage-detail-${ag.id}"]`).addEventListener("click", () => {
        openUsage[ag.id] = !openUsage[ag.id];
        renderTokens();
      });
      list.appendChild(item);
    });
  }

  async function loadTokens() {
    const r = await fetch("/api/tokens", { cache: "no-store" });
    ledger = await r.json();
    renderTokens();
  }

  document.getElementById("resetBtn").addEventListener("click", () => {
    state.pools = [
      { id: "ultra_plan", enabled: true },
      { id: "api_key", enabled: false, protectPrepayCash: true },
      { id: "agy_native", enabled: true, lockedOn: true }
    ];
    markDirty(true, "点右侧保存生效");
    renderPools();
  });

  document.getElementById("saveBtn").addEventListener("click", async () => {
    if (!dirty) return;
    const btn = document.getElementById("saveBtn");
    btn.disabled = true; btn.textContent = "保存中";
    try {
      const r = await fetch("/api/policy", { method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify(state) });
      const d = await r.json();
      state = d.policy;
      dirty = false;
      renderPools();
      btn.className = "btn-save saved";
      btn.textContent = "✓ 已生效";
      document.getElementById("statusMsg").textContent = "";
      setTimeout(() => { if (!dirty) { btn.className = "btn-save clean"; btn.textContent = "已生效"; } }, 1200);
    } catch (_) {
      markDirty(true, "保存失败");
    } finally {
      btn.disabled = false;
    }
  });

  (async () => {
    const [p, a] = await Promise.all([fetch("/api/policy"), fetch("/api/agents")]);
    state = (await p.json()).policy;
    const ad = await a.json();
    agents = ad.agents || [];
    const inst = agents.find(x => x.installed);
    if (inst) curAgentId = inst.id;
    renderPools();
    setOs(ad.hostOs || (navigator.userAgent.toLowerCase().includes("mac") ? "mac" : "win"));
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

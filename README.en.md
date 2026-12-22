# Antigravity Hidden Quota Switch (`agy-hidden-quota`)

> **[简体中文](./README.md)** · **Windows & macOS** · 100% Official Google Benefits, zero ToS risk

---

## 1. What It Is

A local visual switchboard and automated multi-pool quota relay for **Google Antigravity (AGY)**.

Subscribers of **Google AI Ultra** and **Google AI Pro** get two extra official Google compute pools on top of Antigravity's built-in limits:
- **Pool 1 — Ultra Keyless Direct Pool** ([ai.dev/connect](https://ai.dev/connect)): A separate monthly Gemini 4 pool shared across 7 partner coding agents (zero impact on your AGY weekly limit).
- **Pool 2 — Monthly Developer Cloud Credits** ([Google Developer Program](https://developers.google.com/program/my-benefits)): **\$100/mo** (Ultra) or **\$40/mo** (Pro) redeemable via an AI Studio API Key.

**Paste one prompt into Antigravity** to set everything up and launch the local Web Console:

```text
Please install and configure https://github.com/hongsedaima/agy-hidden-quota : follow AGENT_INSTALL.md for my OS (Windows/macOS), and launch the local Web configuration UI so I can toggle and reorder my quota pools.
```

Open the local Web Console anytime with one command:
```bash
python3 ~/.agents/skills/opencode-neon-dispatch/scripts/config_server.py --open
```

---

## 2. Core Highlights & Notes

### Why Use It
- **Local 3-Menu Web Console**:
  1. **Drag-and-Drop Priority & Switches**: Toggle Ultra Plan / API Key pools on or off and drag **AGY Native Quota** (always-on safeguard) to any position — put AGY last to save AGY quota, or put AGY ahead of API Key to preserve your API credits. Changes take effect on the very next turn. Includes structured direct links to check Pro vs. Ultra status, claim credits, create keys, and set spend caps.
  2. **7 Official Agents · 1-Click CLI Install & Login Copy**: Auto-adapts commands for **macOS & Windows**.
  3. **Dual-Pool Historical Token Ledger**: Aggregates real local token usage strictly from these two Google bonus pools across every supported agent you use.
- **Auto-Closing Multi-Tab Live Board**: Concurrent sessions run in isolated tabs inside one terminal window; each tab auto-closes when its task completes, and the last finishing tab closes the board window cleanly.
- **Zero-Interruption Relay + Explicit 7-Day Login Expiry Popup**: Seamlessly switches to the next pool when empty, while popping up an explicit desktop alert whenever 7-day OAuth needs a quick browser re-login.

### Notes
- **Pool 1 (`ai.dev/connect`)** is available to personal **Google AI Ultra** (`@gmail.com`) accounts (pilot currently runs through `2027-01-09`). **Google AI Pro** users use **Pool 2 (\$40/mo API credits)** + **AGY Native**.
- Third-party direct integrations follow standard unpaid API data terms; route confidential or secret-bearing code directly to AGY Native.

---

## 3. Supported Agents & Login Commands

All 7 official `ai.dev/connect` agents can be installed and authenticated from Menu 2 of the Web Console, or via CLI:

| # | Agent | Google AI Ultra: Keyless Login (Pool 1) | Pro / Ultra: API Key Setup (Pool 2) |
| :-: | :--- | :--- | :--- |
| **1** | **OpenCode** *(Recommended)* | `opencode auth login --standalone google-ai-plan` | `opencode auth login --standalone google` |
| **2** | **OpenClaw** | `openclaw models auth login --provider google --set-default` | `openclaw onboard --auth-choice gemini-api-key` |
| **3** | **fx** *(Vercel)* | `fx login google` | `fx login google --api-key` |
| **4** | **Pi** *(`pi.dev`)* | `pi auth login google-ai-ultra` | Run `pi` -> `/login` -> `Gemini API key` |
| **5** | **omp** *(Oh My Pi)* | `omp auth-broker login google` | Run `omp` -> `/login` -> `Gemini API key` |
| **6** | **Hermes Agent** | `hermes login --provider google --auth-type ultra` | `hermes model` -> `Google -> Gemini API key` |
| **7** | **Amp** | `amp auth login` | Configure `GEMINI_API_KEY` in `amp` |

---

## License

[MIT](./LICENSE)

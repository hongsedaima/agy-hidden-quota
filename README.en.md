# Antigravity Hidden Quota Switch (`agy-hidden-quota`)

> **[简体中文说明](./README.md)** · **100% Official Google Subscriber Benefits (`ai.dev/connect` + Google Developer Program)** · Zero ToS hacks, zero account risk.

If you pay for **Google AI Ultra** (\$250/mo) or **Google AI Pro** (\$20/mo) and keep hitting 5-hour or weekly quota walls inside **Google Antigravity (AGY)**, you are likely leaving **two official, already-paid Google compute pools** completely untouched.

Paste **one prompt** into Antigravity to wire up an automated multi-pool quota relay: **burn external bonus pools on `Gemini 4 Neon High` first → monitor concurrent sessions in a single-window multi-tab live board → fall back seamlessly to Antigravity's own plan in `<0.3s` when empty → get a desktop popup the moment next month's allowance drops.**

---

## 1. What Are the Two Hidden Official Quota Pools?

| Bonus Pool | Eligibility | Official Source | What You Get |
| :--- | :--- | :--- | :--- |
| **Pool 1: Third-Party Coding Agent Direct Pool** | Personal **Google AI Ultra** (`@gmail.com`) | [ai.dev/connect](https://ai.dev/connect) | Dedicated monthly allowance shared across **7 official partner agents** running **Gemini 4 Neon High / Carbon / Hydrogen** — **0 impact on your Antigravity weekly limits** (pilot currently runs through `2027-01-09`). |
| **Pool 2: Monthly Developer Cloud Credits (\$100 / \$40)** | **Ultra (\$100/mo)**<br>**Pro (\$40/mo)** | [Google Developer Program](https://developers.google.com/program/my-benefits) | Recurring monthly GCP / Gemini API credits issued on your benefit claim anniversary (valid 12 months, accumulates month-to-month). Pair with an AI Studio `Monthly spend cap` + `Auto-reload: Off` for zero credit-card risk. |

---

## 2. One-Prompt Auto Setup (Copy & Paste into Antigravity)

```text
Please install and configure https://github.com/hongsedaima/agy-hidden-quota for me:
Clone or read AGENT_INSTALL.md from the repo, detect my OS and installed CLI agents, ask whether I am on Google AI Ultra or Pro, install the Neon High hidden-quota relay skill and global routing rule (preserving my existing GEMINI.md rules), configure the single-window multi-tab live progress board and scheduled quota-arrival watchers, then give me the exact Step-1 login command and verify my live quota.
```

---

## 3. All 7 Google-Supported Third-Party Agents & Step-1 Login Commands

All 7 tools below are officially supported by Google's `ai.dev/connect` program (**OpenCode** is recommended as the default headless worker behind Antigravity):

| # | Coding Agent | Google AI Ultra: Keyless Plan OAuth Login (Pool 1) | Pro / Ultra: Monthly Credit API Key Setup (Pool 2) |
| :-: | :--- | :--- | :--- |
| **1** | **OpenCode** *(Recommended)* | `opencode auth login --standalone google-ai-plan`<br>*(or `/connect` -> `Google AI Ultra plan`)* | `opencode auth login --standalone google` |
| **2** | **OpenClaw** | `openclaw models auth login --provider google --set-default` | `openclaw onboard --auth-choice gemini-api-key` |
| **3** | **fx** *(Vercel)* | `fx login google` | `fx login google --api-key` |
| **4** | **Pi** *(`pi.dev`)* | `pi auth login google-ai-ultra`<br>*(or run `pi` -> `/login` -> `Google AI Ultra plan`)* | Run `pi` -> `/login` -> `Gemini API key` |
| **5** | **omp** *(Oh My Pi)* | `omp auth-broker login google`<br>*(or run `omp` -> `/login` -> `Sign in with Google (AI Ultra)`)* | Run `omp` -> `/login` -> `Gemini API key` |
| **6** | **Hermes Agent** *(Nous)* | `hermes login --provider google --auth-type ultra`<br>*(or `hermes model` -> `Google` -> `Sign in with Google (AI Ultra)`)* | `hermes model` -> `Google` -> `Gemini API key` |
| **7** | **Amp** *(Amp Frontier)* | `amp auth login`<br>*(or `/connect` inside `amp` -> `Google AI Ultra plan`)* | Set `GEMINI_API_KEY` in `amp` settings or environment |

> **7-Day OAuth Note**: Google's third-party OAuth tokens expire every 7 days (`sign-in expired`). That means your login session expired — **not** your monthly quota. Re-run the login command above once in your terminal to continue using your remaining monthly allowance.

---

## License

[MIT License](./LICENSE)

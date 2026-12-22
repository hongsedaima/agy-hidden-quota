# AGY Hidden Quota Switch

> **[简体中文](./README.md)** · **Windows & macOS** · Unlock official Google AI Ultra / Pro quotas beyond your built-in Antigravity (AGY) plan

| Resource Pool | Google AI Ultra | Google AI Pro | Setup Method |
| :--- | :---: | :---: | :--- |
| **Third-Party Agent Direct** <br> *([ai.dev/connect](https://ai.dev/connect))* | ✅ Available *(Pilot thru Jan 9, 2027)* | — | Bind 3P Agent *(OpenCode / OpenClaw / fx / Pi / omp / Hermes / Amp)* |
| **API KEY Credits** <br> *([Developer Program](https://developers.google.com/program/my-benefits))* | ✅ \$40 or \$100/mo | ✅ \$10/mo | Paste & verify AI Studio API Key directly in Web Console |
| **AGY Native Quota** | ✅ Available | ✅ Available | Built-in (live 5-hour & weekly remaining % shown in UI) |

## 1. One-Click Setup

Paste this prompt into **Antigravity (AGY)** to auto-configure everything and open the local Web Console:

```text
Please install and enable https://github.com/hongsedaima/agy-hidden-quota by following AGENT_INSTALL.md for my OS, and open the local visual configuration web page.
```

Reopen the Web Console anytime:
```bash
python3 ~/.agents/skills/opencode-neon-dispatch/scripts/config_server.py --open
```

## 2. Local Web Console

**① Resource Pools — Drag-and-Drop Order & Live Balance** (higher pools run first; zero-interruption fallback when empty, interactive terminal tab on 7-day OAuth expiry, and 5-second countdown auto-closing task tabs)

![Resource Pools](./docs/images/en-order.png)

**② 7 Official Partner Agents — 1-Click Install & Login** (Windows & macOS)

![Third-Party Agents](./docs/images/en-agents.png)

**③ Bonus Quota Token Usage Breakdown**

![Bonus Quota Usage](./docs/images/en-usage.png)

## 3. Notes

- **Third-Party Agent Direct** applies to personal Google AI Ultra (`@gmail.com`) accounts (official 30-day pilot runs through **Jan 9, 2027**) and renews via a 3-second browser sign-in every 7 days; live status (*Available / No Quota / Auth Expired / Discontinued*) is shown directly in the Web Console.
- **Overage Protection**: Before enabling the API Key pool, set your [AI Studio Monthly Spend Cap](https://aistudio.google.com/spend) at or below your monthly promotional credit.
- Keep confidential or secret-bearing code routed to **AGY Native Quota**.

## License

[MIT](./LICENSE)

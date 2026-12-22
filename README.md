# AGY隐藏额度开关 · Antigravity Hidden Quota Switch

> **[English README](./README.en.md)** · **100% Google 官方合规权益（`ai.dev/connect` + Google Developer Program）** · 零破解、零改包、零封号风险

如果你订阅了 **Google AI Ultra** 或 **Google AI Pro**，平时在 **Google Antigravity (AGY)** 里写代码经常撞上 5 小时 / 周额度墙——**你账上其实还躺着两池已经付过钱、却一直闲置浪费的 Google 官方隐藏算力。**

本项目把这两池隐藏算力做成了一个**全自动无感开关**：你只需要复制下面一段话发给 AGY，它就会自动帮你配好**「先榨干外部隐藏池 → 单窗口多标签看板实时监控 → 用完 0 打断切回 AGY 自有额度 → 下月额度到账桌面弹窗提醒」**的完整闭环。

---

## 一、这到底是什么羊毛？（两层官方隐藏额度池）

| 隐藏额度池 | 谁能领 | 官方来源 | 额度内容与核心优势 |
| :--- | :--- | :--- | :--- |
| **池子 ①：7 大第三方 Agent 独立免 Key 直连池** | **Google AI Ultra** 个人订阅（`@gmail.com`） | [ai.dev/connect](https://ai.dev/connect) | Google 官方给 7 款第三方编程 Agent 单独开的月度满血池（可直调 **Gemini 4 Neon High / Carbon / Hydrogen**），**完全独立计费，不扣 AGY 自身一分钱周限额**（官方当前试点期至 `2027-01-09`）。 |
| **池子 ②：每月云赠金 API 池（\$100 / \$40）** | **Ultra（\$100/月）**<br>**Pro（\$40/月）** | [Google Developer Program](https://developers.google.com/program/my-benefits) | 每月按你首次领取权益的周年日发放 GCP 通用赠金（每笔 12 个月有效、可跨月累加）。绑到 Google AI Studio 生成 API Key 并设好月度消费封顶（`Monthly spend cap` + 关闭自动充值），即可零风险白嫖满血 API。 |

> **一句话账单**：**Ultra 用户**可连吃「池子 ① + 池子 ② + AGY 自有套餐」三级接力；**Pro 用户**可吃「池子 ②（每月 \$40 赠金）+ AGY 自有套餐」二级接力。

---

## 二、怎么科学、全自动地薅它？

手动在多个工具之间切来切去既反人类，又容易踩中“子进程卡死、多会话日志糊在一个框里、7 天登录过期误判成没额度、月度封顶重置误扣自费零钱”等一堆坑。本方案直接让 AGY 自动接管四件事：

1. **重活自动走隐藏池，小改留给主会话**：多文件编码、模块重构、跑单测闭环、多模块排查默认委派外部 Agent（锁死满血 **`Neon High`**），1～2 处顺手小改和浏览器界面验收仍由 AGY 主会话秒回。
2. **单终端客户端 + 每会话独立标签页 + 防误关保护**：不乱弹一堆 PowerShell 窗口，所有并发会话固定在**同一个 Windows Terminal 窗口内各自开独立标签页**（如 `项目A·重构 #8a1f`、`项目B·排查 #043d`），版面只显示纯白话「顺序 · 计划 · 结果」，且自动开启右上角 `×` 关闭二次确认。
3. **用光 / 登录过期 0 打断无缝切回 AGY**：一旦隐藏池当月额度用尽（或 7 天 OAuth 登录到期），**不卡死、不弹窗追问**，0.3 秒内自动切回 AGY 当前所选模型继续把活干完；当赠金用完只剩自费预存零钱时，自动跳过 API 通道防止误扣。
4. **多组定时巡检 + 到账桌面置顶弹窗**：后台按你的赠金发放周年窗口（如每月 9～12 日）、套餐刷新窗口与每日例行点位静默巡检；平时不打扰，**一旦新额度到账立即弹出桌面置顶提醒窗 + 看板绿色横幅**。

---

## 三、30 秒一键开启（复制下面这段话发给你的 AGY）

在任意 Antigravity 对话框里，直接整段复制发送：

```text
请帮我安装并启用开源项目 https://github.com/hongsedaima/agy-hidden-quota ：
先克隆或读取该仓库中的 AGENT_INSTALL.md，按里面的步骤检测我本机环境（我是 Google AI Ultra / Pro 用户），自动帮我配好隐藏额度优先调度规则、默认满血 Neon High 模型、单终端多标签独立会话看板（含关闭二次确认）以及额度到账定时巡检卡片，然后给我对应的第 1 步浏览器授权登录命令并实测额度是否可用。
```

---

## 四、Google 官方支持的 7 款第三方 Agent 与第一步登录命令

Google 官方 `ai.dev/connect` 试点目前共支持 **7 款第三方编程 Agent**（共享同一个第三方月度直连池，任选最顺手的一款或混用均可；**搭配 AGY 后台全自动派工最推荐 `OpenCode`**，无头非交互并发最稳）。

因各工具第 1 步授权登录命令不同，按你选用的工具执行对应那一行即可拉起浏览器登录（注意选开通了 Ultra 的个人 `@gmail.com` 账号；若本机走本地代理如 `7890`，连不上时可在命令前加 `HTTPS_PROXY=http://127.0.0.1:7890`）：

| # | 第三方 Agent | Ultra 用户：免 Key 直连池登录命令（池子 ①） | Pro / Ultra 用户：月度赠金 API Key 登录方式（池子 ②） |
| :-: | :--- | :--- | :--- |
| **1** | **OpenCode** *(推荐主力)* | `opencode auth login --standalone google-ai-plan`<br>*(或在交互界面输 `/connect` 选 `Google AI Ultra plan`)* | `opencode auth login --standalone google`<br>*(粘贴 AI Studio 生成的 Gemini API Key)* |
| **2** | **OpenClaw** | `openclaw models auth login --provider google --set-default` | `openclaw onboard --auth-choice gemini-api-key` |
| **3** | **fx** *(Vercel)* | `fx login google` | `fx login google --api-key` |
| **4** | **Pi** *(`pi.dev`)* | `pi auth login google-ai-ultra`<br>*(或启动 `pi` 后输 `/login` 选 `Google AI Ultra plan`)* | 启动 `pi` 后输 `/login` 选 `Gemini API key` |
| **5** | **omp** *(Oh My Pi)* | `omp auth-broker login google`<br>*(或启动 `omp` 后输 `/login` 选 `Sign in with Google (AI Ultra)`)* | 启动 `omp` 后输 `/login` 选 `Gemini API key` |
| **6** | **Hermes Agent** *(Nous)* | `hermes login --provider google --auth-type ultra`<br>*(或运行 `hermes model` 选 `Google -> Sign in with Google (AI Ultra)`)* | 运行 `hermes model` 选 `Google -> Gemini API key` |
| **7** | **Amp** *(Amp Frontier)* | `amp auth login`<br>*(或在 `amp` 内输 `/connect` 选 `Google AI Ultra plan`)* | 在 `amp` 设置或环境变量中配置 `GEMINI_API_KEY` |

> **7 天续期小贴士**：Google 官方对第三方 Agent 的 OAuth 登录设置了 **7 天安全有效期**。满 7 天报错 `sign-in expired` 并不是额度用完了——重跑一次上面那行登录命令点一下浏览器确认，就能继续白嫖当月剩余额度（我们的巡检脚本也会在到期时自动提醒你）。

---

## 许可证

[MIT License](./LICENSE)

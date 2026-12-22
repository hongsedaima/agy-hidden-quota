# AGY隐藏额度开关 · Antigravity Hidden Quota Switch

> **[English](./README.en.md)** · 支持 **Windows & macOS** · 100% Google 官方合规权益，零封号风险

---

## 1. 它是什么

一个给 **Google Antigravity (AGY)** 搭配的**多额度池可视化开关与自动接力器**。

凡是订阅了 **Google AI Ultra** 或 **Google AI Pro** 的用户，除了 AGY 自带额度外，Google 官方其实还额外送了两池独立算力：
- **Ultra 专属免 Key 直连池**（[ai.dev/connect](https://ai.dev/connect)：给 7 款第三方 Agent 单独开的月度满血池，完全不扣 AGY 额度）
- **每月开发者云赠金池**（[Google Developer Program](https://developers.google.com/program/my-benefits)：Ultra 每月 **\$100** / Pro 每月 **\$40**，通过 AI Studio API Key 抵扣）

**只需把下面这段话复制给你的 AGY**，它就会自动装好全套策略并打开本地可视化配置网页：

```text
请帮我安装并启用 https://github.com/hongsedaima/agy-hidden-quota ：读取仓库中的 AGENT_INSTALL.md 自动完成本机（Windows/macOS）配置，并启动打开本地可视化配置页让我自选资源池开关与先后顺序。
```

日常随时想调开关或查账单，只需让 AGY（或自己在终端）跑一句：
```bash
python3 ~/.agents/skills/opencode-neon-dispatch/scripts/config_server.py --open
```
*(Windows 直接运行 `python "$HOME/.agents/skills/opencode-neon-dispatch/scripts/config_server.py" --open`)*

---

## 2. 核心产品亮点与注意事项

### 核心价值
- **本地可视化网页控制台（三大菜单）**：
  1. **拖拽排顺位 & 独立开关**：自由拖动「Ultra 直连池」「API Key 赠金池」「AGY 自有额度（常开保底）」的出场顺序——既可以把 AGY 留到最后省额度，也可以把 AGY 拖到 API Key 前面保留密钥；保存后下一轮立即生效。所有查订阅档位、领赠金、申请 Key、设消费封顶的官方入口一站直达。
  2. **7 大工具一键安装与一键复制登录**：自适应 **macOS / Windows** 命令行，支持在网页里一键拉起终端安装任意工具、一键复制登录命令。
  3. **双池历史 Token 账单**：自动汇总你用过的全部第三方工具在这两大官方资源池上的真实历史 Token 消耗。
- **单窗口多标签实时看板（用完即关，不留残窗）**：多会话并跑固定在同一个终端窗口分独立标签页显示纯白话进度；**单个任务做完自动关闭自身标签页，最后一个任务做完自动关闭整个看板窗口**。
- **0 打断无缝接力 + 登录到期显性提醒**：外部池用光时自动切到下一顺位不中断干活；遇到 7 天 OAuth 登录到期时，**边无缝接力边弹出桌面置顶提醒**，绝不让你在不知情下白烧自有额度。
- **每月到账定时巡检**：额度刷新时自动桌面弹窗通知，且内置「保护自费预存余额」开关防误扣零钱。

### 注意事项
- **7 大 Agent 免 Key 直连池**官方仅限个人版 **Google AI Ultra**（`@gmail.com`，当前试点期至 `2027-01-09`）；**Google AI Pro** 用户请直接在配置页开启「API Key 池」使用每月 \$40 赠金。
- 第三方直连通道遵循 Google 标准免费服务数据条款，涉及核心商业机密或生产密钥的代码请直接排给 AGY 自有套餐处理。
- Google 第三方 OAuth 登录每 **7 天**需重登一次（耗时约 5 秒），收到弹窗提醒时在配置页复制登录命令跑一下即可。

---

## 3. 支持哪些工具 & 每一种怎么操作

Google 官方 `ai.dev/connect` 共支持以下 **7 款第三方编程 Agent**（搭配 AGY 后台自动化最推荐 **OpenCode**）。所有工具均可直接在**本地配置网页第 2 个菜单**点「⚡ 一键安装」和「复制登录」；命令行手动操作如下：

| # | 工具名称 | Ultra 免 Key 直连登录命令（池子 ①） | Pro / Ultra 赠金 API Key 登录（池子 ②） |
| :-: | :--- | :--- | :--- |
| **1** | **OpenCode** *(推荐)* | `opencode auth login --standalone google-ai-plan` | `opencode auth login --standalone google` |
| **2** | **OpenClaw** | `openclaw models auth login --provider google --set-default` | `openclaw onboard --auth-choice gemini-api-key` |
| **3** | **fx** *(Vercel)* | `fx login google` | `fx login google --api-key` |
| **4** | **Pi** *(`pi.dev`)* | `pi auth login google-ai-ultra` | 启动 `pi` 输入 `/login` 选 `Gemini API key` |
| **5** | **omp** *(Oh My Pi)* | `omp auth-broker login google` | 启动 `omp` 输入 `/login` 选 `Gemini API key` |
| **6** | **Hermes Agent** | `hermes login --provider google --auth-type ultra` | 运行 `hermes model` 选 `Google -> Gemini API key` |
| **7** | **Amp** | `amp auth login` | 在 `amp` 设置或环境变量配置 `GEMINI_API_KEY` |

---

## License

[MIT](./LICENSE)

# AGY 隐藏额度开关 · Antigravity Hidden Quota Switch

> **[English](./README.en.md)** · 支持 **Windows & macOS** · 挖掘 Google AI Ultra / Pro 套餐在 AGY 之外的官方隐藏额度

| 资源池 | Google AI Ultra | Google AI Pro | 配置方法 |
| :--- | :---: | :---: | :--- |
| ([**第三方Agent直连**](https://ai.dev/connect)) | ✅ 可用 *(试点至 2027.01.09)* | — | 绑定第三方 Agent *(OpenCode / OpenClaw / fx / Pi / omp / Hermes / Amp)* |
| ([**API KEY 赠金**](https://developers.google.com/program/my-benefits)) | ✅ \$40 或 \$100/月 | ✅ \$10/月 | 在本地网页直接粘贴验证 AI Studio API Key（实时检测有/无额度） |
| **AGY 自有额度** | ✅ 可用 | ✅ 可用 | 客户端自带（网页实时显示 5 小时与本周余量） |

## 1. 一键安装与启动

直接把下面这句话复制给你的 **Antigravity (AGY)**，自动完成配置并打开可视化控制台：

```text
请帮我安装并启用 https://github.com/hongsedaima/agy-hidden-quota ：读取仓库中的 AGENT_INSTALL.md 完成本机配置，并打开本地可视化配置网页。
```

日常随时打开配置网页：
```bash
python3 ~/.agents/skills/opencode-neon-dispatch/scripts/config_server.py --open
```

## 2. 本地可视化控制台

**① 资源池配置：拖动排顺序 & 实时余量**（排前面的优先调用；外部池耗尽或 7 天登录到期时 0 打断无缝接力，并自动弹终端重登提示；任务结束倒数 5 秒自动关标签）

![资源池配置](./docs/images/zh-order.png)

**② 7 大官方第三方 Agent 一键安装与登录复制**（自适应 Windows / macOS）

![第三方Agent安装与登录](./docs/images/zh-agents.png)

**③ 免费薅到的隐藏额度 Token 消耗统计**

![隐藏额度用量统计](./docs/images/zh-usage.png)

## 3. 注意事项

- **免 Key 直连池**目前仅支持个人版 Google AI Ultra（`@gmail.com`，官方 30 天试点截止至 **2027-01-09**），每 7 天按终端自动弹出的命令点一次浏览器续期；网页实时检测并显示“有额度 / 无额度 / 登录过期 / 通道已停用”。
- **API Key 防超支**：Google 接口不开放赠金余额查询，启用 API Key 前请在 [AI Studio Spend](https://aistudio.google.com/spend) 将月度消费封顶设为不超过当月赠金额度。
- 涉及核心商业机密或生产密钥的代码，请将 `AGY 自有额度` 拖到前面处理。

## License

[MIT](./LICENSE)

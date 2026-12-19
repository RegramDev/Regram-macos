<div align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="Telegram-Mac/Reza.icon/Assets/Reza-dark.png">
    <source media="(prefers-color-scheme: light)" srcset="Telegram-Mac/Reza.icon/Assets/Reza.png">
    <img src="Telegram-Mac/Reza.icon/Assets/Reza.png" alt="Reza for macOS" width="128" height="128">
  </picture>
  <h1>Reza for macOS</h1>
  <p>基于 Telegram 原生 Swift / AppKit macOS 客户端，集成离线 AI 广告过滤、多引擎翻译、隐私增强与外观定制。</p>
  <p>
    <a href="https://github.com/RegramDev/Regram-macos/releases/tag/v13.5.0-283729"><img src="https://img.shields.io/badge/Release-13.5.0%20(283729)-007AFF?style=flat-square" alt="Release 13.5.0 (283729)"></a>
    <img src="https://img.shields.io/badge/macOS-12.0%2B-34C759?style=flat-square" alt="macOS 12.0+">
    <img src="https://img.shields.io/badge/Arch-Apple%20Silicon%20%7C%20Intel-5856D6?style=flat-square" alt="Apple Silicon and Intel">
    <a href="LICENSE"><img src="https://img.shields.io/badge/License-GPL--2.0-orange?style=flat-square" alt="GPL-2.0 License"></a>
  </p>
  <p>
    <a href="#下载与安装">下载安装</a> ·
    <a href="#核心功能">核心功能</a> ·
    <a href="CHANGELOG.md">更新日志</a> ·
    <a href="INSTALL.zh-CN.md">构建说明</a> ·
    <a href="https://github.com/RegramDev/Regram-macos/issues">问题反馈</a> ·
    <a href="https://linux.do/">LINUX DO 社区</a>
  </p>
  <p><strong>简体中文</strong> · <a href="README.en.md">English</a></p>
</div>

---

**Reza**（原名 **Regram**）是基于 [Telegram for macOS](https://github.com/TelegramMessenger/telegram-macos) 独立维护的非官方原生客户端，延续 Swift 与 AppKit 原生体验。应用使用独立的包标识（`app.reza.macos`）、独立钥匙串作用域与本地数据目录，可与官方 Telegram 同时安装，互不干扰。

## 核心功能

### 本机广告过滤（ReSieve）

- **离线语义识别**：内置预编译 Core ML 模型（ReSieve 1.6.0），支持 Apple Silicon 神经网络引擎本机加速，在群组与频道中离线过滤中文广告，并联动更新聊天列表预览、置顶消息、回复引用与富文本消息。
- **可控与可纠错**：群组与频道资料页提供「ReSieve 过滤记录」，可查看当前会话被过滤的原文、纠正误判或删除记录；在「消息过滤器」中支持管理本机样本以及关键词、正则表达式过滤规则和规则导入。

### 隐私与消息保留

- **幽灵模式**：支持不发送在线状态、不发送正在输入、查看动态不留痕。
- **本地留存记录**：防撤回（保留原文，支持自定义撤回标记、半透明区分与跳过机器人消息）、本地编辑历史记录、忽略自动删除与阅后即焚计时（同时保留云端会话中的阅后即焚媒体）。
- **内容控制**：隐藏赞助消息、隐藏指定用户、允许保存受保护内容与下载动态。

### 翻译与语音转写

- **多引擎翻译**：支持 Telegram（失败时自动回退 Google）、Google、Yandex、TranSmart、Apple 系统翻译，以及自定义 OpenAI / Anthropic 协议 LLM 翻译；并行请求提升长消息与多段消息响应速度。
- **全场景覆盖**：支持单条消息、整聊实时翻译、发送前翻译、快速翻译按钮、网页翻译、图片 OCR 翻译以及富文本消息翻译。
- **语音转写**：支持 Telegram 默认转写、Apple 本地语音识别与自定义 OpenAI 兼容 STT 服务，提供转写任务队列管理。

### 消息与效率增强

- **交互定制**：自定义消息右键菜单与双击动作，支持直接复读、无引用转发、按作者或共同群组搜索消息、消息书签、群备注与无限本地置顶。
- **输入与排版**：支持盘古中英文自动加空格（编辑 / 发送 / 接收）、富文本消息编辑、统一配置 Enter / ⌘Enter 发送习惯，以及加入群组后快速选择归类文件夹。

### 媒体与链接体验

- **链接预览修复**：内置 X / Twitter（`fixupx.com`）、Instagram（`instagramfix.com`）、TikTok、Reddit 修复规则，支持自定义域名并与远程规则合并。
- **媒体处理**：支持原图复制、高画质图片粘贴、发送大图与压缩画质控制、媒体详细信息查看、默认视频画质选择、下载 / 上传加速，以及画廊与动态独立导出。

### 外观、图标与导航

- **28 款应用图标**：包含 17 款适配浅色 / 深色模式的猫咪图标（默认「大围脖橘白（浅绿）」）、10 款 Regram 经典图标以及 Telegram 原版图标。
- **界面定制**：支持紧凑聊天列表、隐藏列表分隔线、自己的消息靠左显示、底栏导航项目与宽度自定义、贴纸尺寸与时间戳、隐藏顶部动态与头像故事圆环，以及资料页显示 ID、DC、注册与创建时间。

### 网络、设置与显摆一下

- **网络与诊断**：支持自定义 DoH（DNS over HTTPS）、代理主机本地 DNS 解析、IPv4 / IPv6 策略、VoIP TCP、连接诊断、数据中心延迟检测与流量统计。
- **多账号与备份**：同一台 Mac 上的所有账号共享设置，内置设置搜索与分类备份 / 恢复。
- **显摆一下**：支持本机模拟会员外观、手机号、评级、Stars、TON 与礼物展示。

> [!NOTE]
> 「显摆一下」仅影响本机展示与本地模拟记录，不改变 Telegram 服务端会员权益、真实余额或礼物所有权。外部翻译、LLM 与语音转写服务按用户所选提供方的配置运行。

## 下载与安装

Reza **13.5.0 (283729)** 要求 **macOS 12.0 或更高版本**，按芯片架构提供独立安装包：

| 机型架构 | 安装包 |
| --- | --- |
| Apple Silicon（M 系列芯片） | [Reza-13.5.0-283729-arm64.dmg](https://github.com/RegramDev/Regram-macos/releases/download/v13.5.0-283729/Reza-13.5.0-283729-arm64.dmg) |
| Intel 处理器 | [Reza-13.5.0-283729-x86_64.dmg](https://github.com/RegramDev/Regram-macos/releases/download/v13.5.0-283729/Reza-13.5.0-283729-x86_64.dmg) |

- SHA-256 校验值：[SHA256SUMS.txt](https://github.com/RegramDev/Regram-macos/releases/download/v13.5.0-283729/SHA256SUMS.txt)
- 备用镜像与更新源：[reza.vki.im](https://reza.vki.im)（应用内更新在 GitHub 限流或不可达时自动回退并校验 SHA-256）
- 详细变更记录：[更新日志](CHANGELOG.md) · [所有发布版本](https://github.com/RegramDev/Regram-macos/releases)

打开下载的 DMG，将 **Reza** 拖入 `Applications`（应用程序）文件夹（`/Applications/Reza.app`）后从该文件夹启动。自 `13.5.0` 起应用包标识（`app.reza.macos`）、安装包前缀与自动更新通道已正式切换为 `Reza`，与官方 Telegram 及旧版 Regram 数据相互独立；旧版 Regram 用户需手动下载安装一次，之后可通过应用内更新平滑升级。

<details>
<summary><strong>首次打开提示无法验证开发者或已损坏（Gatekeeper 放行说明）</strong></summary>

此版本采用无开发者证书的本地 ad-hoc 签名打包（`--unsigned`），未经 Apple 公证。首次打开若被 Gatekeeper 阻止或提示应用已损坏，请先确认安装包下载自本仓库的 [GitHub Releases](https://github.com/RegramDev/Regram-macos/releases) 并核对 `SHA256SUMS.txt` 校验值，再按系统版本操作：

- **macOS 13 及更高版本**：前往 **系统设置 → 隐私与安全性 → 仍要打开**，按提示确认。
- **macOS 12（Monterey）**：前往 **系统偏好设置 → 安全性与隐私 → 通用 → 仍要打开**，按提示确认。
- **若提示“已损坏，无法打开”**：可在终端执行 `xattr -dr com.apple.quarantine /Applications/Reza.app` 移除下载隔离属性后再启动。

参考文档：[Apple 官方说明](https://support.apple.com/zh-cn/102445) · [macOS Monterey 官方指南](https://support.apple.com/en-gb/guide/mac-help/mh40616/12.0/mac/12.0)

</details>

内置自动更新可在 **Reza Pro** 设置中调整，支持按当前架构匹配安装包、校验下载摘要，并在退出应用时自动完成替换。

## 从源码构建

完整的工具链、子模块初始化与原生依赖准备步骤见 [中文构建指南](INSTALL.zh-CN.md)（或 [English Build Guide](INSTALL.md)）。

```sh
git clone https://github.com/RegramDev/Regram-macos.git
cd Regram-macos
cp Telegram-Mac/ApiCredentials.example.xcconfig Telegram-Mac/ApiCredentials.local.xcconfig
```

在本地配置文件中填入自己的 `REZA_API_ID` 与 `REZA_API_HASH`，完成子模块及原生依赖准备后，使用固定的代码签名证书构建并安装 Release 版本（或传 `--unsigned` 执行本地无签名 ad-hoc 构建）：

```sh
python3 scripts/install-reza-release.py --identity YOUR_CERTIFICATE_SHA1
# 或无签名本地构建与安装：
python3 scripts/install-reza-release.py --unsigned
```

安装脚本默认只构建当前 Mac 架构，向 Swift 包传入 `STABLE`，校验并安装到 `/Applications/Reza.app`。后续更新可省略 `--identity` 沿用同一证书；按 Apple Silicon 与 Intel 分别打包请参阅 [分架构打包说明](INSTALL.zh-CN.md#separate-architecture-packages)。本地 API 凭据与签名配置均由 Git 忽略。

## 问题反馈与社区

- **问题反馈**：请通过 [GitHub Issues](https://github.com/RegramDev/Regram-macos/issues) 提交，建议附上 Reza 版本号、macOS 版本与复现步骤。
- **社区支持**：支持 [LINUX DO](https://linux.do/) 社区，感谢社区为开发者和开源项目提供交流与分享的平台。

## 来源与许可

感谢 [Telegram for macOS](https://github.com/TelegramMessenger/telegram-macos) 的所有贡献者。相关代码与资源的署名和来源说明见 [Core](packages/RezaCore/ATTRIBUTION.md)、[Services](packages/RezaServices/ATTRIBUTION.md) 与 [UI](packages/RezaUI/ATTRIBUTION.md)。

本项目沿用 [GNU GPL v2](LICENSE) 许可协议。派生版本应使用各自的 API 凭据、应用名称、图标与签名配置，并保留原作者及第三方资源的署名和许可说明。

<div align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="Telegram-Mac/Reza.icon/Assets/Reza-dark.png">
    <source media="(prefers-color-scheme: light)" srcset="Telegram-Mac/Reza.icon/Assets/Reza.png">
    <img src="Telegram-Mac/Reza.icon/Assets/Reza.png" alt="Reza for macOS" width="128" height="128">
  </picture>
  <h1>Reza for macOS</h1>
  <p>An unofficial native Swift / AppKit macOS client based on Telegram for macOS, with on-device ad filtering, multi-engine translation, privacy tools, and appearance customization.</p>
  <p>
    <a href="https://github.com/RegramDev/Regram-macos/releases/tag/v13.5.0-283729"><img src="https://img.shields.io/badge/Release-13.5.0%20(283729)-007AFF?style=flat-square" alt="Release 13.5.0 (283729)"></a>
    <img src="https://img.shields.io/badge/macOS-12.0%2B-34C759?style=flat-square" alt="macOS 12.0+">
    <img src="https://img.shields.io/badge/Arch-Apple%20Silicon%20%7C%20Intel-5856D6?style=flat-square" alt="Apple Silicon and Intel">
    <a href="LICENSE"><img src="https://img.shields.io/badge/License-GPL--2.0-orange?style=flat-square" alt="GPL-2.0 License"></a>
  </p>
  <p>
    <a href="#downloads-and-installation">Downloads</a> ·
    <a href="#features">Features</a> ·
    <a href="CHANGELOG.en.md">Changelog</a> ·
    <a href="INSTALL.md">Build guide</a> ·
    <a href="https://github.com/RegramDev/Regram-macos/issues">Report an issue</a> ·
    <a href="https://linux.do/">LINUX DO community</a>
  </p>
  <p><a href="README.md">简体中文</a> · <strong>English</strong></p>
</div>

---

**Reza** (formerly **Regram**) is an independently maintained unofficial client built on [Telegram for macOS](https://github.com/TelegramMessenger/telegram-macos) using native Swift and AppKit. It uses its own bundle identifier (`app.reza.macos`), isolated Keychain scope, and local data directory, so it can be installed alongside the official Telegram app without conflicts.

## Features

### On-Device Ad Filtering (ReSieve)

- **Offline semantic screening**: Bundles a precompiled Core ML model (ReSieve 1.6.0) accelerated by the Neural Engine on Apple silicon to filter Chinese ads locally in groups and channels, updating chat-list previews, pinned messages, replies, and rich-text messages.
- **Review and corrections**: Channel and group profiles include **ReSieve Filter Records** to inspect filtered original text, correct misjudgements, or remove entries. Manage local samples alongside keyword and regex rules (with rule import) under **Message Filters**.

### Privacy and Message Retention

- **Ghost Mode**: Suppress online status, typing indicators, and story read receipts.
- **Local history retention**: Anti-revoke (keep deleted messages with customizable markers, optional dimming, and bot exclusion), local edit history, and ignore auto-delete / self-destruct timers (including view-once media in cloud chats).
- **Content controls**: Hide sponsored messages, hide specific users, and allow saving copy-protected content and downloading stories.

### Translation and Speech Transcription

- **Multiple translation engines**: Choose Telegram (with automatic fallback to Google), Google, Yandex, TranSmart, Apple System Translation, or custom OpenAI / Anthropic-compatible LLM endpoints, with parallel requests for faster multi-segment translation.
- **End-to-end coverage**: Translate individual messages, full chats in real time, outgoing messages before sending, web pages, images (OCR), and rich-text messages, plus an optional quick-translate button.
- **Speech transcription**: Supports Telegram default, Apple on-device speech recognition, and custom OpenAI-compatible STT providers with a transcription task queue.

### Messaging and Productivity

- **Customizable actions**: Configure message context menus and double-click actions; resend directly or forward without attribution; search messages by author or across shared groups; use message bookmarks, group aliases, and unlimited local pins.
- **Input and typography**: Optional Pangu CJK/Latin spacing (on edit, send, or receive), rich-text message editing, unified Enter / ⌘Enter sending preferences, and folder selection after joining a chat.

### Media and Link Previews

- **Link preview repair**: Built-in rules for X / Twitter (`fixupx.com`), Instagram (`instagramfix.com`), TikTok, and Reddit, with custom host overrides merged with remote rules.
- **Media workflow**: Copy original images, paste high-quality images, send large photos with quality control, inspect media metadata, choose default video quality, enable download/upload speed boost, and export directly from Gallery and Stories.

### Appearance, Icons, and Navigation

- **28 app icons**: 17 cat icons with light and dark mode variants (defaulting to **Fluffy Ginger (Mint)**), 10 classic Regram icons, and the original Telegram icon.
- **Interface customization**: Compact chat list, hide list separators, align your own messages to the left, customize bottom bar items and width, adjust sticker sizes and timestamps, hide top stories and avatar story rings, and show peer ID, DC, registration, and creation dates in profiles.

### Networking, Settings, and Show Off

- **Networking and diagnostics**: Custom DoH (DNS over HTTPS), local DNS resolution for proxy hosts, IPv4 / IPv6 policy, VoIP over TCP, connection diagnostics, datacenter latency checks, and transfer statistics.
- **Multi-account and backups**: Settings are shared across accounts on the same Mac, with built-in settings search and category-based backup and restore.
- **Show Off**: Local simulation for Premium appearance, phone number display, rating, Stars, TON, and gifts.

> [!NOTE]
> “Show Off” only affects on-device display and local simulation records. It does not alter Telegram's server-side Premium benefits, real balances, or gift ownership. External translation, LLM, and speech services use the provider configuration you supply.

## Downloads and Installation

Reza **13.5.0 (283729)** requires **macOS 12.0 or later** and provides separate architecture packages:

| Mac Architecture | Package |
| --- | --- |
| Apple Silicon (M series) | [Reza-13.5.0-283729-arm64.dmg](https://github.com/RegramDev/Regram-macos/releases/download/v13.5.0-283729/Reza-13.5.0-283729-arm64.dmg) |
| Intel | [Reza-13.5.0-283729-x86_64.dmg](https://github.com/RegramDev/Regram-macos/releases/download/v13.5.0-283729/Reza-13.5.0-283729-x86_64.dmg) |

- SHA-256 checksums: [SHA256SUMS.txt](https://github.com/RegramDev/Regram-macos/releases/download/v13.5.0-283729/SHA256SUMS.txt)
- Fallback mirror & update source: [reza.vki.im](https://reza.vki.im) (automatic fallback on GitHub rate limits or network errors with strict SHA-256 verification)
- Full release history: [Changelog](CHANGELOG.en.md) · [All Releases](https://github.com/RegramDev/Regram-macos/releases)

Open the downloaded DMG, drag **Reza** to `Applications` (`/Applications/Reza.app`), and launch it from there. Starting with `13.5.0`, the bundle identifier (`app.reza.macos`), installer filename prefix, and automatic update feed switch to `Reza`, isolated from both official Telegram and legacy Regram; existing Regram users need a one-time manual install before using Reza's built-in updater.

<details>
<summary><strong>First-launch Gatekeeper notice (ad-hoc unsigned build)</strong></summary>

This release uses ad-hoc signing (`--unsigned`) without an Apple Developer certificate or notarization. If Gatekeeper blocks the first launch or reports that the app is damaged, verify that the DMG came from this repository's [GitHub Releases](https://github.com/RegramDev/Regram-macos/releases) and matches `SHA256SUMS.txt`, then allow it:

- **macOS 13 or later**: Open **System Settings → Privacy & Security → Open Anyway**, then confirm.
- **macOS 12 (Monterey)**: Open **System Preferences → Security & Privacy → General → Open Anyway**, then confirm.
- **If macOS reports the app is damaged**: Run `xattr -dr com.apple.quarantine /Applications/Reza.app` in Terminal to clear the download quarantine attribute before launching.

References: [Apple Support — Safely open apps on your Mac](https://support.apple.com/en-us/102445) · [macOS Monterey Guide](https://support.apple.com/en-gb/guide/mac-help/mh40616/12.0/mac/12.0)

</details>

Built-in updates can be configured under **Reza Pro**. The updater selects the matching architecture, verifies the SHA-256 digest, and installs updates on quit without touching your accounts or local data.

## Build from Source

See [INSTALL.md](INSTALL.md) (or [中文构建指南](INSTALL.zh-CN.md)) for the complete toolchain, submodule, and native dependency setup.

```sh
git clone https://github.com/RegramDev/Regram-macos.git
cd Regram-macos
cp Telegram-Mac/ApiCredentials.example.xcconfig Telegram-Mac/ApiCredentials.local.xcconfig
```

Enter your own `REZA_API_ID` and `REZA_API_HASH` in the local config file. After preparing submodules and native libraries, build and install the Release version using a fixed signing certificate (or pass `--unsigned` for an ad-hoc build):

```sh
python3 scripts/install-reza-release.py --identity YOUR_CERTIFICATE_SHA1
# Or build and install unsigned (ad-hoc):
python3 scripts/install-reza-release.py --unsigned
```

By default, the installer builds only for the current Mac's architecture, passes `STABLE` to Swift packages, validates the build, and installs to `/Applications/Reza.app`. Omit `--identity` on subsequent updates to reuse the same certificate. For separate Apple Silicon and Intel packaging, see [packaging instructions](INSTALL.md#separate-apple-silicon-and-intel-packages). Local API credentials and signing configuration are ignored by Git.

## Feedback and Community

- **Report an issue**: Open an issue in [GitHub Issues](https://github.com/RegramDev/Regram-macos/issues) with your Reza version, macOS version, and reproduction steps.
- **Community**: We support the [LINUX DO](https://linux.do/) community and appreciate the space it provides for developers to share and discuss open-source projects.

## Credits and License

Thanks to the contributors to [Telegram for macOS](https://github.com/TelegramMessenger/telegram-macos). Attribution for code and resources is documented in [Core](packages/RezaCore/ATTRIBUTION.md), [Services](packages/RezaServices/ATTRIBUTION.md), and [UI](packages/RezaUI/ATTRIBUTION.md).

This project is licensed under the [GNU GPL v2](LICENSE). Derived builds should use their own API credentials, application name, icons, and signing configuration, and retain attribution and license notices for the original authors and third-party resources.

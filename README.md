<div align="center">

<img src="Resources/AppIcon-1024.png" width="120" alt="Agy Bar Icon">

# Agy Bar

**Native macOS 14+ Menu Bar monitor for Google AI & GCP credits, Antigravity quotas, Colab Compute Units, and Flow credits.**

**零依赖纯原生 macOS 14+ 菜单栏软件：聚合监控多账号 Google AI / GCP 赠金、Antigravity 配额、Colab 算力分与 Flow 积分。**

![macOS 14+](https://img.shields.io/badge/macOS-14%2B-000000?logo=apple)
![Swift 5](https://img.shields.io/badge/Swift-5%20Pure%20Native-F05138?logo=swift&logoColor=white)
![Zero Dependencies](https://img.shields.io/badge/Dependencies-Zero-029768)
![Bundle Size](https://img.shields.io/badge/App%20Size-~2.7%20MB%20(.app)%20%7C%20~1.2%20MB%20bin-1E64EC)
![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)

[English](#-english) · [简体中文](#-简体中文) · [Step 1 Prelude (`Milk Google · 薅干谷歌`)](https://github.com/alexs-stone/milk-google)

</div>

---

## 🧭 Two-Stage Ecosystem: Prelude → Monitor / 完整两步闭环：前奏薅干 → 状态栏盯盘

| Stage / 阶段 | Project / 项目 | What It Does / 定位与作用 |
|---|---|---|
| **Stage 1 · Prelude 🎁**<br>*(Claim & Setup / 薅干前奏)* | **[Milk Google · 薅干谷歌](https://github.com/alexs-stone/milk-google)** | **Haven't claimed your `$300` / `$100` credits or VPS yet?** Install `milk-google` (`agy` / `claude` / `codex`) so your AI assistant guides you step-by-step through maxing out GCP `$300`, monthly `$100/$40/$10`, `$50/mo` budget alerts, Tokyo/US VPS + SSH, Colab & Flow.<br>**还没领权益或没开 VPS？** 先装「薅干谷歌」让 AI 手把手带你领齐用透并配齐防反撸护栏。 |
| **Stage 2 · Daily Monitor 📊**<br>*(Current Repo 📍 / 当前盯盘工具)* | **[Agy Bar](https://github.com/alexs-stone/agy-bar)** | **Track every account cleanly in your macOS 14+ Menu Bar** — live `agy` quotas, multi-currency `$300/$100` credits, `2026-11-16` `VPS ✅/❌` + `API ✅/❌`, Colab `🔥GPU:N`, and automatic **unclaimed `$0` onboarding** that links right back to Stage 1.<br>**日常多号状态栏盯盘**——若加了个 `$0` 未领新号，应用内直接弹窗引导回 Stage 1 一键安装「薅干谷歌」。 |

---

## 🌐 English

Inspired by [CodexBar](https://github.com/steipete/CodexBar), **Agy Bar** gives you a single, distraction-free menu bar glance at every Google AI developer perk across multiple Google accounts—without Electron bloat, browser cookie scraping, or Google "unsafe app" login blocks.

### ✨ Features

1. **Ultra-Lightweight Native macOS 14+ Menu Bar App (3 Skins · Auto/Light/Dark · Bilingual ZH/EN)**
   - Built with pure `SwiftUI` + `AppKit` (`swiftc -O`, zero third-party packages, no Node.js, no Electron).
   - **3 Live-Switchable Native Skins + Skin-Adaptive Menu Bar Icons**:
     - **Rings (`健康环`)**: Concentric dual 360° Apple Fitness rings (`Gemini` & `Claude·GPT`) + Control Center frosted grouping + concentric ring template icon in the menu bar.
     - **Minimal (`瑞士极简`)**: Warm Porcelain / Matte Graphite hairline ledger + 4-up 240° 25-tick Braun/Nomos precision watch dials + fine 240° dial-A template icon in the menu bar.
     - **Cockpit (`晶透座舱`)**: 4-node orbital mini-ring dock + macOS-Storage-style proportional `$300/$100` credit bar + specular VPS server blades + classic parabolic `"A"` arch icon in the menu bar.
   - **Instant Theme & Language Switching**: 1-click **Auto / Light / Dark** appearance toggle and built-in **简体中文 ↔ English** full-UI localization.

2. **Live Local CLI Probes & macOS "Glass" Quota Reset Chime (Zero-Token, Auto-Refreshed Every 5 Minutes)**
   - **Antigravity Dual-Engine Telemetry (`agy`)**: Executes `AGY_CLI_DISABLE_AUTO_UPDATE=true agy -p "/usage" --output-format json` to display both **Gemini** (`5h` + `Weekly`) and **Claude / GPT** (`5h` + `Weekly`) live quotas with exact reset countdowns.
   - **Quota Reset System Glass Chime (`SoundEngine`)**: Automatically detects genuine upward quota resets (`5h` or `Weekly` returning to full) without false alarms on startup, playing native macOS **Glass** with a 1-click mute toggle.
   - **Global Extra Reset Radar & Community Prayer (`GlobalResetTracker`)**: Integrates with [antigravityreset.com](https://antigravityreset.com/) to track Varun Mohan's (`@_mohansolo`) ad-hoc all-user extra reset announcements (`Last reset`, `Avg. interval`, cycle readiness progress, latest verified tweet excerpt, and a live `🙏 Pray` global counter with country flags) — automatically chiming **Glass** and refreshing `agy /usage` when a new global reset lands.
   - **Google Colab (`colab`)**: Executes `colab whoami` and `colab usage` (`google-colab-cli`) to sync live Compute Unit (CU) balance and display an **active GPU anti-idle warning** whenever `activeAssignments > 0`.

3. **Two-Phase Pure-Browser Login + Silent `--headless=new` CDP Multi-Account Sync**
   - **Never touches or decrypts** your personal Safari/Chrome/Brave cookies, and **never uses embedded `WKWebView`** (which Google blocks under RFC 8252 as *"This browser or app may not be secure"*).
   - **Phase 1 (One-Time Interactive Login)**: Launches your installed system browser (Google Chrome, Brave, Microsoft Edge, Arc, Chromium, or Vivaldi) with a **per-account isolated `--user-data-dir`** and **zero debugging/automation flags** — **100% Passkey & 2FA compatible**.
   - **Phase 2 (Background Sync)**: Every subsequent refresh launches `--headless=new` with an ephemeral CDP port (`--remote-debugging-port=0`) to silently scrape GCP Billing Credits (`/credits/all` & `FreeTrialUpgrade` status), Google Developer Program Benefits (detecting unclaimed monthly `Apply` grants), and Google Flow credit resets.
   - **Instant Duplicate-Account Detection**: Canonicalizes Google emails (case-insensitive, `googlemail.com` → `gmail.com`, ignoring `.` and `+tag` aliases) and GCP Billing Account IDs so shared accounts are caught immediately and never double-counted in the menu bar total.

4. **Multi-Currency GCP Credits, 2026-11-16 Policy Badges & Runway Math**
   - **Multi-Currency Parsing & Normalization**: Preserves native currencies (`$`, `€`, `£`, `¥`, `HK$`, `NT$`, `CA$`, `A$`, `S$`) on account cards and converts across currencies into a clean USD total in the menu bar.
   - **2026-11-16 Eligibility Scope Badges**: Explicitly flags what each USD bucket can pay for:
     - **GCP $300 Welcome / Free Trial**: `VPS ✅` · `API ❌` *(excluded from Gemini API & Vertex AI starting Nov 16, 2026)*
     - **Ultra/Pro Monthly Gen AI & Cloud Credits (`$100` / `$40` / `$10`)**: `VPS ✅` · `API ✅` *(12-month stackable validity, oldest-expiring consumed first)*
     - **AI Studio Free Tier & GCP Always Free Cards**: Displays live-verified AI Studio Free Tier rate limits (`Hydrogen / 3.8 Flash: 5 RPM · 250K TPM · 20 RPD`, `3.5 Flash Lite: 15 RPM · 500 RPD`, `Gemma 4: 30 RPM · 14.4K RPD`, `Embedding: 1,000 RPD`) and exact US Always Free VPS specs (`e2-micro · Xeon 2 shared vCPU / 0.25 core + 1 GB RAM + 30 GB pd-standard + Standard 200 GB/mo egress`).
   - **Concise Account Pills**: Compact 3-character email prefix + plan tier pills (`ali Ultra20x`, `bob Pro 5x`).
   - **Pre-Discount Runway Estimation**: Simulates oldest-expiring-first burn across active grants against configured monthly VPS workloads to estimate true remaining months of runway.

5. **Built-In Unclaimed Perks Onboarding & Privacy-First Local Storage**
   - **Closed-Loop Prelude Card**: Whenever you add an unclaimed `$0` account (or before binding your first account), **Agy Bar** automatically surfaces a **"🎁 还没领 GCP $300 + $100 赠金？"** card with 1-click **Copy Install Command**, **Copy Agent Starter Prompt**, and direct links to **[Milk Google · 薅干谷歌 (`milk-google`)](https://github.com/alexs-stone/milk-google)** so new users can max out credits cleanly in Antigravity, Claude Code, or Codex CLI.
   - All account metadata and isolated browser profiles stay strictly on your Mac inside `~/Library/Application Support/AgyBar/` (`accounts.json` and `browser-profiles/<uuid>`), completely outside any git repository. Orphaned profiles and empty draft records are pruned automatically on startup.

---

### 📦 Installation

#### Option A: Download Prebuilt Release (Recommended)
1. Download **[AgyBar-macos.zip](https://github.com/alexs-stone/agy-bar/releases/latest/download/AgyBar-macos.zip)** (or browse [GitHub Releases](https://github.com/alexs-stone/agy-bar/releases)).
2. Unzip and drag **`AgyBar.app`** into `/Applications/`.
3. Launch **Agy Bar** (on first launch from GitHub, if Gatekeeper prompts, right-click `AgyBar.app` → **Open**, or run `xattr -dr com.apple.quarantine /Applications/AgyBar.app`).

#### Option B: Build from Source (macOS 14+)
Requires only Apple Command Line Tools (`xcode-select --install`):

```bash
git clone https://github.com/alexs-stone/agy-bar.git
cd agy-bar
chmod +x build.sh
./build.sh
open build/AgyBar.app
```

`./build.sh` runs the parser/regression suites and isolated state integration tests, then builds `build/AgyBar.app` with an ad-hoc signature and generated `AppIcon.icns`. Tests use temporary storage and fake services; they do not sign in to Google or modify your accounts.

The build targets **macOS 14.0** and verifies the executable's actual deployment target, architecture, and signature. It produces a **single-architecture** app matching `uname -m`, not a Universal app. Use `BUILD_ARCH=arm64 ./build.sh` for Apple Silicon or `BUILD_ARCH=x86_64 ./build.sh` for Intel; running the tests also requires a compatible runtime. Validate a packaged executable with `./build.sh --verify-binary PATH`. Run the build-script regression checks with `bash Tests/BuildTests.sh`.

If account storage cannot be decoded or changes externally, account writes stop and a persistent warning appears. The original file and browser profiles are retained; recovery copies use `accounts.recovery-*.json`, and successful saves preserve `accounts.last-good.json`. Repair the account file and restart before resuming writes. A failed web source keeps its previous balance with a stale-data warning; only a verified empty result clears it. USD totals and runway use static FX estimates; ambiguous legacy yen symbols and unsupported currencies are excluded from converted totals until their currency is verified.

---

### 🔗 Step 1 Prelude: Companion Agent Skill (`Milk Google · 薅干谷歌`)

Haven't claimed your perks yet? Start with Step 1 **[Milk Google (`milk-google`)](https://github.com/alexs-stone/milk-google)** — a bilingual cross-agent skill (compatible with Antigravity `agy`, Claude Code, and OpenAI Codex CLI) that walks you and your coding agent step-by-step through:
- Claiming **GCP $300 Free Trial** + monthly **Google Developer Program $100/$40/$10 Gen AI & Cloud credits**
- Setting **$50/mo pre-discount budget guardrails** & provisioning a credit-covered **Tokyo `e2-medium` VPS** or **US Always Free `e2-micro`** with passwordless SSH
- Managing **Colab 2,500 / 500 CU** (`colab run` / `colab stop`) and **Google Flow 25,000 CR/mo** safely
- Configuring `agy`, `colab`, `gflow-cli`, and `gemini-api` CLIs — or click **`📋 复制安装命令`** / **`💬 复制唤醒词`** directly inside Agy Bar!

---

## 🇨🇳 简体中文

受 [CodexBar](https://github.com/steipete/CodexBar) 启发，**Agy Bar** 是一款专为 Google AI 开发者与多号党打造的轻量原生 macOS 菜单栏监控工具——不依赖 Electron、不撬取个人浏览器 Cookie、不触发 Google「此浏览器或应用可能不安全」登录拦截。

### ✨ 核心功能

1. **极简纯原生 macOS 14+ 菜单栏应用（三皮肤 · 深浅模式切换 · 中英双语）**
   - 纯正 `SwiftUI` + `AppKit` 编写（`swiftc -O` 编译，零第三方依赖、无 Node.js、无 Electron）。
   - **3 套内置原生皮肤 + 专属状态栏动态图标**：
     - **健康环（默认）**：Apple Watch 同心双环（`Gemini` 与 `Claude·GPT` `5h + 周`）+ 苹果控制中心柔雾分组 + 顶部菜单栏双同心微环图标。
     - **瑞士极简**：暖瓷白 / 哑光石墨灰无框细线账本 + 4 联 `240°` 精密刻度表盘 + 顶部菜单栏极简表盘 A 图标。
     - **晶透座舱**：一字型 4 节点轨道微环 + macOS 存储风格 `$300/$100` 资金占比条 + 顶沿高光 VPS 刀片 + 经典抛物线 `"A"` 拱门进度条图标。
   - **一键深浅模式与中英切换**：面板内直接支持 **跟随系统 / 浅色 / 深色** 实时切换，以及 **简体中文 ↔ English** 全界面双语切换。

2. **本地 CLI 实时探针与系统 `Glass` 满血提示音（0 Token 消耗，每 5 分钟自动刷新）**
   - **Antigravity 双引擎实时配额 (`agy`)**：调用 `AGY_CLI_DISABLE_AUTO_UPDATE=true agy -p "/usage" --output-format json`，同时监控 **Gemini** 与 **Claude / GPT** 各自的 5 小时与周配额及倒计时。
   - **系统 `Glass` 满血提示音**：精准识别 5 小时或周配额回升满血瞬间（冷启动零误报），自动播放清脆的 macOS 原生琉璃音（`Glass`），面板右上角支持一键静音开关。
   - **全员额外满血重置雷达与全球祈祷（`antigravityreset.com`）**：联动追踪 Varun Mohan（`@_mohansolo`）全员额外重置公告（显示距上次重置时长、历史均隔周期进度、原帖摘要，以及实时全球 **`🙏 祈祷`** 计数与国家/地区旗帜榜）；检测到新一轮全员大赦时自动响起 `Glass` 提示音并刷新本地配额。
   - **Google Colab (`colab`)**：调用 `colab whoami` 与 `colab usage`（`google-colab-cli`），实时同步算力单元（CU）余额并在有活跃 GPU 时触发防空烧警示。

3. **两阶段纯净浏览器登录 + 静默 `--headless=new` CDP 多账号同步**
   - **绝不读取或解密**你日常使用的 Safari/Chrome/Brave 个人 Cookie，也不使用会被 Google RFC 8252 策略拦截的内置 `WKWebView`。
   - **Phase 1（仅首次登录）**：调用系统已安装的 Chromium 浏览器（Chrome / Brave / Edge / Arc / Chromium / Vivaldi），为每个账号分配**独立隔离的 `--user-data-dir`**，且**不带任何调试/自动化参数**——**100% 兼容 Passkey 与两步验证**。
   - **Phase 2（后台静默刷新）**：后续所有同步均以 `--headless=new` + 临时端口（`--remote-debugging-port=0`）无弹窗静默抓取 GCP 账单赠金（`/credits/all` 与 `FreeTrialUpgrade` 状态）、Google Developer Program 福利页（自动检测待 `Apply` 领取的月度赠金）以及 Google Flow 积分与重置时间。
   - **秒级重复账号去重**：自动规范化 Gmail 别名（忽略大小写、`googlemail.com` 与 `gmail.com`、`.` 与 `+tag`）及 GCP 账单 ID，避免同一账号或共享账单重复录入、虚增菜单栏总额。

4. **多币种 GCP 赠金、2026-11-16 新规范围标注与续航推算**
   - **多币种解析与折算**：账单卡片保留原始币种展示（支持 `$`、`€`、`£`、`¥`、`HK$`、`NT$`, `CA$`, `A$`, `S$`），菜单栏汇总自动折算为近似 USD 总额。
   - **2026-11-16 可用范围徽章**：清晰标明每笔美元赠金的适用边界：
     - **GCP $300 新户试用赠金**：`VPS ✅` · `API ❌` *（2026 年 11 月 16 日起已排除 Gemini API / Vertex AI）*
     - **Ultra/Pro 月度 Gen AI & Cloud 赠金（`$100` / `$40` / `$10`）**：`VPS ✅` · `API ✅` *（每笔 12 个月有效可叠加，按最早到期优先扣费）*
     - **AI Studio 免费层额度与永久免费 VPS 规格直显**：卡片直接展示实测免费层限速明细（`Hydrogen / 3.8 Flash` `5 RPM · 250K TPM · 20/天`、`3.5 Flash Lite` `15 RPM · 500/天`、`Gemma 4` `30 RPM · 14.4K/天`、`Embedding` `1,000/天`）与美区永久免费 VPS 完整硬件型号（`e2-micro`：Xeon 2 共享 vCPU / 0.25 基线核 + `1 GB` 内存 + `30 GB pd-standard` 标准机械盘 + `Standard` 200 GB/月出站）。
   - **紧凑账号胶囊标签**：自动生成「3 位邮箱前缀 + 订阅档位」短标签（如 `ali Ultra20x`、`bob Pro 5x`）。
   - **折前月耗续航推算**：按「最早到期优先消耗」模拟多笔赠金与当前 VPS 月耗，估算真实可稳定运行的月数（Runway）。

5. **未领号前奏引导与隐私优先本地存储**
   - **未领号自动引导闭环**：添加新账号检测到可用赠金为 `$0`（或尚未绑定账号）时，界面自动展示 **「🎁 还没领 GCP $300 + $100 赠金？（前奏引导）」** 卡片（底部栏 `🎁 薅干谷歌 Skill` 与 `2026 范围速查` 窗口同样内置），支持一键 **`📋 复制安装命令`** 与 **`💬 复制唤醒词`** 跳转到 **[Milk Google · 薅干谷歌 (`milk-google`)](https://github.com/alexs-stone/milk-google)**，直接让 Antigravity / Claude Code / Codex 手把手带你领齐权益并开好免密 VPS。
   - 所有账号数据与独立浏览器配置均保存在本地 `~/Library/Application Support/AgyBar/`（`accounts.json` 与 `browser-profiles/<uuid>`），绝不写入任何代码仓库；启动时自动清理空草稿与孤立浏览器目录。

---

### 📦 安装方式

#### 方式一：下载预编译 Release（推荐）
1. 直接下载 **[AgyBar-macos.zip](https://github.com/alexs-stone/agy-bar/releases/latest/download/AgyBar-macos.zip)**（或访问 [GitHub Releases](https://github.com/alexs-stone/agy-bar/releases)）。
2. 解压后将 **`AgyBar.app`** 拖入 `/Applications/` 应用程序目录。
3. 双击运行（若首次打开遇到 macOS Gatekeeper 提示，请右键 `AgyBar.app` → **打开**，或执行 `xattr -dr com.apple.quarantine /Applications/AgyBar.app`）。

#### 方式二：源码编译（macOS 14+）
仅需安装 Apple Command Line Tools（`xcode-select --install`）：

```bash
git clone https://github.com/alexs-stone/agy-bar.git
cd agy-bar
chmod +x build.sh
./build.sh
open build/AgyBar.app
```

`./build.sh` 先运行解析器回归测试和独立的状态集成测试，再构建带图标与本地签名的 `build/AgyBar.app`。测试使用临时目录和模拟服务，不登录 Google，也不修改真实账号。

构建固定最低系统版本为 **macOS 14.0**，并检查二进制的实际最低系统版本、架构和签名。默认生成与 `uname -m` 一致的**单架构**应用，并非 Universal 包。Apple Silicon 使用 `BUILD_ARCH=arm64 ./build.sh`，Intel 使用 `BUILD_ARCH=x86_64 ./build.sh`；执行测试同样需要兼容的运行环境。发行包解压后可运行 `./build.sh --verify-binary 可执行文件路径` 校验；构建脚本回归检查为 `bash Tests/BuildTests.sh`。

账号文件损坏或被外部修改时，应用会暂停账号写入并持续显示告警，保留原文件及登录目录。恢复副本为 `accounts.recovery-*.json`，成功保存前会保留 `accounts.last-good.json`；请修复账号文件并重启后再继续操作。网页某一来源读取失败时保留旧余额并标记可能过时，只有确认空结果才清零。美元合计与续航使用静态汇率估算；旧数据中无法区分人民币与日元的符号，以及不支持换算的币种，会保留原金额但暂不纳入折算合计。

---

### 🔗 第一步前奏：配套 Agent 技能（`Milk Google · 薅干谷歌`）

还没领取 `$300 + $100` 权益？先从第一步前奏项目 **[Milk Google · 薅干谷歌 (`milk-google`)](https://github.com/alexs-stone/milk-google)** 开始 —— 支持 Antigravity (`agy`)、Claude Code 与 OpenAI Codex CLI，手把手协助你完成：
- 领取 **GCP $300 试用赠金** 与每月 **Google Developer Program $100/$40/$10 Gen AI & Cloud 赠金**
- 配置 **$50/月折前预算告警**，并用赠金部署 **东京 `e2-medium` VPS** 或 **美区 Always Free `e2-micro`**（含免密 SSH）
- 安全使用 **Colab 2,500 / 500 CU**（`colab run` / `colab stop`）与 **Google Flow 25,000 CR/月**
- 一键配置 `agy`、`colab`、`gflow-cli` 与 `gemini-api` 等本地 CLI（也可直接在 Agy Bar 底部或弹窗中点击 **`📋 复制安装命令`** / **`💬 复制唤醒词`** 一键发起）

---

## 📄 License

[MIT](LICENSE)

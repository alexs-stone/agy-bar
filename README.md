# GoogleCreditsBar

> **Zero-dependency native macOS 14+ Menu Bar app (~1 MB)** inspired by [CodexBar](https://github.com/steipete/CodexBar) — tracks **Antigravity quotas**, **Google Colab Compute Units**, **GCP $300 Free Trial**, **Ultra/Pro monthly $100/$40/$10 Gen AI credits**, and **Google Flow credits** across multiple isolated Google accounts, with **2026 eligibility scope badges** (`VPS ✅/❌`, `Gemini API ✅/❌`) and VPS runway math.
>
> **零依赖纯原生 macOS 菜单栏软件（仅 ~1 MB）**：对标 CodexBar，聚合监控 **Antigravity 配额 + Colab 算力分（含防忘关 GPU 提醒）+ 多账号 GCP $300/$100 赠金余额与到期日 + Flow 积分 + 2026 可用范围标注**。

---

## Highlights / 亮点

- **Tiny & Zero-Dependency**: Pure Swift (`SwiftUI` + `AppKit` + `WebKit`), no Electron, no Node.js, no third-party dependencies.
- **No Browser Cookie Scraping & Zero Google "Unsafe App" Blocks**: Never touches or decrypts your personal Safari/Chrome/Brave cookies, and avoids embedded `WKWebView` sign-in (which Google blocks under RFC 8252). Instead, each account uses a genuine system browser (Chrome / Brave / Edge / Arc) with its own isolated `--user-data-dir` profile:
  - **First time only**: Sign in once in a real browser window (full Passkey / 2FA support) — the window closes automatically right after login.
  - **Every sync thereafter**: Runs **100% headlessly in the background (`--headless=new`)** with zero popups and zero re-logins.
- **Dual Auto-Sync Engine**:
  1. **Local CLI Probe (instant, 0 tokens)**: Runs `AGY_CLI_DISABLE_AUTO_UPDATE=true agy -p "/usage" --output-format json` for live Antigravity 5h/weekly quotas and `colab whoami && colab usage` for live Colab CU balance & active GPU warnings.
  2. **Per-Account Headless Browser Sync**: Silently visits your GCP Billing Credits, Google Developer Program Benefits (checks unclaimed monthly `$100/$40/$10` grants), and Google Flow to parse live balances and expiry dates, with instant duplicate-account detection.
- **2026 Eligibility Scope Engine**: Clearly flags the **Nov 16, 2026** rule — `$300` Free Trial covers VPS/infra (`VPS ✅`, `API ❌`), while monthly Ultra/Pro Gen AI credits cover both (`VPS ✅`, `API ✅`).
- **Privacy-First Local Storage**: Account records are stored solely in `~/Library/Application Support/GoogleCreditsBar/accounts.json`, completely outside this repository.

---

## Build & Run (macOS 14+)

Requires only Apple Command Line Tools (`xcode-select --install`).

```bash
chmod +x build.sh
./build.sh
open build/GoogleCreditsBar.app
```

To install permanently, drag `build/GoogleCreditsBar.app` into `/Applications/`.

## License

MIT

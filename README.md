# NotchPing

**A lightweight, native macOS Dynamic Island for Claude Code, Codex & local AI agents.**

See what's running, catch approval prompts the instant they appear, and jump straight back to the right terminal or IDE — all in a **1.1 MB native SwiftUI app** that hugs your MacBook notch.

![NotchPing 10-second Demo](docs/assets/demo.gif)

[Download Free Beta (`v0.1.0`)](https://github.com/ttone33343-cmyk/NotchPing/releases/latest) · [Live Preview Site](https://ttone33343-cmyk.github.io/NotchPing/) · macOS 14+ · Apple Silicon

---

## Real MacBook Hardware Screenshots

| Compact Notch State | Expanded Live Activity (Auto-detected Codex) |
|---|---|
| ![NotchPing compact notch state](docs/assets/real-compact.png) | ![NotchPing expanded live card](docs/assets/real-expanded.png) |

## Why NotchPing?

- **Notch-native spring animations.** A pitch-black Dynamic Island hugs the physical MacBook notch and springs open on hover. On external or notchless displays, it floats cleanly at the top center.
- **Zero-config live watcher.** Automatically detects running Codex and Claude Code processes plus models loaded in local Ollama right out of the box. *(Note: a running process indicates an active session, not necessarily an actively generating turn.)*
- **One-click Claude Code hook + CLI one-liner.** Click **Install Claude Code Hook** in the menu bar to safely wire approval and completion alerts (backs up your config first; uninstall cleanly from the same menu). Click **Copy Codex / CLI One-Liner** to trigger custom alerts from Codex or any terminal script.
- **Click to jump straight back.** Tap the `↗` button on any card or alert banner to bring the matching terminal or IDE right back to the front.

## Install (`v0.1.0` Free Beta)

1. Download **`NotchPing-0.1.0-arm64.dmg`** from [GitHub Releases](https://github.com/ttone33343-cmyk/NotchPing/releases/latest).
2. Open the DMG and drag **`NotchPing.app`** into **Applications**.
3. Open **NotchPing** from Applications.
   - **Unsigned Beta Note:** This free early beta is **not yet notarized with an Apple Developer certificate**. If macOS blocks it on first launch, try **Right-click → Open**, or go to **System Settings → Privacy & Security → Open Anyway** ([Apple's official guide](https://support.apple.com/en-us/102445)), or run:
     ```bash
     xattr -cr /Applications/NotchPing.app && open /Applications/NotchPing.app
     ```
4. Click the half-circle icon in the top-right menu bar and select **Run 10s Demo Sequence** to try the animations immediately.

## Build from Source

Requires macOS 14+ (Apple Silicon) and Xcode Command Line Tools (`swift` 6+):

```bash
./scripts/build-app.sh
open dist/NotchPing.app
```

## Privacy

100% local. Zero cloud services, zero accounts, zero telemetry. NotchPing only checks local process names/PIDs, Ollama's loopback status endpoint (`127.0.0.1:11434/api/ps`), and local JSONL status events in `~/.notchping/events.jsonl`. It never reads your source code, prompts, or API keys.

## Feedback & Roadmap

Have a bug report or feature request (like rate-limit / quota timers, custom sounds, or additional AI agents)? [Open an issue](https://github.com/ttone33343-cmyk/NotchPing/issues) — your feedback directly shapes what ships next!

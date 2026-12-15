# Security Policy

## Scope & Privacy Guarantee

NotchPing runs 100% locally on your Mac with zero network telemetry, zero analytics, and zero cloud sync.

- Process watching reads only local process names, parent PIDs, and Ollama's local loopback status endpoint (`http://127.0.0.1:11434/api/ps`).
- Hook and CLI events are stored locally in `~/.notchping/events.jsonl`.
- NotchPing never reads source code, prompts, environment variables, or API keys.

## Supported Versions

| Version | Supported |
| ------- | --------- |
| 0.1.x   | Yes       |

## Reporting a Vulnerability

If you discover a security issue (for example, in the hook installer, shell emitter script, or JSONL parser), please report it privately via GitHub Security Advisories or open a minimal issue on https://github.com/ttone33343-cmyk/NotchPing/issues without posting sensitive local data.

We aim to acknowledge reports within 48 hours and release a fix promptly.

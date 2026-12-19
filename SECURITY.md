# Security Policy

## Supported versions

ashTerm is pre-1.0. Security fixes are applied to the latest `master` only.

| Version | Supported |
|---|---|
| master (latest) | ✅ |
| older builds | ❌ |

## Reporting a vulnerability

Please **do not** open a public issue for a security vulnerability.

Instead, report it privately to the project maintainer (**Ashot Mirzoian**, [@ashashot](https://github.com/ashashot)) through GitHub:
use the repository's **Security** tab → **Report a vulnerability**
([private vulnerability reporting](https://github.com/ashashot/ashTerm/security/advisories/new)), or email [ashashot@gmail.com](mailto:ashashot@gmail.com).

Include:

- A description of the issue and its impact.
- Steps to reproduce, ideally a minimal proof of concept.
- The ashTerm build / commit hash and your macOS version.

We will acknowledge the report and agree on a disclosure timeline with you.

## Scope notes

ashTerm is a local terminal application. It reads process information and terminal
output on your machine and stores session history locally
(`~/Library/Application Support/ashTerm/`). It does not run a network service by
default. Issues that involve leaking process or terminal data, or escaping the
session sandbox, are especially welcome reports.

Known boundaries:

- **Phone remote** (Settings → Remote, off by default) listens on every network interface over
  plain HTTP. Every API call needs the pairing token, but anyone able to read the traffic can take
  the token and control ashTerm. Use it on trusted Wi‑Fi or through a VPN such as Tailscale.
  Unpair All Phones in Settings → Remote replaces a token that may have leaked.
- **Built-in model server** (Settings → Agents, off by default) has no login. It accepts
  connections from this Mac only and refuses requests from web pages, but any local process can use it.
- **Control socket**: processes running as your user can send commands to ashTerm sessions.
- **Claude Code status line**: the `statusLine` command of a project's `.claude/settings.json` runs
  as your user, as it does in Claude Code itself. Review that file before opening a project you do not trust.
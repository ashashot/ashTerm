# Security Policy

## Supported versions

ashTerm is pre-1.0. Security fixes are applied to the latest `master` only.

| Version | Supported |
|---|---|
| master (latest) | ✅ |
| older builds | ❌ |

## Reporting a vulnerability

Please **do not** open a public issue for a security vulnerability.

Instead, report it privately to the project maintainer through GitHub:
use the repository's **Security** tab → **Report a vulnerability**
(private vulnerability reporting), or contact the maintainer directly.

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
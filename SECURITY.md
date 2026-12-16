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
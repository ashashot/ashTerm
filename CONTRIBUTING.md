# Contributing to ashTerm

Thanks for your interest in improving ashTerm! This document explains how to get set up
and what we expect from contributions.

## Code of conduct

This project adheres to the [Code of Conduct](CODE_OF_CONDUCT.md). By participating,
you are expected to uphold it.

## How to contribute

### Reporting bugs

Open an issue using the **Bug report** template. Include:

- What you did and what you expected.
- What actually happened (paste the relevant terminal output if any).
- Your macOS version and ashTerm build.

### Suggesting features

Open an issue using the **Feature request** template. Describe the problem you are
solving, not just the solution — it helps us discuss the right approach.

### Pull requests

1. Fork the repo and create a branch from `master`.
2. Make your change. Keep it focused: one idea per pull request.
3. Add or update tests where it makes sense (`scripts/test.sh` runs the core tests).
4. Make sure the project builds: `scripts/build-app.sh`.
5. Open a pull request against `master` with a clear description of what and why.

## Building locally

You need Xcode with the Metal Toolchain component
(`xcodebuild -downloadComponent MetalToolchain`). If `xcode-select` points to Command
Line Tools, set `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer`.

```sh
open ashTerm.xcodeproj     # scheme AshTerm, ⌘R to run
scripts/build-app.sh       # build/ashTerm.app (release, ad-hoc signed)
scripts/test.sh            # core tests
```

The Xcode project is generated from `project.yml`. After changing settings or the file
set, run `xcodegen generate`. When building in Xcode, select your own Development Team
in Signing & Capabilities (or use `scripts/build-app.sh` for an ad-hoc signed build).
For the iOS companion app, see [iOS/README.md](iOS/README.md).

## Style

- Swift: follow the conventions already in the codebase.
- The user interface is in English.
- Keep changes to shared files (project settings, CI) minimal and mention them in your
  pull request.

## License

By contributing, you agree that your contributions will be licensed under the
[MIT License](LICENSE).
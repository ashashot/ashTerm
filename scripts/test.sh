#!/bin/zsh
# Runs the core tests in their own build folder, building only the test target.
#
# Plain `swift test` also builds the app and CLI executables in test mode. Alternating that
# with `swift build --product AshTerm` in one .build folder, SwiftPM 6.4 links executables
# from incomplete object lists ("Undefined symbols"). Tests only need AshCore.
set -euo pipefail
cd "${0:A:h}/.."
export DEVELOPER_DIR=${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}
swift build --target AshCoreTests --scratch-path .build/tests
swift test --skip-build --scratch-path .build/tests "$@"

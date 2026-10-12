#!/bin/zsh
# Runs the core tests in their own build folder, building only the test target.
#
# Tests only need AshCore; building just that target keeps test runs fast and independent
# of the app build.
set -euo pipefail
cd "${0:A:h}/.."
export DEVELOPER_DIR=${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}
swift build --target AshCoreTests --scratch-path .build/tests
swift test --skip-build --scratch-path .build/tests "$@"

#!/bin/zsh
# Builds build/ashTerm.app from the SwiftPM product. Usage: scripts/build-app.sh [debug|release]
set -euo pipefail
cd "${0:A:h}/.."
configuration=${1:-release}
export DEVELOPER_DIR=${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}

swift build -c "$configuration" --product AshTerm
binary_dir=$(swift build -c "$configuration" --show-bin-path)

app=build/ashTerm.app
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$binary_dir/AshTerm" "$app/Contents/MacOS/AshTerm"
cp Resources/Info.plist "$app/Contents/Info.plist"
# SwiftPM resource bundles (SwiftTerm ships shaders) must sit next to the executable.
for bundle in "$binary_dir"/*.bundle(N); do
    cp -R "$bundle" "$app/Contents/Resources/"
done
codesign --force --deep --sign - "$app" >/dev/null
echo "$app"

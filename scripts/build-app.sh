#!/bin/zsh
# Builds build/ashTerm.app from the SwiftPM product. Usage: scripts/build-app.sh [debug|release]
set -euo pipefail
cd "${0:A:h}/.."
configuration=${1:-release}
export DEVELOPER_DIR=${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}

swift build -c "$configuration" --product AshTermApp
swift build -c "$configuration" --product ashterm
binary_dir=$(swift build -c "$configuration" --show-bin-path)

app=build/ashTerm.app
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
# Product names differ from "ashterm" by more than case: the file system is case-insensitive.
cp "$binary_dir/AshTermApp" "$app/Contents/MacOS/AshTerm"
# The CLI goes on PATH inside sessions (see TerminalSession.cliDirectory).
mkdir -p "$app/Contents/Resources/bin"
cp "$binary_dir/ashterm" "$app/Contents/Resources/bin/ashterm"
cp Resources/Info.plist "$app/Contents/Info.plist"
plutil -replace CFBundleIdentifier -string com.mbx.ashterm "$app/Contents/Info.plist"
cp Resources/AppIcon.icns "$app/Contents/Resources/AppIcon.icns"
cp -R Sources/AshTermApp/Localization/ru.lproj "$app/Contents/Resources/"
# SwiftPM resource bundles (SwiftTerm ships shaders) must sit next to the executable.
for bundle in "$binary_dir"/*.bundle(N); do
    cp -R "$bundle" "$app/Contents/Resources/"
done
codesign --force --deep --sign - "$app" >/dev/null
echo "$app"

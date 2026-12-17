#!/bin/bash
# Run the app-only checks on Apple silicon after swift build.
set -euo pipefail
cd "$(dirname "$0")/../.."
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
views=Sources/AshTermApp/Views
out=.build/out/Products/Debug
run_check() {
    local name="$1"
    shift
    echo "Checking $name"
    cat "Tests/Standalone/${name}Tests.swift" >> "$tmp/source.swift"
    swiftc -parse-as-library "$tmp/source.swift" "$@" -o "$tmp/check"
    "$tmp/check"
}

sed -n '/ChatLoopDetector begin/,/ChatLoopDetector end/p' "$views/ProjectChatView.swift" |
    sed '/^extension ChatLoopDetector.Turn/,/^}/d' > "$tmp/source.swift"
run_check ChatLoopDetector
sed -n '/InspectorDigest begin/,/InspectorDigest end/p' "$views/SessionInspector.swift" |
    sed '/^extension InspectorDigest.Item/,/^}/d' > "$tmp/source.swift"
run_check InspectorDigest
{ echo 'import Darwin'; sed -n '/ProjectDiskUsage begin/,/ProjectDiskUsage end/p' Sources/AshTermApp/Sessions/SessionMonitor.swift; } > "$tmp/source.swift"
run_check ProjectDiskUsage
sed -n '/^enum ProjectSessionScope {/,/^}/p' "$views/ProjectDashboard.swift" > "$tmp/source.swift"
run_check ProjectSessionScope
{ echo 'import Foundation'; sed -n '/BudgetInput begin/,/BudgetInput end/p' "$views/ProjectDashboard.swift"; } > "$tmp/source.swift"
run_check BudgetInput
{ printf 'import Foundation\nimport CryptoKit\n'; sed -n '/ProjectMemory begin/,/ProjectMemory end/p' "$views/ProjectRoomSheet.swift"; } > "$tmp/source.swift"
run_check ProjectMemory
{ echo 'import Foundation'; sed -n '/Mail ledger begin/,/Mail ledger end/p' Sources/AshTermApp/Sessions/SessionStore+Rooms.swift; } > "$tmp/source.swift"
run_check MailLedger

for name in MissionProject ProjectHandoff; do
    {
        echo 'import Foundation'
        echo 'import AshCore'
        sed -n "/^private struct $name:/,/^}/p" "$views/ProjectsSection.swift"
        sed -n "/^enum $name {/,/^}/p" "$views/ProjectDashboard.swift"
    } > "$tmp/source.swift"
    run_check "$name" -target arm64-apple-macosx27.0 -I "$out" -I "$out/include" "$out/libAshCore.a" \
        -framework AudioToolbox -framework CoreAudio -lcompression -Xlinker -dead_strip
done

sed -n '/^enum TaskMeter {/,/^}/p' Sources/AshTermApp/Sessions/SessionStore.swift > "$tmp/source.swift"
run_check TaskMeter
{ echo 'import Foundation'; sed -n '/VoiceTaskDraft begin/,/VoiceTaskDraft end/p' "$views/ProjectsSection.swift"; } > "$tmp/source.swift"
run_check VoiceTaskDraft

agents=Sources/AshTermApp/Agents
{
    sed -n '1,/^enum LocalModels {/ { /^enum LocalModels {/!p; }' "$agents/AgentLauncher.swift"
    sed -n '/^enum AgentInstructions {/,/^}/p; /^enum AgentCatalog {/,/^}/p; /^enum Shell {/,/^}/p' "$agents/AgentLauncher.swift"
    sed -n '/^enum RoleLauncher {/,/\/\/\/ Writes the instructions/p' "$agents/RoleLauncher.swift"
    echo '}'
} > "$tmp/source.swift"
run_check AgentLaunch -target arm64-apple-macosx27.0 -I "$out" -I "$out/include" "$out/libAshCore.a" \
    -framework AudioToolbox -framework CoreAudio -lcompression -Xlinker -dead_strip

{ echo 'import Foundation'; sed -n '/SidebarQuota begin/,/SidebarQuota end/p' "$views/SessionSidebar.swift"; } > "$tmp/source.swift"
run_check SidebarQuota -swift-version 6

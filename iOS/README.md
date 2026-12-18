# ashTerm Remote (iOS)

A native iPhone and iPad app for ashTerm's phone remote: project chats, approvals and live sessions.
It talks to the same JSON API as the web remote (`Sources/AshTermApp/Remote/RemoteAccess.swift`).

## Pairing

On the Mac: ashTerm → Settings → Remote, turn on phone access. In the app tap **Scan QR Code**, or paste the pairing link.
The token is kept in the Keychain (this device only). If the Mac's token is regenerated, the app asks to pair again.

## Project tasks

Update both apps. In **Chats**, open a project and tap the checklist in the toolbar.
The list refreshes every three seconds while open. Expand a task to read its description,
latest change request and result. Tap **+** to create a task, optionally choosing a room
and an agent. Automatic assignment follows the project settings on the Mac.

## Notifications

Update both apps. In ashTerm Remote, open **Mac**, tap **Enable Notifications**, and allow
alerts in the iOS prompt. While ashTerm Remote is open, it can show task status changes,
completions, and requests for your input from the paired Mac.

## Usage limits

The **Mac** tab shows the remaining Claude, Codex and Gemini limits, as in the sidebar on the Mac
(`GET /api/limits`). Providers hidden in ashTerm → Settings are hidden here too. Update both apps.

## Voice messages

Tap the microphone in a session or an empty chat composer to record up to two minutes of mono AAC.
Stop keeps the recording ready to send. Cancel discards it. Send transfers the M4A file to the paired Mac
without transcription. If sending fails, retry before leaving the screen.

Update both apps for audio support. The Mac saves recordings in `~/Library/Application Support/ashTerm/remote-audio`
and removes files older than seven days when the remote server starts. A session receives the quoted file path
without Return. Chat recipients receive a message containing the path. Access to the audio depends on the agent's
file permissions and audio support.

## Build

```sh
cd iOS
xcodegen generate          # the project is generated from project.yml
open AshTermRemote.xcodeproj
```

Tests: `xcodebuild -project AshTermRemote.xcodeproj -scheme AshTermRemote -destination 'platform=iOS Simulator,name=iPhone 17 Pro' test`

The simulator has no camera: debug builds pair from the `ASHTERM_PAIRING_LINK` environment variable
(`SIMCTL_CHILD_ASHTERM_PAIRING_LINK=… xcrun simctl launch <device> com.mbx.ashterm.remote`).

# ashTerm Remote (iOS)

A native iPhone and iPad app for ashTerm's phone remote: project chats, approvals and live sessions.
It talks to the same JSON API as the web remote (`Sources/AshTermApp/Remote/RemoteAccess.swift`), so the Mac side needs no changes.

## Pairing

On the Mac: ashTerm → Settings → Remote, turn on phone access. In the app tap **Scan QR Code**, or paste the pairing link.
The token is kept in the Keychain (this device only). If the Mac's token is regenerated, the app asks to pair again.

## Dictation

The microphone button sits in place of Send while the field is empty (in chats and in sessions).
Speech is turned into text as you talk, on the iPhone when the language model is installed; only the text goes to the Mac.
While recording: ✕ cancels, ■ puts the text into the field to edit, ↑ sends it at once.
Touch and hold the microphone to choose the language; the choice is remembered.

## Build

```sh
cd iOS
xcodegen generate          # the project is generated from project.yml
open AshTermRemote.xcodeproj
```

Tests: `xcodebuild -project AshTermRemote.xcodeproj -scheme AshTermRemote -destination 'platform=iOS Simulator,name=iPhone 17 Pro' test`

The simulator has no camera: debug builds pair from the `ASHTERM_PAIRING_LINK` environment variable
(`SIMCTL_CHILD_ASHTERM_PAIRING_LINK=… xcrun simctl launch <device> com.mbx.ashterm.remote`).

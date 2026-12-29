# MacPulse

MacPulse is a native Swift 6 and SwiftUI system monitor for macOS 14 or later. The packaged app lives in the menu bar without a Dock icon. Choose **Open MacPulse** from the waveform menu to reopen the main window.

- **Overview and Performance** show live CPU, memory, thermal, power, disk and network readings with 60-second charts.
- **Processes** groups apps and helpers or shows a sortable raw process table. Protected processes stay locked.
- **Storage** estimates cache and log sizes, flags possible leftovers and checks Desktop, Documents, Downloads, Movies, Music and Pictures for files of 100 MB or more and duplicate content. Scans are local and cancellable. Duplicates are grouped by size and SHA-256 with one copy locked. Review the selection before moving items to Trash. Undo Log can restore them until Trash is emptied if their original paths are free.
- **Gaming Mode** previews quit requests, respects an editable allowlist and records a session for restoring apps. MacPulse never force-quits an app.
- **Startup & Agents** manages user Login Items and LaunchAgents with local backups. macOS may request permission to control System Events.

## Privacy

Boost Advisor runs locally by default. It works without a key and falls back to local scoring if a provider fails. In **Settings**, you can opt into an OpenAI-compatible Structured Outputs endpoint. A live remote check sends your scenario or custom text and eligible app names, indices, CPU usage and resident memory to that provider. The API key goes in the authorization header. Provider settings and the key stay in memory for the session.

The provider can only rank supplied apps. MacPulse rechecks protected processes and the Gaming Mode allowlist before showing suggestions or requesting a quit. Quitting requires confirmation. Startup backups and Gaming Mode sessions stay on your Mac.

## Build and run

Use a Swift 6 toolchain with the macOS SDK. From the repository root, run

```sh
swift build
swift test
swift run MacPulse
```

If standalone Apple Command Line Tools cannot find the Swift Testing module, use their bundled framework instead

```sh
dev="$(xcode-select -p)/Library/Developer"
swift test --enable-swift-testing --disable-xctest \
  -Xswiftc "-F$dev/Frameworks" \
  -Xlinker -rpath -Xlinker "$dev/Frameworks" \
  -Xlinker -rpath -Xlinker "$dev/usr/lib"
```

## Package for macOS

```sh
scripts/package_app.sh
open dist/MacPulse.app
```

The script creates a host-architecture release bundle, verifies its ad-hoc signature and checks that App Sandbox is off. Rebuilding replaces the generated app. The local signature is intended for testing on the build Mac.

For direct distribution, follow the commands printed by the script. Use a [Developer ID Application certificate](https://developer.apple.com/help/account/certificates/create-developer-id-certificates/) issued through the G2 intermediate, a secure timestamp and [Hardened Runtime](https://developer.apple.com/documentation/security/hardened-runtime). The included entitlements file permits Apple Events automation while leaving App Sandbox off.

With full Xcode selected, [submit the signed ZIP with notarytool](https://developer.apple.com/documentation/security/customizing-the-notarization-workflow), wait for acceptance, staple and validate the app, then distribute the freshly zipped stapled copy. The packaging script never uploads your build.

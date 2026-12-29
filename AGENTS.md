# MacPulse — Project Rules

- Stack: Native Swift 6 + SwiftUI, macOS 14+ target (unsandboxed local app; App Sandbox must be OFF).
- Design: Calm, PC Manager-style sidebar layout with Activity Monitor technical depth. Use tabular monospace digits (`monospacedDigit()`), light/dark adaptive native materials, and keep idle RAM < 40 MB.
- Safety: Never allow termination of protected macOS processes (`WindowServer`, `Finder`, `Dock`, `loginwindow`, `kernel_task`, `coreaudiod`). Always try graceful `terminate()` before `forceTerminate()`.
- AI Backend: Default to on-device/offline heuristic fallback so every button works without an API key; support optional OpenAI-compatible Structured Outputs.
- Verification: After edits, run `swift build` (or `xcodebuild` if `.xcodeproj` exists) and report any remaining compiler warnings.
- Workflow: Proceed through authorized edits and build verification without pausing for confirmation; only ask if a change materially alters scope or is destructive.

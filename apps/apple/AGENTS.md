# Apple client

Root AGENTS.md applies. Read README.md and ARCHITECTURE.md before changing this app.

- Use the Rust application commands through CoreClient. Do not add a Swift API client or duplicate cache, continuation or history rules.
- Keep the C declarations in crates/anibel-core/include. Update the shared command fixture and all bindings together for wire changes.
- Run blocking ABI work outside MainActor. Preserve cancellation reservations, buffer ownership and ordered shutdown.
- One PlayerSession owns AVPlayer, subtitle rendering, observers and ordered core reports. Keep it alive across SwiftUI view updates.
- Keep iOS, tvOS and macOS builds working. Guard unavailable platform APIs in the native view/OS adapters.
- Credentials belong in Keychain. Do not print request bodies, tokens or signed media URLs.
- Use default Derived Data and the existing workspace target directory. Downloaded frameworks and packages belong in ignored artifacts/apple.
- Use local fixtures for automated playback/UI tests. Build success does not establish device behavior.
- Run the native tests and relevant platform builds after code changes. Use scripts/apple.sh for repeatable setup, builds and local packages.

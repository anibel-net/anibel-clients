# Architecture

Rust owns shared application policy. Windows, Android, Apple and Linux clients own native presentation and OS integration.

## Dependencies

```text
Windows / Android / Apple / Linux -> anibel-core (application + protocol + ABI)
                                 -> anibel-api -> anibel-domain
                                 -> anibel-player -> anibel-domain
```

Shared Rust packages are in `crates/`. The Linux Rust host is in `apps/linux` and calls the same async application request method used by the C ABI. `anibel-core` exports `anibel_core` through C ABI and JNI. Its package name, ABI and data directory do not depend on the source folder name. `anibel-player` resolves sources; native engines play them.

## Owners

| Owner | Responsibility |
|---|---|
| Rust Application | Commands, session revision, cache rules and shared feature coordination |
| Rust protocol | Command identity, read/write classification, cache and cancellation policy |
| Rust Downloads | One queue owner; durable records, cancellation, execution permission and cleanup |
| Rust Playback | Resume/history and ordered playback reports |
| C ABI / JNI | Handle lifetime, request reservation, cancellation and buffer ownership |
| Windows App / OpenMediaWorkspace | Services, shutdown and open media windows |
| Windows PlayerController / WindowsMediaEngine | Core playback session / native playback timeline |
| Android Application | Process-lifetime core and platform services |
| AndroidPlaybackSession | One native player, subtitle renderer and ordered core session |
| Android DownloadService | Background execution permission; resume and drain Rust workers |
| Apple AppModel | Core startup, Keychain access and one active playback session |
| Apple PlayerSession | AVPlayer, audio, styled subtitles and ordered playback reports |
| Linux App / CoreClient | GTK navigation, session snapshots, protected credentials, runtime and request drain |
| Linux Player | One libmpv software surface, native media clock and ordered core reports; MPRIS uses this player |
| Native feature state | Requested selections, loading/error display and navigation |

Use modules and feature folders before adding build units. Keep one mutable owner per resource. Derive display state; persist only facts needed after restart. Mutually exclusive command and job states use enums. Shared behavior belongs in Rust; focus, layout, media surfaces and system lifecycle stay native.

The gate around cached reads and mutations prevents stale requests from restoring invalidated state. Non-cached read commands use the read gate. Explicit reload keeps the write gate. Cancellation must not drop an accepted backend mutation.

## Contracts and validation

- [Core protocol and storage](SHARED-CORE-SPEC.md)
- [Windows ownership](../apps/windows/ARCHITECTURE.md)
- [Windows release process](../apps/windows/RELEASING.md)
- [Android ownership](../apps/android/ARCHITECTURE.md)
- [Android build and device checks](../apps/android/README.md)
- [Apple build, install and checks](../apps/apple/README.md)
- [Apple design and distribution research](../apps/apple/ARCHITECTURE.md)
- [Linux architecture plan](LINUX-ARCHITECTURE-PLAN.md)
- [Linux build and local checks](../apps/linux/README.md)
- [Linux Flatpak and releases](../apps/linux/RELEASING.md)

CI checks all Rust packages, Windows native playback and release update packages, Android build, lint, JVM contracts and local emulator playback. The Apple workflow runs Mac tests, builds iOS and tvOS simulator apps and verifies the device IPAs and universal Mac packages. [Installation instructions](../apps/apple/INSTALL.md) are included in each download. Device tests are separate from assembly and package validation. Windows 10 runtime support needs device validation.

Historical designs and completed feedback are available in Git history. They are not a second source of current implementation rules.

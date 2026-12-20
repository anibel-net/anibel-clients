# Apple client plan

Status: design baseline and distribution research, checked on 2026-10-18.
The first SwiftUI client, shared Rust binding, native player, subtitle renderer
and local build/package scripts are implemented. See [README.md](README.md) for
current features, setup and checks. Sections below also describe later work;
they do not imply feature parity or a published release.

The subtitle libraries use five checksum-verified local XCFrameworks instead of
a Swift package checkout. This adds an explicit setup step and avoids a second
package cache. The initial C binding uses one serial worker for simple lifetime
and shutdown ordering; independent native calls run in sequence. Rust's internal
workers remain separate. Mac updates are still manual. No release is published.

## Decision

Use `apps/apple` for one Swift project for iPhone, Apple TV and Mac.
Use native SwiftUI views and the existing Rust application core.
Start with one Xcode project, one multiplatform app target and one shared scheme.
Xcode supports iOS, macOS and tvOS in one app target. Each platform still needs
its own build. [Apple: multiplatform apps](https://developer.apple.com/documentation/xcode/configuring-a-multiplatform-app-target)

Use these distribution paths without a paid Apple Developer Program membership:

| Platform | First install | Update |
|---|---|---|
| Mac | Download a DMG from GitHub Releases and copy the app to Applications | Replace the app with the next release |
| iPhone | Build and run in Xcode with the user's free Personal Team | Build, sign and install again with the same team and bundle ID |
| Apple TV | Pair with Xcode, then build and run with the user's free Personal Team | Build, sign and install again over the local network |
| iPhone or Apple TV, optional | Download a platform-specific IPA and sign it with a supported install tool | Install the newer IPA with that tool; renew signing before expiry |

The device signing limits and install steps are below. A local development
profile works on the connected iPhone. The free Personal Team and third-party
IPA paths still need separate checks.

## What “without signing” permits

There are three different signatures to consider:

| Type | Account needed | Purpose |
|---|---|---|
| Mac ad hoc code signature | None | Makes the executable valid for local execution; does not identify the publisher |
| iOS or tvOS development signature and profile | A free Apple Account can provide a Personal Team | Permits an app to run on the user's device for a limited time |
| Sparkle update archive signature | No Apple account; we manage an Ed25519 key | Lets an installed Mac app check that an update came from us |

Apple silicon requires signed native code. An ad hoc signature meets that code
requirement, but does not pass Gatekeeper as an identified developer. It is
different from Apple's paid ad hoc *distribution* method for registered devices.
[Apple: code signing on Apple silicon](https://developer.apple.com/documentation/macos-release-notes/macos-big-sur-11_0_1-universal-apps-release-notes)

An unsigned IPA cannot run on a normal iPhone or Apple TV. The user or an install
tool must add a valid signature and provisioning profile. Packaging the app as
an IPA does not remove this requirement.
[Apple: device distribution](https://developer.apple.com/documentation/xcode/distributing-your-app-to-registered-devices)

If the requirement is **no Apple Account at all**, support is limited to the Mac
app and simulators. The proposed device path assumes each user can sign in to a
free Apple Account in Xcode.
[Apple: developer accounts](https://developer.apple.com/help/account/basics/about-your-developer-account)

## Current repository facts

- [The shared core spec](../../docs/SHARED-CORE-SPEC.md) requires native clients to
  use the Rust application commands. Swift now uses the same protocol.
- [The C interface](../../crates/anibel-core/src/ffi.rs) has seven functions for
  startup, request reservation, cancellation, calls, events, buffer release and shutdown.
- Protocol version 2 already covers accounts, catalog, search, playback, reader
  and downloads. A new Swift GraphQL client is not needed.
- [The core package](../../crates/anibel-core/Cargo.toml) currently emits `cdylib`
  and `rlib`. The Apple build script requests a static archive with `cargo rustc`.
- Core, API and player packages use `native-tls` on all non-Android targets.
  Apple builds must check the locked TLS dependencies on each destination.
- [Download startup and format rules](../../crates/anibel-core/src/application/downloads/mod.rs)
  suspend workers at iOS startup, exclude MKV on iOS and disable downloads on tvOS.
- [MKV downloads](../../crates/anibel-core/src/application/mkv.rs) run FFmpeg and
  ffprobe as separate programs. The first Apple client must not depend on them.
- [Playback inputs](../../crates/anibel-player/src/player.rs) include HLS, DASH,
  external embeds, ASS subtitles and font files. Native video support alone does
  not establish full playback support.
- The Apple CI job checks Rust, native Mac tests and unsigned platform builds.
  It does not publish releases. Its first remote run has not been checked.

## Project layout

Current source layout:

```text
apps/apple/
  Anibel.xcodeproj/          shared app scheme and test schemes
  Config/                   common settings, version, platform entitlements
  Sources/
    App/                    app startup and platform navigation
    Core/                   typed Swift binding and request lifetime
    Features/               catalog, search, details, account, player, reader
    Platform/               credentials and system adapters
    UI/                     shared controls and Belarusian strings
    Notices/                bundled dependency licenses
    Assets.xcassets/        app icon
  Tests/                    binding and feature tests
  UITests/                  platform navigation and playback checks
  ARCHITECTURE.md
```

Keep one canonical C header with `anibel-core`. Import it through a Clang module.
Do not maintain separate copies of the ABI declarations in each Apple target.
Do not add a new Rust crate, a Swift package or a binding framework for seven C
functions. Use the current protocol and typed Swift `Codable` models.

Use Swift 6. Minimum systems are iOS 17, tvOS 17 and macOS 14. These
versions permit shared Observation-based UI state. Runtime checks so far use
current systems; deployment targets do not establish checks on the oldest OS.

Build a native macOS app. Keep platform checks at app composition, layout and
OS adapters. Shared feature code must not become a list of platform branches.
Use separate platform files when controls differ. Add separate app targets in
the same project only if build settings or resources require them.

Keep signing settings specific to the destination. Local device builds use the
user's team. Mac release builds use ad hoc signing without a team. CI device
builds disable signing. Do not disable signing for the whole app target.

Do not add widgets, a TV Top Shelf extension, App Groups, CloudKit or push
notifications for the first version. They are not required for the requested app.

## Native screen structure

Android's `HomeScreen`, `SectionedUpdates`, `TitleCards` and `DetailAbout` are the
reference for content and navigation. The Apple TV app images supplied by the
user guide artwork, spacing and horizontal browsing. Use native Apple tabs,
sidebars, scroll behavior, buttons and focus.

- Home uses the real `slider` feed, with paging dots and internal title links.
  Wide artwork fills the feature area, with a fade behind the title and action.
- Five horizontal update rows use the same SUB, DUB, CINEMA, MANGA and GAMES feeds
  as Android. They show six cards each. A section heading opens the full paged
  grid. This bounds Home requests; Android's continuous row paging is not copied.
- Cards share one view across rows and grids. They keep poster shape, version
  badges, title, metadata and episode/chapter information. Images are constrained
  to their allocated bounds so source image dimensions cannot change poster size.
  Metadata labels include the Android Belarusian names and aliases.
- Details use large artwork, a main content action, horizontal episode cards,
  related rows, translation credits and an information sheet. The fetched title
  owns its media ID; a feature link needs only type and slug. Visible episode
  cards read the video record UUID from the episode URL, then use the existing
  `videoInfo` command for screenshots and duration. Image paths resolve against
  the returned host. Only preview fields are kept in the native view state.
- Search uses real genre filters and artwork from the trending feed. A tile
  opens the shared filtered catalog. Missing artwork uses a native placeholder.
- Catalog types use segmented tabs. A native filter sheet exposes format, year,
  genre, studio, language, status, country and translation staff. Choices use the
  existing `filters` response, with the same type-specific controls as Android.
  `mediaList` receives the selected values; years stay integers, status is a
  string, and country is a single-item array as required by the Rust mapper.
  Changing type keeps genres and clears other selections. The account avatar opens a native menu;
  account settings use rounded groups. Unsupported Apple services from the
  reference images are not added as inactive controls.
- All iPhone page titles use the inline style. Sheet content uses the native
  [soft scroll edge effect](https://developer.apple.com/documentation/swiftui/scrolledgeeffectstyle)
  on OS 26 and later; older supported systems keep their default effect.
- Catalog, library and search remain separate native destinations. Apple views
  call the existing Rust commands for every content and account operation.
- Title status choices come from `mediaKind`, including watching/watched,
  reading/read and playing/played. `setMark` owns status changes. Guests open
  account settings to sign in. Progress indicators occupy the active control's
  existing bounds or an overlay; they do not add rows during an action.
- Manga opens in the navigation stack with a Back button and chapter navigation.
  The iPhone reader hides the tab bar. Information and account controls remain sheets.
- The iPhone video, background and tap target fill the screen. SwiftUI keeps
  interactive controls inside the safe area. In landscape, the title moves to
  the top row and the information button uses an icon to leave space for seeking.
- Apple TV uses the full screen AVKit player. The remote controls playback and
  opens a single-selection ASS subtitle menu in the transport bar.

### Native image cache

Xcode 27 is required to compile the current image view. On OS 27 and later,
[`AsyncImage`](https://developer.apple.com/documentation/swiftui/asyncimage) uses
one native `URLSession` through
[`asyncImageURLSession`](https://developer.apple.com/documentation/swiftui/view/asyncimageurlsession(_:)).
Its `URLCache` has 16 MiB of memory and 64 MiB of disk capacity. Requests prefer
cached data and load missing data. The system owns disk storage and removal.
An image replaced at the same URL can remain unchanged until the user clears the
cache or the system removes it. Account Settings clears both the core API cache
and this image cache. Older supported OSs retain standard `AsyncImage` behavior.
There is no external image dependency or separate native image file store.

## Ownership and state

```mermaid
flowchart TD
    UI[SwiftUI screens] --> Binding[Typed Swift core binding]
    Binding --> ABI[C interface]
    ABI --> Core[Rust Application]
    Core --> API[GraphQL and cache]
    Core --> Sources[Media sources and shared playback rules]
    Core --> Storage[History and download storage]
    UI --> Player[Native Apple player and subtitle renderer]
    Player --> Binding
```

| Owner | Responsibility |
|---|---|
| Rust Application | Account state, requests, cache, content choices, downloads, resume and history |
| Swift core client | One handle per data directory, typed calls, cancellation, buffer ownership and shutdown |
| Swift feature model, on `MainActor` | Navigation, user input, focus, loading state and visible results |
| Native playback session | One player, its observers, audio session, subtitle renderer and ordered core reports |
| Platform adapters | Keychain, private paths, file access, app lifecycle and Mac update UI |

Do not copy business rules from the Windows or Android UI into Swift. Derive
display values from core results. Keep separate stored values only when they
represent user input or native UI state.

The binding must follow the existing ABI contract:

1. Open the core and require protocol version 2. Restore credentials before
   feature requests start.
2. Reserve each request ID before scheduling its blocking call. Use checked
   `Int64` arithmetic. Do not wrap IDs or reuse an active ID.
3. Run blocking C calls on a bounded worker queue, outside `MainActor` and the
   Swift cooperative task executor. An actor can coordinate lifetime; it must
   not execute the blocking call on its executor.
4. On task cancellation, call `anibel_core_cancel`. Still execute every reserved
   call so Rust can release its reservation. Do not retry mutations automatically.
5. Copy each returned C buffer, then free it exactly once, including error paths.
6. Use an enum for open, closing and closed lifetime. Reject new work during
   close, drain calls and release the handle once.

Use one shared snapshot observer when screens need session or download state.
Poll only while needed. Prevent an old screen response from replacing a newer
selection. Use enums for mutually exclusive request states instead of separate
loading, success and failure flags.

Keep existing Rust bounds. Check integer conversions, finite playback times,
image sizes and file lengths before native allocation or arithmetic. Any wire
change must update the shared spec, existing client bindings and contract tests.

## Rust build and link plan

Build `anibel-core` as a static archive for the selected destination. Cargo's
`rustc --crate-type staticlib` option can override the output type without
changing the library types used by Windows and Android.
[Cargo: rustc command](https://doc.rust-lang.org/cargo/commands/cargo-rustc.html)

| Destination | Rust target | Xcode SDK |
|---|---|---|
| Mac, Apple silicon | `aarch64-apple-darwin` | `macosx` |
| Mac, Intel | `x86_64-apple-darwin` | `macosx` |
| iPhone | `aarch64-apple-ios` | `iphoneos` |
| iPhone simulator, Apple silicon | `aarch64-apple-ios-sim` | `iphonesimulator` |
| Apple TV | `aarch64-apple-tvos` | `appletvos` |
| Apple TV simulator, Apple silicon | `aarch64-apple-tvos-sim` | `appletvsimulator` |

The repository's Rust 1.95.0 supports both ARM64 tvOS targets at Tier 2, with
standard libraries supplied through rustup. Its Intel tvOS simulator target is
Tier 3. Use Apple silicon for the initial simulator checks; nightly Rust is not
required by the ARM64 tvOS target itself.
[Rust 1.95.0: tvOS support](https://github.com/rust-lang/rust/blob/1.95.0/src/doc/rustc/src/platform-support/apple-tvos.md)

Keep `Cargo.lock` and `rust-toolchain.toml` as the Rust build inputs. Pass the
correct `SDKROOT` and deployment target for each build. Check the locked TLS
backend before changing it. If it fails on iOS or tvOS, evaluate the existing
Rustls path across all three HTTP-using crates; do not add OpenSSL to the app
without a demonstrated need.

For local Xcode runs, build only the active platform and architecture. Import
the static library through the C module. A future prebuilt core SDK can use an
XCFramework with separate platform and simulator entries. Merge only the two
Mac architectures into one universal Mac library. Device and simulator ARM64
libraries are different and must stay separate.
[Apple: binary framework bundles](https://developer.apple.com/documentation/xcode/creating-a-multi-platform-binary-framework-bundle)

Use Xcode build dependencies with declared inputs and outputs. A clean checkout
must build in Xcode after the stated tool setup. A UI source edit must not force
every Rust architecture to rebuild. Keep native system library links explicit.
Do not commit the static archives, XCFramework or app binaries.

## Playback and platform limits

Use AVFoundation with `AVPlayerViewController` on iOS/tvOS and `AVPlayerView` on
Mac. iPhone uses the requested full screen SwiftUI controls and disables the
AVKit controls, so only one control layer is active. TV and Mac retain AVKit
controls. Apple supports file playback and HLS through AVPlayer.
Request HLS from the current core with `preferDash: false`.
[Apple: AVPlayer](https://developer.apple.com/documentation/avfoundation/avplayer)

`AppModel` allows one player to open at a time. `PlayerSession` keeps the same
player during view updates and seeks. It closes the old session before another
can start. libass draws subtitles in the video area beneath the controls.
Changing tracks also refreshes the current frame while paused.

On iOS, [AVRoutePickerView](https://developer.apple.com/documentation/avkit/avroutepickerview)
prioritizes video devices. The app keeps the controls visible while the picker
is open. The audio session and Info.plist use the
[long-form video policy](https://developer.apple.com/documentation/avfaudio/avaudiosession/routesharingpolicy-swift.enum/longformvideo).
The iOS target enables [background media playback](https://developer.apple.com/documentation/avfoundation/configuring-your-app-for-media-playback).
The ASS overlay stays local during AirPlay. The iPhone subtitle menu explains
this limit when external playback is active. Picture in Picture is disabled.

Report unsupported codecs or sources clearly. A Windows software decode path
does not prove Apple support. TV also cannot reuse a web player: web views are
not supported on tvOS. External embed sources need an unavailable-source state
there. Mac and iPhone may use WebKit later, after a separate playback test.
[Apple: web views](https://developer.apple.com/design/human-interface-guidelines/web-views)

TV navigation needs focus, remote Back, Play/Pause and text-entry checks.
iPhone needs touch, rotation and audio interruption checks. Mac needs keyboard
commands, windows and file panels. Share content and commands; adapt controls
to each device. Reader and download UI can follow after the first playback path.

## Storage, credentials and execution time

| Platform | Core data path | Initial media download policy |
|---|---|---|
| Mac | Foundation Application Support directory, below `Anibel` | Foreground/app-lifetime source downloads after playback validation |
| iPhone | Private Application Support directory | Foreground source downloads only, added after lifecycle checks |
| Apple TV | Private Caches directory | Streaming only; no durable offline library |

Get paths from Foundation. Never write into the app bundle or installation
directory. Keep rebuildable media out of device backups. A picked export folder
needs native permission for the full Rust export operation.

tvOS can remove downloaded cache data when storage is low. Its documented local
storage model differs from iOS and Mac. Do not put a Rust file library into a
supposed permanent Documents directory. The Apple archive is useful for this
storage rule; its old numeric package limits are not build requirements here.
[Apple: tvOS local storage](https://developer.apple.com/library/archive/documentation/General/Conceptual/AppleTV_PG/)

TV startup must tolerate missing cache files and assets. Local resume and search
history can be lost after cache removal. Use available account data from the
backend; do not add a new sync service or copy core history into preferences.
Test complete and partial cache removal before calling this path ready.

Store account credentials in Keychain. Do not store tokens in preferences, core
JSON files, logs or release assets. Test Keychain access in the actual free-team
device builds and ad hoc Mac builds. Also test it after an app update. If access
fails, request login again; do not fall back to an unprotected token file.

Rust derives download permissions from the build target. iOS starts with
execution suspended and accepts source video only. tvOS disables downloads.
The same rules apply to new jobs, retries and restored work.

When iPhone execution time ends, stop new transfers and call `downloadsSuspend`
within the available background time. Await cleanup while the OS permits it.
On return, resume only when execution is allowed. Rust's current workers cannot
continue after app suspension. Background URLSession transfers would need a
shared-core design change; do not add a second Swift download queue.
Keep the desktop behavior unchanged.

## Device setup and updates

### Free Personal Team limits

Apple currently lists these limits for a free Personal Team:

- Up to 10 App IDs, which expire after seven days.
- Up to three registered devices, which expire after seven days.
- Up to three installed apps per device.
- Provisioning profiles expire seven days after issue. Rebuild and reinstall
  after expiry. The app cannot renew its own profile.

These are account limits, not limits we control. Avoid extra app extensions and
keep the chosen bundle ID stable.
[Apple: Personal Team limits](https://developer.apple.com/help/account/basics/about-your-developer-account)

Apple DTS has confirmed free-account provisioning for Apple TV. That is older
guidance; successful signing, install and renewal on a current Apple TV remain
required implementation checks.
[Apple DTS: free Apple TV setup](https://developer.apple.com/forums/thread/71283)

### Xcode path: required first

1. Install full Xcode and the required SDK. Set up Rust 1.95.0 and only the Rust
   targets needed for the chosen device. Use an Xcode version that supports its OS.
2. Sign in to the user's Apple Account in Xcode. Select the Personal Team and
   automatic signing. Keep team settings in an ignored local configuration file.
3. Set a unique local bundle ID, such as `net.anibel.local.USERNAME`. Keep the
   same ID and team for later updates. Public Mac builds use a fixed project ID.
4. On iPhone, connect and trust the Mac. Enable Developer Mode when Xcode requests
   it. Restart and confirm on the phone.
5. On Apple TV, open Settings > Remotes and Devices > Remote App and Devices.
   Pair with Xcode on the same local network. Current Xcode calls its device UI
   Device Hub; older versions use Devices and Simulators.
6. Select the device and Run. Repeat signing and install before the profile
   expires. Install over the existing app; do not delete it to update.

tvOS has no iPhone-style Developer Mode switch. Pairing makes its Developer
settings available. Device setup can require network discovery and IPv6.
[Apple: Developer Mode](https://developer.apple.com/documentation/xcode/enabling-developer-mode-on-a-device),
[Apple: device pairing](https://developer.apple.com/documentation/xcode/pairing-your-devices-with-your-mac)

Keeping the team and ID permits an in-place update; changing them can produce
a different app or lose access to stored credentials. Deleting the app removes
its private files. Test data retention across renewal and version updates.

### Script path: after Xcode setup works

Add one `scripts/apple.sh` entry point for build, install and package operations.
It must check tools and targets before work. It must not collect Apple passwords
or install new SDKs as a hidden build step. Use the account already set up in Xcode.

Planned device build commands, after the project exists:

```sh
xcodebuild -project apps/apple/Anibel.xcodeproj -scheme Anibel \
  -configuration Debug -destination 'id=DEVICE_ID' \
  DEVELOPMENT_TEAM=PERSONAL_TEAM_ID \
  PRODUCT_BUNDLE_IDENTIFIER=net.anibel.local.USERNAME \
  -allowProvisioningUpdates build

xcrun devicectl device install app --device DEVICE_ID '/path/to/Anibel.app'
```

Read the product path from Xcode build settings. Use default Derived Data;
do not pass a new `-derivedDataPath` for each run. Installing a locally signed
`.app` does not require an IPA export. Check command-line provisioning and
`devicectl` on both real device types; retain the Xcode Run path if either fails.

A scheduled Mac task could repeat signing before expiry when the device is
reachable. It is optional automation, not a reliable device update service.
An expired app cannot run its own update screen.

### Optional IPA path

CI can build an unsigned device app and package it as `Payload/Anibel.app` in an
IPA. Make separate iOS and tvOS files. A simulator app is not a device IPA.
Do not rely on Xcode distribution export working with a Personal Team.

Sideloadly advertises free-account signing, Apple TV support and automatic
refresh. AltStore Classic is another iPhone option. These tools require their
own setup and use the user's signing identity. Their refresh paths do not remove
Apple's expiry rules. AltStore also uses part of the free account's app allowance.
[Sideloadly: supported install paths](https://sideloadly.io/),
[AltStore Classic: setup and use](https://faq.altstore.io/altstore-classic/your-altstore)

Treat these tools as optional, user-managed dependencies. Before offering an
IPA as supported, test signing, first launch, update, credential retention and
refresh with the named tool on each advertised device. Do not ship personal
profiles, certificates, passwords or a promise of an install with one tap.

## Mac distribution and updates

Build a native app with an ad hoc signature. Package it in a DMG with an
Applications link. A ZIP is also useful for scripts. No Developer ID certificate
or notarization is part of this plan.

On a downloaded build, Gatekeeper can block the first launch. After an attempted
launch, the user may need System Settings > Privacy & Security > Open Anyway.
Managed Mac policy can prevent this override. Test the actual browser-downloaded
DMG on another Mac; a local Xcode launch does not test this path. Do not disable
Gatekeeper or remove quarantine across the system in the install script.
[Apple: opening downloaded apps](https://support.apple.com/en-us/102445)

Start with manual replacement updates. Show the version and a release-page link
in Settings. Close playback and the core before replacing the app. Keep all user
data outside the app. Ad hoc signing does not establish a stable publisher
identity, so credential access after replacement is an explicit test.

For later in-app updates, use Sparkle 2 instead of a custom installer. Sparkle
supports DMG and ZIP updates and independent EdDSA signatures. It recommends
Developer ID and notarization, but also documents ad hoc builds. Test its helper
signatures, library validation and any App Sandbox settings in our exact package.
It must not become an iOS/tvOS dependency.
[Sparkle: setup and signatures](https://sparkle-project.org/documentation/)

Sparkle needs a stable HTTPS appcast, an embedded public key and a protected
private signing key. GitHub release assets can hold the packages; a static host
can hold the feed. This key has no Apple membership cost. Without Developer ID,
loss of that key can require users to install a new app manually. Keep a secure
backup. An automatic updater must verify signatures; a SHA-256 file on the same
download page is only a file-integrity check.

## Release and CI plan

Use a new Apple tag family, proposed as `apple-vX.Y.Z` and
`apple-vX.Y.Z-beta.N`. Keep one Apple version file for `MARKETING_VERSION` and
`CURRENT_PROJECT_VERSION`; a release tag supplies checked overrides. Use an
increasing build number and never replace a published version's files.

Proposed assets:

```text
Anibel-VERSION-macOS-universal.dmg
Anibel-VERSION-macOS-universal.zip
Anibel-VERSION-iOS-unsigned.ipa       optional, after install-tool checks
Anibel-VERSION-tvOS-unsigned.ipa      optional, after install-tool checks
SHA256SUMS
third-party-notices.txt
```

The universal Mac app includes ARM64 and Intel code. Publish Intel support only
after a runtime check; an Intel slice compiled on Apple silicon is not that check.
Keep source revisions and build tool versions with release records. Keep debug
symbols as bounded release support artifacts, outside Git source history.

Add an Apple workflow on macOS. Build Rust and Swift from the same commit.
PR checks need no Apple login: run Mac and simulator tests, then compile unsigned
iPhone and Apple TV device builds. A release job packages checked outputs into a
draft. Publishing, pushing and tagging still require user instructions.

Use public release assets for anonymous downloads. If source is private, use a
separate public release repository, as the current clients permit. Keep release
credentials in CI only. Never put a GitHub token into the app. Release notes
remain Belarusian only. Preserve all bundled dependency notices.

Use one reusable Rust target directory and default Xcode Derived Data. Build only
needed architectures in local work. Remove temporary DMG folders, mounted images
and intermediate package copies on success and failure. Keep CI caches and
artifacts bounded; do not copy build caches into the repository or release files.

## Options outside the current account choice

| Option | Why it is not the default |
|---|---|
| App Store or TestFlight | Requires Apple Developer Program membership and Apple's distribution process |
| Developer ID and notarized Mac DMG | Gives a better first launch, but requires program membership |
| Apple's ad hoc device distribution | Uses account-managed distribution signing and registered device profiles |
| Enterprise or MDM distribution | Does not provide a public, unsigned consumer install path |
| EU Web Distribution or alternative marketplaces | Requires Apple program participation, signing/notarization and regional eligibility |
| Own Homebrew tap for Mac | Can simplify install/update commands later; official cask submissions require Gatekeeper support |

[Apple: account options](https://developer.apple.com/help/account/basics/about-your-developer-account),
[Apple: device distribution](https://developer.apple.com/documentation/xcode/distributing-your-app-to-registered-devices),
[Apple: EU Web Distribution](https://developer.apple.com/support/web-distribution-eu/),
[Apple: EU marketplaces](https://developer.apple.com/support/alternative-app-marketplace-in-the-eu/),
[Homebrew: cask requirements](https://docs.brew.sh/Cask-Cookbook#cask-artifact-trust-and-sandboxing)

## Chosen trade-offs

| Choice | Benefit | Cost or limit |
|---|---|---|
| One project and app target | Shared settings and source | Platform resources and conditional links need care |
| iOS 17 / tvOS 17 / macOS 14 baseline | One modern SwiftUI state model | Older systems are excluded |
| Native Mac app | Mac windows, menus and system controls | Some views need Mac-specific code |
| Existing C/JSON interface | Reuses current tested application behavior | Swift DTOs and ABI lifetime need contract tests |
| AVPlayer with ASS support checked early | Native playback and controls | Extra subtitle work; some sources and output modes may stay unavailable |
| Source/Xcode device installs first | No paid distribution account or shared credentials | Each user needs a Mac, setup and regular signing renewal |
| Optional unsigned IPA files | Users can choose another signing tool | Adds external tools and a separate device test path |
| Mac ad hoc signing | No paid account | Gatekeeper prompts and credential access need testing |
| Manual Mac updates first | No update key or installer dependency for the first release | Users replace the app themselves |
| Sparkle later | Established update installation and signature checks | Private-key backup, feed hosting and helper checks are required |
| Universal Mac release | One download for Apple silicon and Intel | Larger package and an extra runtime test |
| TV streaming only | Fits removable local storage | No durable offline library; local history can be lost |
| iPhone foreground downloads first | Retains one Rust queue owner | Transfers pause when app execution time ends |

## Implementation order and required evidence

1. **Prove the build and install path.** Add the smallest project and static-core
   bridge. Build all six Rust destinations. Run a local core fixture on Mac and
   both simulators. Install on a real iPhone and Apple TV with a free Personal
   Team. Confirm command-line install and profile renewal before larger UI work.
2. **Prove playback.** Use local HLS/file, audio, ASS and font fixtures. Check
   frames, seek, track choice, subtitle timing, close reports and app suspension.
   Test on all three device types. Record unsupported formats and output modes.
3. **Build the app.** Add catalog, search, details and account screens. Then add
   reader and supported downloads. Reuse Rust commands and apply each native
   input model. Test credential errors and TV cache removal.
4. **Prove packaging and updates.** Open a downloaded DMG on a second Mac. Replace
   an older build and check settings, data and Keychain. Test separate iOS/tvOS
   IPA install paths before advertising them. Add Sparkle after the Mac package
   and update key policy are ready.

For Rust changes, run `cargo fmt --check`, workspace Clippy with warnings denied,
and workspace tests. For ABI changes, run existing Windows/Android contract
checks as well as Swift binding tests. Add platform UI tests for focus, native
playback and lifecycle. Use local fixtures; live account tests require an explicit
request and must not change production data.

## Playback checks, 2026-12-20

Xcode 27.3 built the universal Mac app and unsigned iOS and tvOS device apps.
Nine Mac tests passed with local fixtures. The iPhone 13 mini and 15 Pro Max
simulators passed the player checks in portrait and both landscape directions.
The Apple TV 4K simulator passed the remote navigation, full screen playback,
subtitle menu and Back checks. These checks cover the AirPlay button only.
Playback on a physical receiver still needs a device test.

## Earlier checks, 2026-10-18

- Rust formatting, workspace Clippy with warnings denied, and workspace tests pass.
- Eight native Mac tests pass, including player API preview images, cache reuse,
  filter results, setting/clearing title status, decoded media frames and styled
  ASS subtitle pixels. The latest iOS simulator flow passes on a standard iPhone
  in dark mode. It covers the landscape player, full screen manga reader and
  chapter navigation, catalog tabs and filters, title information, episode
  previews/duration, genre browsing, search and guest account settings. Mixed
  image sizes were checked in the catalog and Home screenshots. An earlier Home
  flow also passed on the Duo layout. Tests use local fixtures.
- The app builds for Apple silicon and Intel Mac, iPhone, iOS simulator, Apple TV
  and Apple TV simulator. Local Xcode is 27.1. Runtime checks use current OSs.
- Version 0.1.0 (build 4) was installed and opened on the connected iPhone 15 Pro Max.
  The Home screen was checked with real featured content and posters. Catalog
  type tabs and the inline title were checked on build 3. The updated player,
  reader, catalog/filter, title, Search and Account layouts were checked in the
  simulator. Build 4 title artwork, translated genre labels and the status
  control were also checked on the iPhone. Native tests check title status against a local backend; production
  account status was not changed during checks. Installation
  uses an existing local development identity and profile; a new free Personal
  Team was not tested.
- Local packaging produces a universal Mac DMG/ZIP and separate unsigned device
  IPAs. No release was uploaded or published.

Physical Apple TV, Intel runtime behavior, live source playback on iPhone,
free-team profile renewal, third-party IPA signing and replacing a downloaded
Mac app remain unchecked. Background downloads and automatic updates remain
later work. The current app does not claim those paths work from compilation.

# Apple client

One SwiftUI app target supports iOS 17+, tvOS 17+ and macOS 14+.
Rust protocol 2 owns catalog, search, account state, media choices and history.

## Current features

- A featured Home carousel, separate update rows, paged catalogs and search history.
- Title artwork, episode cards with player API images/duration, related titles,
  translation credits, sharing and a full information sheet.
- Genre tiles in Search, catalog type tabs and searchable catalog filters.
- Account settings, episode versions, favorites and title progress status.
- AVPlayer playback with styled ASS subtitles and supplied fonts through libass.
- Full screen video on iPhone. Seek, speed, audio, volume, subtitle and AirPlay
  controls stay inside the safe area in portrait and landscape.
- Native Apple TV playback with remote controls and a subtitle menu.
- Core resume/history reports and a full screen manga reader with chapter navigation.
- Fixed poster bounds and Belarusian metadata labels that match the Android UI.
- Native iPhone tabs, Mac sidebar and Apple TV navigation.
- Keychain credentials and system/light/dark appearance.

This is the first Apple implementation. Downloads, comments/profile editing,
ratings, web embeds, a native book reader, Picture in Picture and an automatic
updater are not yet exposed. Apple TV streams video and stores temporary data
in Caches. The OS can remove local history.

### Watch on a TV

On iPhone, tap the video to show the controls. Tap AirPlay next to the volume
slider and select a receiver. Anibel draws ASS subtitles on the phone. It does
not send this overlay with the AirPlay video.

For styled subtitles on the TV, run the native tvOS app. Open a title and
select **Працягнуць** or an episode. Use Play/Pause on the remote. When the
playback controls are visible, move up to **Субцітры** to select a track or
turn subtitles off. Press Back to close the menu, then Back to leave the player.

## Setup

Install full Xcode, accept its first-launch setup and select its command-line
tools. Xcode 27 or later is needed for the native image cache API. Install Rust with
rustup, then add the targets you need:

```sh
rustup toolchain install 1.95.0 --profile minimal --component rustfmt --component clippy
rustup target add --toolchain 1.95.0 aarch64-apple-ios aarch64-apple-ios-sim aarch64-apple-tvos aarch64-apple-tvos-sim x86_64-apple-darwin
bash scripts/apple.sh prepare
```

The last command downloads five subtitle frameworks to `artifacts/apple/subtitles`
and verifies their published SHA-256 values. It deletes download staging files.
The app uses no Swift package checkout. Source and license references are in
`Sources/Notices` and `scripts/fetch-apple-subtitles.py`.
The app icons reuse the existing Android logo. TV assets use
[Apple's layered icon and Top Shelf format](https://developer.apple.com/library/archive/documentation/Xcode/Reference/xcode_ref-Asset_Catalog_Format/BrandAssetsType.html);
they do not add a Top Shelf extension.

Open `apps/apple/Anibel.xcodeproj` and choose the `Anibel` scheme. The build phase
builds only the selected Rust architectures, then links the static archive.
Use default Xcode Derived Data. Rust outputs use the workspace `target` directory.
The Apple script disables Rust archive stripping to avoid invalid compiler
plug-ins with Rust 1.95 and current Apple link tools. Xcode owns final app stripping.

On OS 27 and later, all artwork and reader images use `AsyncImage` with one native
`URLSession` and `URLCache`, limited to 16 MiB in memory and 64 MiB on disk. Cached
images are reused until cache removal; an image replaced at the same URL can stay
unchanged until then. Account Settings > Clear Cache removes cached images and
core API responses. Older supported systems retain their system image behavior.
No external image package or separate image file store is used.

Catalog filters use the existing `filters` and `mediaList` commands. They include
format, year, genre, studio, language, status, country and translation staff when
available for the media type. Changing type keeps genre choices and clears other
filters. Title status choices come from `mediaKind`; `setMark` saves them. A guest
must sign in to set a status. Action progress stays inside controls or overlays
and does not insert rows into the page.

## Build and install

Run from any directory using the script's path:

```sh
bash scripts/apple.sh build macos
bash scripts/apple.sh build ios-sim
bash scripts/apple.sh build tvos-sim
```

To run the app on a simulator, open the project in Xcode. Choose an iPhone or
Apple TV simulator as the run destination and press Command-R. Xcode 27 opens
the simulator in [Device Hub](https://developer.apple.com/documentation/xcode/device-hub/).

For a physical device, first pair it in Xcode. For iPhone, enable Developer Mode.
For Apple TV, use Remotes and Devices > Remote App and Devices on the same network.
Select the user's Personal Team and a unique local bundle ID in Xcode, or put
these settings in ignored `apps/apple/Config/Local.xcconfig`:

```text
DEVELOPMENT_TEAM = YOUR_TEAM_ID
PRODUCT_BUNDLE_IDENTIFIER = net.anibel.local.YOUR_NAME
```

Then build and install with that local identity:

```sh
bash scripts/apple.sh install DEVICE_ID -allowProvisioningUpdates
```

No account or team ID is stored in the shared project. A free Personal Team's
device profiles expire after seven days. Rebuild and install over the app with
the same team and ID to renew it. The current local installation can also use an
existing development profile; its actual expiry comes from that profile.
Never publish an app containing a personal provisioning profile.

## Checks

Rust checks remain `cargo fmt --check`, workspace Clippy with warnings denied,
and `cargo test --workspace`.

For local playback and UI checks, prepare the fixture video and start its server
in a separate terminal:

```sh
xcrun swift scripts/create-apple-playback-fixture.swift
python3 scripts/apple-fixtures.py
```

Then run:

```sh
ANIBEL_FIXTURE_SERVER=1 TEST_RUNNER_ANIBEL_FIXTURE_SERVER=1 bash scripts/apple.sh test
xcodebuild -project apps/apple/Anibel.xcodeproj -scheme Anibel-UI \
  -destination 'platform=iOS Simulator,id=SIMULATOR_ID' ONLY_ACTIVE_ARCH=YES \
  -parallel-testing-enabled NO -collect-test-diagnostics never test
xcodebuild -project apps/apple/Anibel.xcodeproj -scheme Anibel-UI \
  -destination 'platform=tvOS Simulator,id=SIMULATOR_ID' ONLY_ACTIVE_ARCH=YES \
  -parallel-testing-enabled NO -collect-test-diagnostics never test
```

The Mac tests check the shared command list, cancelled request reservations,
request/shutdown behavior, full-width unsigned numbers, styled subtitle pixels
and frame bounds. With the fixture flag, they also check player API screenshot
URLs, image bytes, cache reuse, filter arguments/results, title status changes,
duration, duplicate opens, delayed dismissal, a decoded AVPlayer frame and
subtitle changes while paused. Without the flag, tests that need the server
are skipped.

The iPhone tests check the player in portrait and both landscape orientations,
including the AirPlay button. They also cover Home, title information, catalog
filters, reader navigation, genres, search and account settings. The Apple TV
test uses the remote to open a title, start full screen playback, pause, open
the subtitle menu and return to the title. AirPlay output needs a physical
device and receiver for verification.

The UI tests use a temporary directory and a local server. They skip Keychain
access. Only Debug builds accept the test directory. Stop the fixture server
and remove its media from `artifacts/apple/fixtures` after testing.

## Local packages

```sh
bash scripts/apple.sh package macos
bash scripts/apple.sh package ios
bash scripts/apple.sh package tvos
```

Mac packaging builds a universal app and creates a DMG and ZIP. It uses an ad hoc
signature, with no Developer ID or notarization. Gatekeeper can require an
explicit Open Anyway action on a downloaded app. Device packages are separate
unsigned IPAs; each user must sign them with a valid profile before installation.
Packaging removes personal profiles from the IPA staging copy. Outputs are in
`artifacts/apple/releases/VERSION-PLATFORM`. Each package needs a fresh output
directory. Packaging does not push, tag, upload or publish.

Updates use manual app replacement or a new local build. Keep data outside the
app bundle. Public releases must include dependency notices and the source/build
material required by bundled library licenses. Sparkle and release publication
remain future work described in [the architecture plan](ARCHITECTURE.md).

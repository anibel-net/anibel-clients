# Anibel.Net for Apple devices

[Як усталяваць Anibel.Net](INSTALL.md) · [Apple releases](https://github.com/anibel-net/anibel-clients/releases?q=apple-v) · [Test builds](https://github.com/anibel-net/anibel-clients/actions/workflows/apple.yml)

One SwiftUI app target supports iOS 17+, tvOS 17+ and macOS 14+.
The tvOS build also includes a Top Shelf extension.
Rust protocol 2 owns catalog, search, account state, media choices and history.

## Current features

- A featured Home carousel, separate update rows, continuous catalog scrolling and search history.
- Title artwork, episode previews and duration, related titles, translation
  credits and full title information. iPhone and Mac also support sharing.
- Genre tiles in Search, catalog categories and searchable catalog filters.
- Account settings, episode versions, favorites and title progress status.
- Public comments, replies and ratings. Sign in to post or rate a title from 1 to 10.
- AVPlayer playback with styled ASS subtitles and supplied fonts through libass.
- Full screen video on iPhone. Seek, speed, audio, volume, subtitle and AirPlay
  controls stay inside the safe area in portrait and landscape.
- Native Apple TV playback with remote controls, a single subtitle menu
  and a quality menu for streams with multiple choices.
- Core resume/history reports and a full screen manga reader with chapter navigation.
- Fixed poster bounds and Belarusian metadata labels that match the Android UI.
- Native iPhone tabs, Mac sidebar and Apple TV navigation.
- Keychain credentials and system/light/dark appearance.

Downloads, profile editing, other web players, a native book reader, Picture
in Picture and an automatic updater are still pending. Apple TV streams video and stores temporary data
in Caches. The OS can remove local history.

### Sharpen soft video

In build 7 or later, open the gear menu on iPhone or the quality menu on
Mac and choose **Anime4K**. On Apple TV, open the sparkles menu. Select the best
source quality first. Enhancement starts off. Try **Anime4K 2×** for line
art, **2× · Дэталі** for finer detail or **2× · Рэзкасць** for a softer
source. **Anime4K 4×** applies two 2× models in sequence. It needs the
most memory. All modes can increase battery use and accentuate artifacts.

Metal processes SDR video up to 1920 × 1080 below styled ASS subtitles.
If the device falls behind, the player tries standard 2× and then native
video. Embedded captions and AirPlay use native video. Web previews use
their own player.

### Play a series

A finished episode starts the next available episode in the same subtitle
or dub track. The player keeps its window, enhancement setting and selected
height when available. The last episode stops. Closing the player or
replaying cancels a pending change. This requires a native video source.

### Use the Mac app

Select a catalog or collection in the sidebar. Use the toolbar to search,
refresh or open filters. Click a selected filter above the grid to remove it.
Press Command-Comma for Settings. Use the account button to sign in.

A video opens in its own window. Keep browsing while it plays. Starting
another episode saves the current position and replaces the video.

| Player key | Action |
| --- | --- |
| Space | Pause or resume |
| Left or Right | Seek 10 seconds |
| Up or Down | Adjust the player volume |
| M | Mute or unmute |
| F or double-click | Enter or leave full screen |
| Escape | Leave full screen or close the player |
| Command-W | Close the active window |

Move the pointer over the player to see the timeline, playback speed,
audio, subtitles and available quality options. A Google Drive preview
uses its own web controls.

### Watch on a TV

On iPhone, tap the video to show the controls. Tap AirPlay next to the volume
slider and select a receiver. Anibel.Net draws ASS subtitles on the phone. It does
not send this overlay with the AirPlay video.

For a Google Drive episode, iPhone and Mac open Google's preview in a private
web view. You can also open the link in the browser. Apple TV shows a QR code.
Scan it with your iPhone, start the preview and use AirPlay or Screen Mirroring
if available. Access depends on the file's sharing settings and Google's player.
Anibel.Net does not download the file or mark the episode as watched.

Use **Якасць** to choose a resolution when an HLS stream offers several sizes.
The app keeps the current position and tracks. It reuses the size for later
episodes in this session when available. A fixed size can cause buffering
on a slow connection. It cannot restore detail missing from an older source.
Choose **Аўтаматычна** to let AVPlayer adapt. AirPlay uses automatic quality.
Options marked **Да** set a bitrate limit when the stream omits dimensions.

### Use the Apple TV remote

On tvOS 18 or later, select a page in the sidebar. Press Back from a main
page to reopen it. tvOS 17 uses the system tab bar.

- On the Apple TV Home Screen, put Anibel.Net in the top row. Highlight it
  to see the app artwork followed by rotating featured titles. Move up and
  select a picture to open its title. The app artwork opens Home.
- In the app, move left or right to change the featured title. Move down to
  an update row and keep moving right to load more. Headings are plain text.
  Posters show the release time in Minsk time, then the date after seven days.
  Icons on mixed rows show the media type, subtitles and dubbing.
- Above the episodes, move left or right between **Агучка** and **Субцітры**.
  Move down to select an episode. A single version appears as text.
- In Catalog, move up from the first row to change the category or filters.
  Keep moving down to load the next page. Back returns to the selected poster.
- Open **Інфармацыя** and move down to read the full description. Select
  a translator, editor or voice actor to see their work in the catalog.
- Select **Каментарыі** for the discussion. Use **Ацаніць** or your current
  score to rate a title. You can read comments without signing in.
- In Search, select the field to open the TV keyboard or move down to browse by genre.
- In Settings, highlight a row to see its description. Choose **Увайсці**
  to enter your Anibel.Net username and password.
- In the reader, move down or up by one page. The chapter controls follow
  the last page.

For styled subtitles on the TV, open a title in the tvOS app and select
**Працягнуць** or an episode. Use Play/Pause on the remote. When the
playback controls are visible, move up to **Субцітры** to select a track or
turn subtitles off. Press Back to close the menu, then Back to leave the player.

## Setup

Install full Xcode 27 or later, complete first-launch setup and select its
command-line tools. Install [rustup](https://rustup.rs/). From the repository
root, install the Rust toolchain selected by `rust-toolchain.toml`.

```sh
rustup toolchain install --no-self-update
rustup target add aarch64-apple-ios aarch64-apple-ios-sim aarch64-apple-tvos aarch64-apple-tvos-sim x86_64-apple-darwin
bash scripts/apple.sh prepare
```

This list covers all destinations on an Apple silicon Mac. For a single
device, install only the target in the [installation guide](INSTALL.md).

The last command downloads five subtitle frameworks to `artifacts/apple/subtitles`
and verifies their published SHA-256 values. It deletes download staging files.
The app uses no Swift package checkout. Source and license references are in
`Sources/Notices` and `scripts/fetch-apple-subtitles.py`.
The iPhone and Mac icons reuse the Android logo. Apple TV uses its own
[layered icon and static Top Shelf images](https://developer.apple.com/library/archive/documentation/Xcode/Reference/xcode_ref-Asset_Catalog_Format/BrandAssetsType.html)
in `AppIconTV.brandassets`. The 1280 × 768 store image is an enlarged copy
of the original 800 × 480 TV icon.

Open `apps/apple/Anibel.xcodeproj` and choose the `Anibel` scheme. The build phase
builds only the selected Rust architectures, then links the static archive.
Use default Xcode Derived Data. Rust outputs use the workspace `target` directory.
The Apple script disables Rust archive stripping to avoid invalid compiler
plug-ins with Rust 1.95 and current Apple link tools. Xcode owns final app stripping.

Artwork and reader pages share one download per URL. A decoded image cache
keeps recent pictures ready for Back navigation. A system URL cache also
stores image data. Pictures replaced at the same URL can remain visible until
eviction. Account Settings > Clear Cache clears both caches and core responses.

Catalog filters use the existing `filters` and `mediaList` commands. They include
format, year, genre, studio, subtitles or dubbing, status, country and translation staff when
available for the media type. Changing type keeps genre choices and clears other
filters. Title status choices come from `mediaKind`; `setMark` saves them. A guest
must sign in to set a status. Action progress stays inside controls or overlays
and does not insert rows into the page.

## Build and install

Run the following commands from the repository root.

```sh
bash scripts/apple.sh build macos
bash scripts/apple.sh build ios-sim
bash scripts/apple.sh build tvos-sim
```

To run the app on a simulator, open the project in Xcode. Choose an iPhone or
Apple TV simulator as the run destination and press Command-R. Xcode 27 opens
the simulator in [Device Hub](https://developer.apple.com/documentation/xcode/device-hub/).

For a physical device, [pair it with Xcode](https://developer.apple.com/documentation/xcode/managing-your-simulated-and-physical-devices-in-device-hub)
and sign in to Xcode with your Apple Account. Enable Developer Mode on iPhone.
For Apple TV, open Settings → Remotes and Devices → Remote App and Devices.
On the same network, select File → Pair Nearby Device in Device Hub. Select
Apple TV, choose the device and enter its code. Set your team and a unique
base ID in the ignored file `apps/apple/Config/Local.xcconfig`.

```text
DEVELOPMENT_TEAM = YOUR_TEAM_ID
ANIBEL_BUNDLE_ID = net.anibel.local.YOUR_NAME
```

The TV extension uses the same base ID with `.TopShelf` appended. Xcode must
sign both bundles with your team. Build and install with that local identity.

```sh
xcrun devicectl list devices
bash scripts/apple.sh install DEVICE_ID -allowProvisioningUpdates -allowProvisioningDeviceRegistration
```

No account or team ID is stored in the shared project. A free Personal Team's
device profiles expire after seven days. Rebuild and install over the app with
the same team and ID to renew it. The current local installation can also use an
existing development profile; its actual expiry comes from that profile.
Never publish an app containing a personal provisioning profile.

## Checks

Rust checks remain `cargo fmt --check`, workspace Clippy with warnings denied,
and `cargo test --workspace`.

For local playback and UI checks, create two HLS renditions and an episode
preview. Start the local server in a separate terminal.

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
URLs, image bytes, cache reuse, filters, title status changes, ratings, threaded
comments, duration, duplicate opens, delayed dismissal, Drive preview cleanup
and decoded frame sizes after quality and subtitle changes while paused. The suite also
checks Top Shelf links and Minsk day boundaries. Without the flag, tests that need the server
are skipped.

The iPhone tests check the player in portrait and both landscape orientations,
including the AirPlay button. They also cover Home, title information, catalog
filters, reader navigation, genres, search and account settings. Both platforms
check automatic paging, staff filters, ratings and comments. The Apple TV
tests use the remote to check focus, filters, chapter changes, search, settings,
the sign-in keyboard, scrolling across pages, version selection, Top Shelf links,
the Drive QR screen, playback, quality, subtitles and Back. AirPlay output
needs a physical device and receiver for verification.

The UI tests use a temporary directory and a local server. They skip Keychain
access. Only Debug builds accept the test directory. Stop the fixture server
and remove its media from `artifacts/apple/fixtures` after testing.

## CI downloads and local packages

The [Apple workflow](../../.github/workflows/apple.yml) checks pull requests,
Apple-related pushes to `main`, manual runs and `apple-vX.Y.Z` tags. It uses GitHub's
[Xcode 27 runner](https://github.com/actions/runner-images/issues/15397).
It runs Rust checks and native Mac tests with the local server, compiles both
simulator apps and checks all three device packages. Simulator UI tests
remain separate. Push and manual runs upload three artifacts for 14 days.
No Apple account or signing key is needed in CI.

For a release, update the version and build in `Config/Shared.xcconfig` and
write Belarusian notes in `releases/X.Y.Z.md`. After the checks pass, push the
matching `apple-vX.Y.Z` tag. The tag workflow checks the package hashes, adds
notices and [sources for rebuilding the subtitle libraries](RELINK.md) and
creates a draft. Verify all downloads and publish the draft in GitHub Releases.
It will not replace an existing release.

| Artifact | Contents | Installation |
|---|---|---|
| `Anibel.Net-ios` | Unsigned iPhone and iPad IPA | Sign for the destination device |
| `Anibel.Net-tvos` | Unsigned Apple TV IPA with Top Shelf | Sign the extension first, then the app |
| `Anibel.Net-macos` | DMG and ZIP for each of arm64 and x86_64 | Choose your Mac processor and copy the app to Applications |

Sign in to GitHub, open a [successful run](https://github.com/anibel-net/anibel-clients/actions/workflows/apple.yml)
and select an artifact. Extract the outer ZIP. In the folder containing
`SHA256SUMS`, run `shasum -a 256 -c SHA256SUMS`. Each download contains
the install guide, dependency notices and the Rust lockfile.
To build the same files on a Mac, run the commands below.

```sh
bash scripts/apple.sh package macos
bash scripts/apple.sh package ios
bash scripts/apple.sh package tvos
```

Mac packaging compiles both architectures and exports a separate DMG and ZIP
for Apple silicon (`arm64`) and Intel (`x86_64`). It verifies each package
contains only its target architecture and checks the ad hoc signature.
These builds have no Developer ID or notarization. Gatekeeper can require an
explicit Open Anyway action on a downloaded app. Device packages are separate
unsigned IPAs. Packaging removes profiles and signatures from the app and any
embedded extension in the staging copy. Sign each bundle with a matching
profile before installation. For tvOS, sign the extension first. Outputs are in
`artifacts/apple/releases/VERSION-BUILD-PLATFORM`. Move a previous output
folder before packaging the same version and build again. The script leaves
existing outputs untouched. Local packaging does not publish a release.

Updates use manual app replacement or a new local build. Keep data outside the
app bundle. The [architecture plan](ARCHITECTURE.md) covers future Mac updates.

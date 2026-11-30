# Linux Client Architecture Plan

Status: implementation in `apps/linux`. WSL checks and local Flatpak builds are
available. Public desktop validation and Flathub submission remain release gates.

Build one Linux client with Rust, GTK 4 and libadwaita. Reuse the existing Rust
application core. Use Arch WSL for daily development and WSLg to display the UI.
Use Flatpak for the first public distribution and its updates.

The first target is a GNOME desktop on x86_64 Linux. The same application can
also run on KDE Plasma when its dependencies are available. It keeps its
Adwaita UI. A separate KDE UI can be added later and use the same core.

## 1 Scope and main decisions

| Area | Plan |
|---|---|
| UI language | Rust |
| UI toolkit | GTK 4 and libadwaita through Rust bindings |
| UI layout | GtkBuilder templates and GTK resources |
| Shared behavior | Existing `anibel-core`, `anibel-api`, `anibel-player` and `anibel-domain` |
| Linux location | One application package in `apps/linux` |
| Playback | libmpv software surface in GtkPicture; one media clock |
| Development | Compile and run inside Arch WSL; edit with a Windows editor connected to WSL |
| Public package | Flatpak, with Flathub as the proposed public repository |
| Updates | Flatpak or the user's software center |
| First architecture | x86_64; add ARM64 after build and playback checks on that architecture |

Use the GTK and libadwaita controls for navigation, dialogs and preferences.
Follow the [GNOME interface guidelines](https://developer.gnome.org/hig/).
Start with direct toolkit bindings. Add another UI framework only if a concrete
problem requires it.

The first public version should include catalog browsing, search, media details,
episode selection, login, personal lists, ratings, playback, downloads, the local
library, the manga reader and settings. Keep Belarusian terms consistent with the
existing clients and provide English translations.

Profile editing, comment writing, multiple playback windows, PiP and a separate
KDE UI can follow later. The first version has one main window and one active
playback session. Downloads run while the application process is open.

## 2 Existing code to reuse

The repository already separates shared policy from native presentation. The
shared Rust packages also have a Linux CI job. This does not yet prove that a
Linux UI or Linux playback works.

| Existing component | Linux use |
|---|---|
| `anibel-domain` | Shared models and errors |
| `anibel-api` | GraphQL requests and response mapping |
| `anibel-player` | Video service access and source resolution |
| `anibel-core::Application` | Commands, session rules, cache, downloads, playback history and reader rules |
| Core protocol | Existing command names, arguments, results and execution rules |
| Local test fixtures | Shared command checks and Linux playback checks |

`anibel-player` resolves media sources. It is not a playback engine. Linux must
provide the decoder, media clock, audio output, video surface and controls.

The Windows UI and Android UI remain separate clients. Linux must not copy their
application rules into GTK code. See the current
[architecture](ARCHITECTURE.md) and [core contract](SHARED-CORE-SPEC.md).

## 3 Component structure

The diagram shows the proposed shared request entry point. The C ABI and JNI
contracts stay available to the existing clients.

```mermaid
flowchart TD
    UI[Linux GTK UI] --> Client[Linux command adapter]
    Client --> Request[Shared safe Rust request entry point]
    Existing[Windows C ABI and Android JNI] --> Request
    Request --> Core[anibel-core Application]
    Core --> API[anibel-api]
    Core --> Sources[anibel-player source resolution]
    API --> Domain[anibel-domain]
    Sources --> Domain
    UI --> Media[Linux playback owner]
    Media --> Client
    Media --> Engine[Selected native playback engine]
```

Use modules inside one Linux application package:

```text
apps/linux/
  Cargo.toml
  build.rs
  src/
    main.rs
    app.rs
    core/             Command adapter and shared snapshots
    features/         Catalog, details, account, player, reader and downloads
    platform/         Playback, credentials, paths and desktop integration
    ui/               Shared GTK presentation
  resources/          GtkBuilder templates, icons and resource manifest
  po/                 UI translations
  tests/              Linux adapter and UI checks
  packaging/          Flatpak manifest, desktop entry and AppStream metadata
```

Create each module when its feature needs it. Do not add a plugin system, a
general service container or another shared crate for this client.

## 4 Shared core entry point

Linux will link `anibel-core` as a Rust library. It will use the same commands as
Windows and Android through a small Rust command adapter. It does not need a
separate downloaded core library or a local HTTP service.

There is one necessary core change. `Application::call` is public, but request
cancellation is currently applied in `ffi.rs`. Calling the application directly
and aborting its task could stop a mutation after the server accepts it.

Move that execution rule into a shared safe Rust request method. Both Linux and
the C ABI must use it. Keep C handles, request reservations and C buffer ownership
in the C adapter. Preserve the existing command format and protocol version.

The shared method must keep these rules:

- Cancel active reads when the caller replaces or closes their view.
- Let an accepted mutation complete, even when its view closes.
- Do not retry account or content mutations automatically.
- Keep cache ordering, session revisions and error mapping in the core.

The Linux adapter owns active request lifetimes and typed result conversion.
Use the existing `Command` enum for command identity. Add typed adapters for the
commands used by each feature. Do not create another complete protocol model.
Never abort a task as a substitute for the shared cancellation method.

Test the Rust entry point and the existing C ABI against the same cancellation
cases. Rebuild Windows and Android after this change. If a later feature changes
the wire contract, update both existing bindings and their contract tests.

## 5 Ownership and asynchronous work

| Owner | Responsibility |
|---|---|
| Linux application | One core instance, one Tokio runtime, services and shutdown |
| Core command adapter | Active requests, cancellation and result delivery |
| Shared snapshot task | Session and download snapshots for all visible subscribers |
| Feature view | Navigation, requested selections, loading and error display |
| Playback owner | One engine, one core playback session and ordered reports |
| Reader view | Page images, scroll position, zoom and reading mode |
| Credential adapter | Protected credential storage and restoration |
| UI image loader | Bounded image fetches, decoding and display cache |

GTK objects stay on the GTK main thread. Run core calls, file work and blocking
operations away from that thread. Use one process-owned Tokio runtime and bounded
message delivery to return results to GTK.

Each view must reject results from an older request or an older account session.
Cancel replaced reads. A closed view can ignore a mutation result, but the core
must still finish the accepted mutation.

Use enums for closed sets such as routes and mutually exclusive loading states.
Derive authentication, download availability and other shared facts from core
snapshots. Do not store duplicate durable copies in GTK state.

Use one snapshot task for session and download state. It must not start
overlapping polls. Poll active work more often than an idle view. Refresh
snapshots after resume or a missed notification. Core events are notices, not a
complete state store.

Bound active requests, image transfers, decoded image memory and pending UI
messages. Check dimension, byte-count and counter arithmetic before allocation
or conversion. Preserve the existing core storage and media limits.

## 6 Playback design and selection test

Use libmpv with its software render API and GtkPicture. The initial GStreamer
test could not load the service's external ASS files. The OpenGL test exposed
unstable output in this WSL setup. The software path has one media clock and
limits the rendered frame to 1920 × 1080; GTK scales it for display. Blocking
libmpv commands and property reads have one worker thread. GTK renders frames
and reads native snapshots. GPU rendering and hardware decode remain separate
future work. GNOME runtime 51 supplies the Flatpak platform. See
`apps/linux/RELEASING.md` for pinned native sources.

The complete playback release check must prove:

- Rendered video and audible output for MP4, MKV, local HLS and audio-only fixtures.
- HLS and DASH playback, including separate audio and video sources.
- SRT and styled ASS subtitles, including external fonts prepared by the core.
- Track selection and quality changes using the actual engine track IDs.
- Correct seeking while playing, paused or buffering.
- Resume after reopen, clean close and safe source replacement.
- Operation in a Flatpak sandbox with the required codecs and plugins.

Hardware decoding is a separate check. Start with a working software path, then
test acceleration on Linux hardware. A successful WSL playback test does not
prove that a Linux GPU driver or video decoder works.

Ship one engine. Keep the subtitle and media clock in libmpv.

The playback owner calls `playbackOpen`, attaches the returned source and assets,
reports actual track facts, and applies core selections. The core keeps source
policy, default tracks, resume thresholds and history rules.

The engine owns one media timeline. Keep the requested seek position separate
from the observed position. Buffering must not change the user's pause choice.
Quality replacement must preserve position, pause and track selections.

Send playback reports in sequence order. Replace waiting position reports with
the latest position, but retain lifecycle reports. Wait for native cleanup and
the final close report before releasing the session. Map unsupported playback
intents to a clear UI error; do not add a hidden source-resolution fallback.

## 7 Downloads and reader

The core remains the only download queue and worker owner. The UI requests
enqueue, cancel, retry, delete and export operations. It displays core snapshots.
It does not implement HLS downloads or another job database.

Keep the current offline format limits. A Linux playback engine supporting DASH
does not make DASH downloads available. Include FFmpeg and ffprobe in the
package when MKV export requires them. Do not depend on a host-installed binary
from inside the Flatpak sandbox.

The reader uses `readerOpen` for chapter and page selection. GTK owns page
display, page position, continuous scroll, single-page layout and zoom. Bound
the decoded image cache and load only the needed nearby pages.

Use the desktop file picker for exports and selected profile images. Supply a
granted directory path to the existing core export operation. Test temporary
directory creation and final rename through the document portal. A single file
grant is insufficient for an export that contains a whole media directory.

## 8 Storage and credentials

Proposed application and Flatpak ID: `net.anibel.Anibel`. Confirm it before the
first public package and keep it stable after release.

| Data | Location and owner |
|---|---|
| Core durable data | `$XDG_DATA_HOME/net.anibel.Anibel/core`, passed as `dataDir` |
| UI preferences | `$XDG_CONFIG_HOME/net.anibel.Anibel` |
| UI image cache | `$XDG_CACHE_HOME/net.anibel.Anibel` |
| Login credential | Desktop keyring or supported protected portal storage |
| Exported media | Directory selected and granted by the user |

Use the environment-provided XDG directories. Flatpak supplies private locations
for these directories. Do not hard-code the host home path. Keep the current
core file layout inside its data directory, including its existing cache files.

Keep preferences limited to presentation facts, such as window size and reading
mode. Keep tokens out of settings, caches, logs and crash reports. Do not log
signed media URLs.

Select the credential library after testing desktop keyring access in both WSL
and the Flatpak sandbox. Verify the supported Secret Service or Secret portal
path. If protected storage is unavailable, allow a login for the current
session and explain that it cannot be restored after exit. Do not save the
token as plain text.

Use normal GTK application activation to reuse a running instance. Prevent two
core owners from opening the same durable directory, including development
launches with different application identities. Use a separate test data
directory for development and update tests. Do not share live Windows storage.

## 9 Desktop lifecycle

Use native GTK behavior for keyboard focus, accessibility, resizing, light and
dark appearance, and display scaling. Respect the current system preferences
through the toolkit. Test these behaviors on GNOME and KDE.

Use portals for file access from Flatpak. Request network, display, audio and
graphics access required by the selected engine. Start without unrestricted
home-directory access. Test actual permissions instead of assuming that a
development build proves sandbox access.

Add media keys through MPRIS when the playback owner is ready. Expose the same
playback session and controls. A tray service and downloads after application
exit are outside the first version.

Close the application in this order:

1. Reject new feature requests while allowing required cleanup calls.
2. Close the media view, release the engine and send the final playback report.
3. Stop snapshot and image tasks. Cancel remaining replaceable reads.
4. Call `downloadsSuspend` and wait for download workers to stop safely.
5. Wait for active core calls, including accepted mutations.
6. Release the core, then stop the runtime away from the GTK main thread.

If media downloads are active, explain that exit stops the work and keeps the
queued jobs. Let the user keep the application open. On the next launch, use the
core's existing job restart behavior. Do not promise byte-range continuation.

## 10 Development and build structure

Keep a separate Linux checkout in Arch WSL, for example
`~/src/anibel-clients`. A Windows editor can work through its WSL connection.
Install the Rust toolchain and native development libraries inside Arch.
Compile and run there. WSLg displays the application on the Windows desktop.

Use the existing Arch installation on WSL 2 with WSLg. The first setup task is
to install the required libraries, open a toolkit demo, then build a small
application window.

Use the repository's pinned Rust toolchain. Add the Linux package to the root
Cargo workspace. Keep the GTK application target behind an explicit `linux-ui`
feature, with optional dependencies. Linux CI must enable that feature.
Gate native build dependencies, resource build steps and UI test targets too.

The existing Windows workspace checks must continue to work without Linux GTK
development libraries. The Linux job must build the real UI target; a skipped
target is not a successful Linux UI check. Verify feature and target selection
before changing the release workflows.

Add `.github/workflows/linux.yml` for UI, playback and package checks. Run it for
changes to the Linux app, shared crates and build inputs. Keep the existing core
Linux job as the shared-library check.

After the package and feature exist, the local UI commands will be:

```sh
cargo run -p anibel-linux --features linux-ui
cargo build -p anibel-linux --release --features linux-ui
```

Pin compatible GTK, libadwaita, Rust binding and playback versions against the
selected stable Flatpak runtime. Arch packages alone must not define the
minimum public runtime. Include the current core's native TLS dependencies,
certificate store and required media plugins in build and package checks.

## 11 Distribution and updates

Use Flatpak as the first public package format. Propose Flathub as the public
repository. During development, produce local Flatpak builds and test bundles.
A test bundle alone does not provide a future update feed.

Flatpak supplies the runtime and installs the application. The package contains
the Linux app, the matching Rust core code and dependencies not supplied by the
runtime. It must include its license notices, desktop entry, icons and AppStream
metadata. Do not update the Rust core or decoder files independently.

The proposed release sequence is:

1. Set the Linux app version in `apps/linux/Cargo.toml` and commit the release.
2. Create a tag such as `linux-v0.1.0`; require it to match the app version.
3. CI builds the core, UI and Flatpak and runs the local checks.
4. CI creates a draft GitHub release with test assets and checksums.
5. Review the files and add release notes in Belarusian. Publish only when
   explicitly authorized.
6. Update the Flathub manifest to the approved source commit and complete its
   publication process. This is a separate distribution step.

GitHub Releases record the source release. Publishing a GitHub release alone
does not update a Flatpak repository. Flathub availability also depends on its
submission process. Select and configure the public repository before promising
automatic updates. If Flathub is unsuitable, design one project-owned signed
Flatpak repository before the first public installation.

Users receive updates through Flatpak or their software center. Automatic
installation depends on the user's software settings. The app must not replace
its own installed files or run a competing GitHub updater.

Settings shows the app version and where to get updates. It can open the
software center when a supported handler is available. An app that is already
running continues with its loaded version until it is closed and started again.
Keep user data outside the installation directory and preserve it on updates.

Start with a stable public channel. Use separate test data during beta work.
Before offering a public beta branch, define and test its data-sharing and
version-switch rules. Do not add AppImage, DEB, RPM or an Arch repository to the
first release. Each would need its own packaging and update checks.

## 12 Validation and release conditions

Use local API and media fixtures for automated checks. Live account and media
tests require explicit authorization. Never use a production account mutation
as an automated release check.

Keep the existing root checks:

```sh
cargo fmt --check
cargo clippy --workspace --all-targets -- -D warnings
cargo test --workspace
```

The new Linux job must also enable the UI target:

```sh
cargo clippy -p anibel-linux --all-targets --features linux-ui -- -D warnings
cargo test -p anibel-linux --features linux-ui
cargo build -p anibel-linux --release --features linux-ui
```

These Linux commands become valid only after the package is added. Run GUI tests
with the required display and audio services. Compilation and a player ready
state do not prove rendered frames, audible output or correct subtitles.

| Test environment | What it must establish |
|---|---|
| Arch WSL and WSLg | Daily build, visible UI, input, resizing and basic playback |
| Linux CI | Core and adapter tests, local media checks and Flatpak build |
| GNOME VM | GNOME layout, portal dialogs, keyring, accessibility and package install/update |
| KDE VM | Same package launches; dialogs, appearance and keyring failures are handled |
| Linux hardware | GPU decoding, audio/video synchronization and driver behavior |

Test installation of an older Flatpak, update from a newer local repository
build, restart and data retention. Include offline failure and retry. Check
downloads, resume entries and credentials after the update. Keep published
versions immutable; fix a bad release with a higher version.

Core entry-point changes also require the existing Windows tests and build, and
Android build, lint and contract checks. Use the native guidance in each app's
`AGENTS.md`. Do not claim device checks from a successful build.

## 13 Implementation order

| Phase | Work | Condition to continue |
|---|---|---|
| 1 | WSL toolkit setup and an empty Linux window | A GTK and libadwaita window is visible and responds to input |
| 2 | Shared safe request method, workspace target and Linux CI | Cancellation rules pass; Windows and Android still build |
| 3 | Playback test and a small Flatpak package | Required formats, separate audio, subtitles and fonts work in the sandbox |
| 4 | Navigation, catalog, search, details, login and playback controls | A complete browse-to-play flow works with local fixtures |
| 5 | Personal lists, ratings, downloads, export, reader and settings | State survives restart; errors and cancellation have clear UI behavior |
| 6 | Translations, accessibility, desktop integration and release setup | Install and update checks pass; required desktop and hardware checks are recorded |

The selected engine is libmpv and the selected runtime is GNOME 51. The local
implementation is available for these checks; public release still requires
the desktop and installed-update checks. Add later features through the same
command adapter and core rules.

## 14 Local validation

Checks completed on 2026-10-18:

- Root Rust formatting, Clippy and workspace tests on Windows.
- Linux UI Clippy, workspace tests and release build in Arch WSL.
- Both local FFmpeg core tests for MKV assets and cancellation.
- Local GTK fixtures in WSLg and with the installed Flatpak libraries: rendered
  MP4, MKV, HLS and DASH; separate audio; audio-only playback; ASS and SRT;
  prepared fonts; track selection; MPRIS pause; seek and restored progress.
- Catalog-to-reader navigation, visible page pixels, page preference storage
  and chapter replacement in the same navigation page.
- Adwaita UI rework with local fixtures: 1100-pixel and 360-pixel layouts,
  light/dark preferences, search, filters, stable poster sizes and playback
  controls that hide while playing. Checks pass with WSLg, X11 and Flatpak.
- Flatpak build, bundle installation, launch and replacement of an older local
  build. A saved resume fixture outside the installation directory was preserved.
- Windows native tests (168 passed) and Debug x64 build.
- Android Rust libraries, debug app, lint and instrumentation APK assembly.

The update check covered one resume fixture. Account credentials, preferences,
downloads and full migration checks still need the desktop update matrix.
GNOME/KDE sessions, protected credential restore, portal folder export,
accessibility, hardware playback and Android device tests were not run.
Live production tests and the GitHub workflow were not run. Nothing was published.

## 15 References

- [Current shared architecture](ARCHITECTURE.md).
- [Shared core commands, storage and lifecycle](SHARED-CORE-SPEC.md).
- [Windows releases and updates](../apps/windows/RELEASING.md).
- [Android releases and updates](../apps/android/RELEASING.md).
- [Rust GTK development](https://gtk-rs.org/gtk4-rs/stable/latest/book/).
- [Libadwaita](https://gnome.pages.gitlab.gnome.org/libadwaita/doc/main/).
- [GTK 4 GStreamer sink](https://gstreamer.freedesktop.org/documentation/gtk4/index.html).
- [Flatpak installation and updates](https://docs.flatpak.org/en/latest/using-flatpak.html).
- [Flatpak portals](https://docs.flatpak.org/en/latest/portal-api-reference.html).
- [Flathub submission](https://docs.flathub.org/docs/for-app-authors/submission/).
- [Linux GUI applications with WSL](https://learn.microsoft.com/en-us/windows/wsl/tutorials/gui-apps).

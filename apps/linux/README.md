# Anibel.Net for Linux

One Rust application uses GTK 4, libadwaita and the shared application core.
GNOME is the first desktop target. The same application runs with its Adwaita
interface on KDE. It has one window and one active libmpv playback session.

Catalogs, search history, filters, details, personal lists, account changes,
downloads, local playback and manga reading use core commands. GTK owns the UI.
libmpv owns the media clock, video, audio and ASS subtitle rendering. Its software
renderer sends frames up to 1920 × 1080 to GtkPicture. GTK scales them for the
display. GPU rendering and hardware decoding remain future work. The core
selects default tracks and saves progress. MPRIS uses the same player.
Online playback requests DASH, with the shared core's HLS fallback when DASH
is not available.

## Interface

The browser uses an adaptive sidebar, a poster grid and a header search bar.
Details, playback and reading use separate navigation pages. Preferences and
filters use adaptive Adwaita dialogs. Account fields and content choices use
native preference rows. Playback controls hide while playing; Space toggles
pause and Escape leaves fullscreen. The reader keeps its controls in a bottom
action bar. Temporary feedback uses toasts.
Opening and buffering use a separate progress indicator over the video. This stays visible
when controls hide. Buffering shows the native cache percentage when available.

The layout follows the [GNOME interface patterns](https://developer.gnome.org/hig/patterns.html)
and uses the system theme. Decoded images have a shared in-memory cache, limited
to 64 MiB and 64 entries. WSL fixture screenshots cover wide and narrow layouts.

## Optional video enhancement

Select **Tracks and quality → Anime4K**. Choose standard 2×, 2× Detail,
2× Sharpness or 4×. The filter starts off and uses OpenGL 3.3 for SDR
video up to 1920 × 1080. Higher modes require more video memory. libmpv
supplies the source frame including subtitles. Missing GL support or an
unsupported frame restores the normal GTK picture.

When an episode ends, libmpv plays the next available episode on the same
dub or subtitle track in the same window. The local playback test checks
the change of episode, paused position and reference pixels for each mode.

## Arch and WSL

Use Arch in WSL 2 with WSLg, or a Linux desktop. Install dependencies in Linux.
Do not use the Windows Rust compiler for this UI.

```sh
sudo pacman -Syu --needed base-devel rustup gtk4 libadwaita mpv libsecret dbus openssl ffmpeg
rustup toolchain install 1.95.0 --profile minimal --component rustfmt --component clippy
```

Run from the repository root in your Linux checkout:

```sh
cargo run -p anibel-linux --features linux-ui
```

WSLg shows the window on the Windows desktop. A checkout under `~/src` is faster
than `/mnt/c`. Keep Linux build output and user data separate from Windows.
The app uses OpenGL in WSL to avoid Vulkan surface errors during resizing and
popup use. An explicit `GSK_RENDERER` setting overrides this default. Other Linux
systems keep the GTK default renderer.
WSLg can also report that the compositor cannot move popups. GTK then hides and
shows the popup to change its position. This warning is separate from a GTK
critical error.
WSL does not replace GNOME/KDE, graphics-driver or Flatpak desktop checks.

If network connections wait several seconds before receiving data, check WSL
DNS. A DNS server timeout can repeat for stream manifests and segments.
[WSL DNS tunneling](https://learn.microsoft.com/windows/wsl/networking#dns-tunneling)
uses Windows DNS resolution and can avoid these delays. Changing this setting
requires a WSL restart.

To check only the toolkit window without calling production services:

```sh
cargo run -p anibel-linux --features linux-ui -- --smoke
```

This mode closes after three seconds and uses a separate core data folder.
`ANIBEL_SMOKE_PNG=/absolute/path.png` also captures the window.
`ANIBEL_API_URL` and `ANIBEL_VIDEO_URL` can select local test servers.

## Data and credentials

Core data: `$XDG_DATA_HOME/net.anibel.Anibel/core` (default
`~/.local/share/net.anibel.Anibel/core`). A directory lock prevents two core
owners. GTK activation presents an existing instance.

Presentation preferences: `$XDG_CONFIG_HOME/net.anibel.Anibel/preferences.ini`.
This GSettings keyfile contains language, appearance and reading preferences.
It contains no credentials. Login uses the desktop Secret Service through
`keyring`. Without protected storage, login lasts for the current session.
WSL often needs a desktop keyring service for persistence.

Flatpak supplies private XDG folders under `~/.var/app/net.anibel.Anibel`.
File export uses the system picker. The package has no full-home permission.
Downloads stop on exit and the core starts pending jobs after restart.

## Checks

```sh
cargo fmt --check
cargo clippy --workspace --all-targets --features anibel-linux/linux-ui -- -D warnings
cargo test --workspace --features anibel-linux/linux-ui
cargo build -p anibel-linux --release --features linux-ui
dbus-run-session -- cargo test -p anibel-linux --features linux-ui --lib -- --ignored --test-threads=1
```

The ignored native test needs a display, audio output, libmpv and FFmpeg. It
generates local media with silent audio and uses a local HTTP server. It checks
wide and narrow layouts, search, filters, light and dark preferences, catalog-to-reader
navigation, rendered MP4/MKV/HLS/DASH video, audio-only
playback, ASS/SRT subtitles, prepared fonts, native tracks, MPRIS pause, seek and
restored progress. Set
`ANIBEL_TEST_ARTIFACTS` to an existing folder to save UI and player screenshots.
For software rendering in WSL, set `LIBGL_ALWAYS_SOFTWARE=1 GALLIUM_DRIVER=llvmpipe`.
The test also opens the main, session, player and reader menus, plus settings
and filter choices. Reader options are checked at wide and narrow window sizes.
Set `G_DEBUG=fatal-criticals` to stop at a GTK critical error under a debugger.
For automatic Wayland tests, popup grabs are disabled because there is no mouse
input event. X11 tests keep normal popup grabs and check keyboard focus. A real
mouse check on Wayland is still required.

See [the architecture plan](../../docs/LINUX-ARCHITECTURE-PLAN.md) and
[Flatpak builds and releases](RELEASING.md). Public distribution still needs
the desktop checks and Flathub review listed there.

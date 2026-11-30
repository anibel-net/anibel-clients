# Linux builds and releases

The first package target is x86_64 Flatpak with GNOME runtime 51. The manifest
builds libass 0.17.4, libplacebo 7.351.0 and LGPL libmpv 0.41.0 from pinned,
SHA-256 verified sources. The runtime supplies FFmpeg, TLS and graphics support.
libmpv uses its software render API. The initial frame surface is limited to
1920 × 1080 and GTK scales it for display. GPU rendering and hardware decode
need separate driver and performance checks. libplacebo's GPU backends are disabled.
Third-party notices are installed under `/app/share/licenses/anibel`.

## Local package

Install `flatpak`, `flatpak-builder` and Python 3.11 or newer on Linux:

```sh
flatpak remote-add --user --if-not-exists flathub https://flathub.org/repo/flathub.flatpakrepo
flatpak install --user flathub org.gnome.Platform//51 org.gnome.Sdk//51 org.freedesktop.Sdk.Extension.rust-stable//26.08
python3 scripts/linux-flatpak-sources.py --check
flatpak-builder --user --jobs=2 --state-dir=artifacts/flatpak-state --repo=artifacts/flatpak-repo artifacts/flatpak-build apps/linux/packaging/net.anibel.Anibel.json
flatpak build-bundle artifacts/flatpak-repo artifacts/Anibel-Linux-x86_64.flatpak net.anibel.Anibel
flatpak install --user artifacts/Anibel-Linux-x86_64.flatpak
flatpak run net.anibel.Anibel
```

Use a fresh build directory, or `--force-clean` for that known build directory.
Keep state and build directories on the same filesystem. After changing
`Cargo.lock`, regenerate `cargo-sources.json` with
`python3 scripts/linux-flatpak-sources.py`. Flatpak fetches and verifies these
archives before the build. Cargo then runs offline with `--locked`.

The current manifest uses local source directories for development and CI.
A Flathub submission must replace those directory sources with the reviewed
repository commit, keep the generated Cargo sources, and complete Flathub's
metadata and permission review. Add real screenshots, content rating and release
metadata before submission. Do not publish placeholder metadata.

## Releases and updates

Set the Linux version in `apps/linux/Cargo.toml`. A matching `linux-vX.Y.Z` tag
starts Linux checks and creates a **draft** GitHub release with a test bundle
and checksums. The workflow refuses a tag/version mismatch. Existing releases
are not replaced. Write release notes in Belarusian. Publish or submit to
Flathub only after explicit authorization.

An installed test bundle has no public update feed. A future Flathub listing
provides updates through `flatpak update` or a software center. There is no
app-owned updater. Automatic installation follows the user's system settings.
Keep the core and native libraries in the same app update.

Before a public release, test on real GNOME and KDE sessions: first launch,
Secret Service restore/logout, keyboard access, scale factors, audio, media
keys, HLS/DASH, embedded/external subtitles and supplied fonts, offline media,
folder export, download restart, and update from an older package with test
data. Confirm that an installed update keeps account, preferences, downloads
and history. WSL and a successful compile do not prove these desktop checks.

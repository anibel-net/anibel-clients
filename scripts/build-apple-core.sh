#!/bin/bash
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
export PATH="${CARGO_HOME:-$HOME/.cargo}/bin:/opt/homebrew/bin:$PATH"
# Xcode strips the linked app. Rust 1.95's strip step can leave host plug-ins
# with a string table that the current macOS loader rejects.
export CARGO_PROFILE_RELEASE_STRIP=none
cd "$root"
sdk="${PLATFORM_NAME:-macosx}"
architectures="${ARCHS:-$(uname -m)}"
libraries=()
for arch in $architectures; do
    case "$sdk:$arch" in
        iphoneos:arm64) target=aarch64-apple-ios ;;
        iphonesimulator:arm64) target=aarch64-apple-ios-sim ;;
        iphonesimulator:x86_64) target=x86_64-apple-ios ;;
        appletvos:arm64) target=aarch64-apple-tvos ;;
        appletvsimulator:arm64) target=aarch64-apple-tvos-sim ;;
        macosx:arm64) target=aarch64-apple-darwin ;;
        macosx:x86_64) target=x86_64-apple-darwin ;;
        *) echo "Unsupported Apple destination: $sdk/$arch" >&2; exit 1 ;;
    esac
    export SDKROOT="$(xcrun --sdk "$sdk" --show-sdk-path)"
    export MACOSX_DEPLOYMENT_TARGET="${MACOSX_DEPLOYMENT_TARGET:-14.0}"
    export IPHONEOS_DEPLOYMENT_TARGET="${IPHONEOS_DEPLOYMENT_TARGET:-17.0}"
    export TVOS_DEPLOYMENT_TARGET="${TVOS_DEPLOYMENT_TARGET:-17.0}"
    cargo rustc --locked --release -p anibel-core --lib --crate-type staticlib --target "$target"
    libraries+=("$root/target/$target/release/libanibel_core.a")
done
destination="${BUILT_PRODUCTS_DIR:-$root/artifacts/apple/core}"
mkdir -p "$destination"
if [[ ${#libraries[@]} -eq 1 ]]; then
    if ! cmp -s "${libraries[0]}" "$destination/libanibel_core.a"; then
        cp "${libraries[0]}" "$destination/libanibel_core.a"
    fi
else
    xcrun lipo -create "${libraries[@]}" -output "$destination/libanibel_core.a"
fi

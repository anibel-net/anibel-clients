#!/bin/bash
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
export PATH="${CARGO_HOME:-$HOME/.cargo}/bin:/opt/homebrew/bin:$PATH"
project="$root/apps/apple/Anibel.xcodeproj"
action="${1:-help}"
[[ $# -gt 0 ]] && shift
prepare() { python3 "$root/scripts/fetch-apple-subtitles.py"; }
destination() {
    case "$1" in
        macos) echo 'generic/platform=macOS' ;;
        ios) echo 'generic/platform=iOS' ;;
        ios-sim) echo 'generic/platform=iOS Simulator' ;;
        tvos) echo 'generic/platform=tvOS' ;;
        tvos-sim) echo 'generic/platform=tvOS Simulator' ;;
        *) echo "Unknown platform: $1" >&2; return 1 ;;
    esac
}
product_path() {
    xcodebuild "${build_args[@]}" -showBuildSettings -json | python3 -c 'import json,sys; s=next(x["buildSettings"] for x in json.load(sys.stdin) if x["target"]=="Anibel"); print(s["BUILT_PRODUCTS_DIR"]+"/"+s["FULL_PRODUCT_NAME"])'
}
check_device_bundle() {
    local component="$1" sdk="$2" plist="$1/Info.plist" executable
    executable="$(plutil -extract CFBundleExecutable raw "$plist")"
    [[ "$(plutil -extract DTPlatformName raw "$plist")" == "$sdk" &&
       "$(plutil -extract CFBundleShortVersionString raw "$plist")" == "$version" &&
       "$(plutil -extract CFBundleVersion raw "$plist")" == "$build" ]] ||
        { echo "Incorrect platform or version in ${component##*/}" >&2; exit 1; }
    xcrun lipo "$component/$executable" -verify_arch arm64
    if [[ -e "$component/embedded.mobileprovision" || -e "$component/_CodeSignature" ]] ||
        codesign -d "$component" 2>/dev/null; then
        echo "Expected an unsigned device bundle: ${component##*/}" >&2
        exit 1
    fi
}
case "$action" in
    prepare) prepare ;;
    build|package)
        platform="${1:?Specify macos, ios, ios-sim, tvos or tvos-sim}"; shift
        dest="$(destination "$platform")"
        prepare
        build_args=(-project "$project" -scheme Anibel -configuration Release -destination "$dest")
        if [[ "$action" == package ]]; then
            case "$platform" in
                macos) build_args+=("ARCHS=arm64 x86_64" 'CODE_SIGN_IDENTITY=-') ;;
                ios|tvos) build_args+=(CODE_SIGNING_ALLOWED=NO) ;;
                *) echo 'Only device and Mac builds can be packaged.' >&2; exit 1 ;;
            esac
        elif [[ "$platform" == *-sim ]]; then build_args+=("ARCHS=$(uname -m)"); fi
        build_args+=("$@")
        xcodebuild "${build_args[@]}" build
        [[ "$action" == build ]] && exit 0
        app="$(product_path)"
        bundle="${app##*/}"
        name="${bundle%.app}"
        [[ -d "$app" && "$bundle" == *.app && -n "$name" ]] || { echo 'Invalid app product' >&2; exit 1; }
        info="$app/Info.plist"
        if [[ "$platform" == macos ]]; then info="$app/Contents/Info.plist"; fi
        version="$(plutil -extract CFBundleShortVersionString raw "$info")"
        build="$(plutil -extract CFBundleVersion raw "$info")"
        [[ "$version" =~ ^[0-9]+(\.[0-9]+){1,2}$ && "$build" =~ ^[0-9]+$ ]] ||
            { echo 'Invalid app version or build number' >&2; exit 1; }
        output="$root/artifacts/apple/releases/$version-$build-$platform"
        mkdir -p "$(dirname "$output")"
        [[ ! -e "$output" && ! -L "$output" ]] || { echo "Output already exists: $output" >&2; exit 1; }
        staging="$(mktemp -d "$root/artifacts/apple/package.XXXXXX")"
        cleanup() { case "$staging" in "$root/artifacts/apple/"package.*) rm -rf "$staging" ;; *) echo 'Invalid staging path' >&2 ;; esac; }
        trap cleanup EXIT
        packages="$staging/packages"
        mkdir "$packages"
        if [[ "$platform" == macos ]]; then
            # Copy the resources normally, then extract the signed slice explicitly.
            executable="$(plutil -extract CFBundleExecutable raw "$info")"
            [[ -n "$executable" && "$executable" != */* ]] || { echo 'Invalid executable name' >&2; exit 1; }
            binary="Contents/MacOS/$executable"
            for arch in arm64 x86_64; do
                dir="$staging/$arch"
                disk="$packages/$name-$version-macOS-$arch.dmg"
                archive="$packages/$name-$version-macOS-$arch.zip"
                ditto "$app" "$dir/disk/$bundle"
                xcrun lipo "$app/$binary" -thin "$arch" -output "$dir/disk/$bundle/$binary"
                ln -s /Applications "$dir/disk/Applications"
                hdiutil create -quiet -volname "$name" -srcfolder "$dir/disk" -format UDZO "$disk"
                hdiutil verify -quiet "$disk"
                ditto -c -k --keepParent "$dir/disk/$bundle" "$archive"
                ditto -x -k "$archive" "$dir/check"
                checked="$dir/check/$bundle"
                codesign --verify --deep --strict "$checked"
                actual="$(xcrun lipo -archs "$checked/$binary")"
                [[ "$actual" =~ ^[[:space:]]*"$arch"[[:space:]]*$ ]] ||
                    { echo "Expected $arch, found $actual" >&2; exit 1; }
            done
        else
            mkdir -p "$staging/Payload"
            staged_app="$staging/Payload/$bundle"
            ditto "$app" "$staged_app"
            for component in "$staged_app"/PlugIns/*.appex "$staged_app"; do
                [[ -d "$component" ]] || continue
                [[ ! -L "$component" && "$(cd "$component" && pwd -P)" == "$(cd "$staging" && pwd -P)"/Payload/* ]] ||
                    { echo 'Invalid staged bundle' >&2; exit 1; }
                rm -f "$component/embedded.mobileprovision"
                if codesign -d "$component" 2>/dev/null; then
                    codesign --remove-signature "$component"
                fi
                rm -rf "$component/_CodeSignature"
            done
            archive="$packages/$name-$version-$platform-unsigned.ipa"
            ditto -c -k --keepParent "$staging/Payload" "$archive"
            ditto -x -k "$archive" "$staging/check"
            checked="$staging/check/Payload/$bundle"
            if [[ "$platform" == tvos ]]; then
                check_device_bundle "$checked" appletvos
                extension="$checked/PlugIns/TopShelf.appex"
                check_device_bundle "$extension" appletvos
                parent_id="$(plutil -extract CFBundleIdentifier raw "$checked/Info.plist")"
                [[ "$(plutil -extract CFBundleIdentifier raw "$extension/Info.plist")" == "$parent_id.TopShelf" &&
                   "$(plutil -extract NSExtension.NSExtensionPointIdentifier raw "$extension/Info.plist")" == com.apple.tv-top-shelf ]] ||
                    { echo 'Invalid Top Shelf extension' >&2; exit 1; }
            else
                check_device_bundle "$checked" iphoneos
                [[ ! -e "$checked/PlugIns/TopShelf.appex" ]] || { echo 'Unexpected TV extension in iOS app' >&2; exit 1; }
            fi
        fi
        (cd "$packages" && shasum -a 256 ./* > SHA256SUMS && shasum -a 256 -c SHA256SUMS)
        cp "$root/apps/apple/INSTALL.md" "$packages/"
        python3 "$root/scripts/apple-notices.py" "$platform" "$packages/Notices"
        mkdir "$output"
        mv "$packages"/* "$output/"
        echo "Checked packages: $output"
        ;;
    install)
        device="${1:?Specify a paired device ID}"; shift
        prepare
        build_args=(-project "$project" -scheme Anibel -configuration Debug -destination "id=$device" "$@")
        xcodebuild "${build_args[@]}" build
        xcrun devicectl device install app --device "$device" "$(product_path)"
        ;;
    test)
        prepare
        xcodebuild -project "$project" -scheme Anibel -destination 'platform=macOS' ONLY_ACTIVE_ARCH=YES test "$@"
        ;;
    *) echo 'Usage: scripts/apple.sh prepare | build PLATFORM [Xcode settings] | install DEVICE_ID [Xcode settings] | package PLATFORM [Xcode settings] | test' ;;
esac

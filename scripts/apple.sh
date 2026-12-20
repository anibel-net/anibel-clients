#!/bin/bash
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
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
        version=$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "${app}/$([[ "$platform" == macos ]] && echo Contents/)Info.plist")
        output="$root/artifacts/apple/releases/$version-$platform"
        mkdir -p "$(dirname "$output")"
        mkdir "$output"
        staging="$(mktemp -d "$root/artifacts/apple/package.XXXXXX")"
        cleanup() { case "$staging" in "$root/artifacts/apple/"package.*) rm -rf "$staging" ;; *) echo 'Invalid staging path' >&2 ;; esac; }
        trap cleanup EXIT
        if [[ "$platform" == macos ]]; then
            ditto "$app" "$staging/$bundle"
            ln -s /Applications "$staging/Applications"
            hdiutil create -quiet -volname "$name" -srcfolder "$staging" -format UDZO "$output/$name-$version-macOS-universal.dmg"
            ditto -c -k --keepParent "$app" "$output/$name-$version-macOS-universal.zip"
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
            ditto -c -k --keepParent "$staging/Payload" "$output/$name-$version-$platform-unsigned.ipa"
        fi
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

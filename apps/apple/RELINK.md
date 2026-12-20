# Rebuild the Apple app with a modified subtitle library

Each Apple release includes the app source at its Git tag, the Rust dependency
versions in `Cargo.lock`, the license texts in `Notices.zip` and the library
sources in `Subtitle-sources.zip`. The latter includes the mpvkit build scripts,
a snapshot of BuildShared from the date of the upstream build and the five
library source archives. See `apple-sources.json` for revisions and SHA-256
checksums. FriBidi uses the GNU LGPL 2.1 or later. You can change the library
and relink the app. The license terms are in `License-fribidi.txt`.

1. Check out the matching Apple tag in the Anibel.Net repository. Follow the
   setup in [README.md](README.md), including `bash scripts/apple.sh prepare`.
   This supplies the original static frameworks for the other libraries.
2. Extract the source archives. The libass-build archive includes the upstream
   Makefile and `Sources/BuildScripts/XCFrameworkBuild/main.swift`. The latter
   selects library versions and defines the Meson options. To build from local
   changes, point the relevant library URL and version there to your modified
   Git checkout and tag. You can use the unpacked BuildShared as a local package
   dependency in `Sources/BuildScripts/Package.swift`.
3. On a Mac with Xcode, Meson, Ninja and pkg-config installed, run
   `make build platform=ios,tvos,macos` in libass-build. Include the simulator
   platforms if you also need those slices. Keep the original framework module
   names and architectures. Replace the matching framework under
   `artifacts/apple/subtitles/`, for example `Libfribidi.xcframework`.
4. Build the app from source in Xcode with the Anibel scheme. You can also run
   the command below from the root for a local Mac build. Direct Xcode builds
   use the frameworks on disk. The preparation script can restore upstream
   binaries, so skip it after replacing a framework.

```sh
xcodebuild -project apps/apple/Anibel.xcodeproj -scheme Anibel \
  -configuration Release -destination 'generic/platform=macOS' CODE_SIGN_IDENTITY=- build
```

To deploy a modified build to an iPhone or Apple TV, sign it in Xcode with
your own team. Follow [the device setup instructions](INSTALL.md).

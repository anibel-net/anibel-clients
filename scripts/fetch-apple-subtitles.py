#!/usr/bin/env python3
"""Fetch the five pinned libass frameworks; keep package downloads out of Xcode."""
import hashlib
from pathlib import Path
import shutil
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parent.parent
OUTPUT = ROOT / "artifacts/apple/subtitles"
VERSION = "0.17.5"
# Published by mpvkit/libass-build at e08eb5bb3be5137e845f781dc9477d1843f23261.
ARCHIVES = {
    "Libunibreak": "940d9833cf4477d0a260d9f2b4066125bc0ff7bbc111ac3c90e774765b77a559",
    "Libfreetype": "496ca62488530e14b1e4624d20ee2b237c0bd675cd70c19da578a5768302d02d",
    "Libfribidi": "bc15e097b892f2f90424e4a27ba287070cc2f98a74a4da10e6d2481d15cf5ff9",
    "Libharfbuzz": "aa8e0b9ca0387dac74e3e93c86e34d11982bb013b28022d0e6966a8427a35b2e",
    "Libass": "3f4c576d2818ceb4544aa2a20e1f55846511c5e706fd19adc3ea9fd842270498",
}


def main():
    OUTPUT.mkdir(parents=True, exist_ok=True)
    for name, checksum in ARCHIVES.items():
        destination = OUTPUT / f"{name}.xcframework"
        marker = OUTPUT / f"{name}.sha256"
        if (destination / "Info.plist").is_file() and marker.is_file() and marker.read_text().strip() == checksum:
            continue
        with tempfile.TemporaryDirectory(prefix="fetch-", dir=OUTPUT) as temporary:
            work = Path(temporary)
            archive = work / f"{name}.zip"
            url = f"https://github.com/mpvkit/libass-build/releases/download/{VERSION}/{name}.xcframework.zip"
            subprocess.run(["curl", "--fail", "--location", "--retry", "2", "--max-time", "120", "--silent", "--show-error", "--output", str(archive), url], check=True)
            with archive.open("rb") as stream:
                digest = hashlib.sha256()
                for chunk in iter(lambda: stream.read(1024 * 1024), b""):
                    digest.update(chunk)
                actual = digest.hexdigest()
            if actual != checksum:
                raise RuntimeError(f"Checksum mismatch: {name}")
            subprocess.run(["ditto", "-x", "-k", str(archive), str(work)], check=True)
            source = work / f"{name}.xcframework"
            if not (source / "Info.plist").is_file():
                raise RuntimeError(f"Missing framework: {name}")
            if destination.exists():
                if destination.parent.resolve() != OUTPUT.resolve():
                    raise RuntimeError("Invalid output path")
                shutil.rmtree(destination)
            source.rename(destination)
            marker.write_text(checksum + "\n")
            print(f"Prepared {name} ({VERSION})")


if __name__ == "__main__":
    main()

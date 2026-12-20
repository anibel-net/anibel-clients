#!/usr/bin/env python3
"""Collect checked Apple workflow artifacts in a new GitHub release directory."""
import argparse
import hashlib
import json
from pathlib import Path
import re
import shutil
import subprocess
import tempfile
from zipfile import ZipFile, ZIP_DEFLATED

ROOT = Path(__file__).resolve().parents[1]
APPLE = ROOT / "apps/apple"
ANIME4K_LICENSE = ROOT / "crates/anibel-core/src/application/anime4k/License-Anime4K.txt"
PINS = Path(__file__).with_name("apple-sources.json")
PACKAGES = {
    "ios": ("ios-unsigned.ipa",),
    "tvos": ("tvos-unsigned.ipa",),
    "macos": ("macOS-arm64.dmg", "macOS-arm64.zip", "macOS-x86_64.dmg", "macOS-x86_64.zip"),
}


def version_for(tag):
    config = (APPLE / "Config/Shared.xcconfig").read_text()
    version = re.search(r"^MARKETING_VERSION\s*=\s*(\d+\.\d+\.\d+)$", config, re.M)
    build = re.search(r"^CURRENT_PROJECT_VERSION\s*=\s*(\d+)$", config, re.M)
    if not version or tag != "apple-v" + version[1]:
        raise ValueError("Apple tag must match MARKETING_VERSION")
    if not build:
        raise ValueError("Missing CURRENT_PROJECT_VERSION")
    if not (APPLE / "releases" / (version[1] + ".md")).is_file():
        raise ValueError("Add Belarusian release notes for this version")
    return version[1], build[1]


def checksum(path):
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(block)
    return digest.hexdigest()


def collect_builds(artifacts, output, version, build):
    with ZipFile(output / "Notices.zip", "x", ZIP_DEFLATED) as notices:
        for platform, endings in PACKAGES.items():
            # upload-artifact keeps the directory matched by the wildcard.
            folder = artifacts / f"Anibel.Net-{platform}" / f"{version}-{build}-{platform}"
            sums = (folder / "SHA256SUMS").read_text().splitlines()
            if len(sums) != len(endings) or (folder / "INSTALL.md").read_bytes() != (APPLE / "INSTALL.md").read_bytes():
                raise ValueError(f"Inconsistent {platform} artifact")
            for ending in endings:
                name = f"Anibel.Net-{version}-{ending}"
                package = folder / name
                if package.stat().st_size == 0 or f"{checksum(package)}  ./{name}" not in sums:
                    raise ValueError(f"Invalid package or checksum for {name}")
                shutil.copyfile(package, output / name)
            licenses = folder / "Notices"
            for required in (ROOT / "LICENSE", ROOT / "Cargo.lock", ANIME4K_LICENSE, *(APPLE / "Sources/Notices").glob("*.txt")):
                if (licenses / required.name).read_bytes() != required.read_bytes():
                    raise ValueError(f"Inconsistent {platform} notice {required.name}")
            if not any(path.is_file() for path in (licenses / "cargo").rglob("*")):
                raise ValueError(f"Missing {platform} dependency licenses")
            for path in sorted(licenses.rglob("*")):
                if path.is_file():
                    notices.write(path, platform + "/" + path.relative_to(licenses).as_posix())
    shutil.copyfile(APPLE / "INSTALL.md", output / "INSTALL.md")


def collect_sources(output):
    with tempfile.TemporaryDirectory() as temporary, ZipFile(output / "Subtitle-sources.zip", "x") as archive:
        archive.write(APPLE / "RELINK.md", "RELINK.md")
        archive.write(PINS, PINS.name)
        for repo, (revision, expected) in json.loads(PINS.read_text()).items():
            name = f"{repo.split('/')[-1]}-{revision}.tar.gz"
            path = Path(temporary) / name
            subprocess.run(["curl", "--fail", "--silent", "--show-error", "--location",
                            "--retry", "2", "--max-time", "120", "--output", str(path),
                            f"https://codeload.github.com/{repo}/tar.gz/{revision}"], check=True)
            if checksum(path) != expected:
                raise ValueError(f"Source checksum mismatch for {repo}")
            archive.write(path, name)
            path.unlink()


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("tag")
    parser.add_argument("artifacts", type=Path)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    version, build = version_for(args.tag)
    if args.output.exists() or args.output.is_symlink():
        raise FileExistsError("Release output already exists")
    with tempfile.TemporaryDirectory(dir=args.output.parent) as temporary:
        work = Path(temporary)
        collect_builds(args.artifacts, work, version, build)
        collect_sources(work)
        sums = "".join(f"{checksum(path)}  {path.name}\n" for path in sorted(work.iterdir()))
        (work / "SHA256SUMS").write_text(sums)
        args.output.mkdir()
        for path in work.iterdir():
            path.rename(args.output / path.name)


if __name__ == "__main__":
    main()

"""Collect the licenses for one Apple package from the locked Cargo sources."""
import json
from pathlib import Path
import shutil
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]
APPLE = ROOT / "apps/apple"
TARGETS = {
    "ios": ["aarch64-apple-ios"],
    "tvos": ["aarch64-apple-tvos"],
    "macos": ["aarch64-apple-darwin", "x86_64-apple-darwin"],
}


def dependencies(target):
    data = json.loads(subprocess.check_output([
        "cargo", "metadata", "--locked", "--format-version", "1", "--filter-platform", target
    ], cwd=ROOT))
    packages = {p["id"]: p for p in data["packages"]}
    nodes = {n["id"]: n for n in data["resolve"]["nodes"]}
    pending = [next(key for key, p in packages.items() if p["name"] == "anibel-core")]
    seen = set()
    while pending:
        key = pending.pop()
        if key in seen:
            continue
        seen.add(key)
        if packages[key]["source"]:
            yield packages[key]
        for dep in nodes[key]["deps"]:
            if any(k["kind"] is None for k in dep["dep_kinds"]):
                pending.append(dep["pkg"])


def collect(platform, destination):
    shutil.copytree(APPLE / "Sources/Notices", destination)
    for name in ("LICENSE", "Cargo.lock"):
        shutil.copyfile(ROOT / name, destination / name)
    shutil.copyfile(ROOT / "crates/anibel-core/src/application/anime4k/License-Anime4K.txt", destination / "License-Anime4K.txt")
    crates = {p["id"]: p for target in TARGETS[platform] for p in dependencies(target)}
    for pkg in crates.values():
        name = pkg["name"] + "-" + pkg["version"]
        folder = destination / "cargo" / name
        root = Path(pkg["manifest_path"]).parent
        files = [p for p in root.rglob("*") if p.is_file() and
                 p.name.lower().startswith(("license", "licence", "copying", "notice"))]
        # These four crates ship without the MIT text from their common repository.
        if not files and pkg["repository"] == "https://github.com/graphql-rust/graphql-client":
            folder.mkdir(parents=True)
            shutil.copyfile(APPLE / "Licenses/graphql-client-MIT.txt", folder / "LICENSE-MIT")
            continue
        if not files:
            raise RuntimeError(f"No license text found for {name}")
        for path in files:
            output = folder / path.relative_to(root)
            output.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(path, output)


if __name__ == "__main__":
    collect(sys.argv[1], Path(sys.argv[2]))

#!/usr/bin/env python3
"""Generate network-free Cargo inputs for flatpak-builder from Cargo.lock."""
import json
from pathlib import Path
import sys
import tomllib

ROOT = Path(__file__).resolve().parents[1]
OUTPUT = ROOT / "apps/linux/packaging/cargo-sources.json"


def generate():
    sources = []
    for package in tomllib.loads((ROOT / "Cargo.lock").read_text())['package']:
        if 'source' not in package:
            continue
        if package['source'] != 'registry+https://github.com/rust-lang/crates.io-index':
            raise ValueError(f"Unsupported Cargo source: {package['name']}")
        name, version, checksum = (package[key] for key in ('name', 'version', 'checksum'))
        destination = f"cargo/vendor/{name}-{version}"
        sources.extend([
            {"type": "archive", "archive-type": "tar-gzip",
             "url": f"https://static.crates.io/crates/{name}/{name}-{version}.crate",
             "sha256": checksum, "dest": destination},
            {"type": "inline", "dest": destination,
             "dest-filename": ".cargo-checksum.json",
             "contents": json.dumps({"package": checksum, "files": {}}, separators=(',', ':'))},
        ])
    sources.append({"type": "inline", "dest": "cargo", "dest-filename": "config.toml",
                    "contents": '[source.crates-io]\nreplace-with = "vendored-sources"\n'
                    '[source.vendored-sources]\ndirectory = "/run/build/anibel/cargo/vendor"\n'})
    return json.dumps(sources, indent=2, ensure_ascii=False) + '\n'


if __name__ == '__main__':
    content = generate()
    if '--check' in sys.argv:
        if not OUTPUT.exists() or OUTPUT.read_text(encoding='utf-8') != content:
            sys.exit('Cargo sources are stale. Run python scripts/linux-flatpak-sources.py')
    else:
        OUTPUT.parent.mkdir(parents=True, exist_ok=True)
        OUTPUT.write_text(content, encoding='utf-8', newline='\n')

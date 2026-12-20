#!/usr/bin/env python3
"""Install dependency notices from verified Cargo sources. No network access."""
from pathlib import Path
import shutil
import sys

vendor, destination = map(Path, sys.argv[1:])
destination.mkdir(parents=True, exist_ok=True)
shutil.copyfile('LICENSE', destination / 'LICENSE')
shutil.copyfile('Cargo.lock', destination / 'Cargo.lock')
shutil.copyfile('crates/anibel-core/src/application/anime4k/License-Anime4K.txt', destination / 'License-Anime4K.txt')
for crate in sorted(vendor.iterdir()):
    for source in crate.rglob('*'):
        if source.is_file() and source.name.lower().startswith(('license', 'copying', 'notice')):
            target = destination / 'cargo' / crate.name / source.relative_to(crate)
            target.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(source, target)

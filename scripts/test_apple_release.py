import importlib.util
from pathlib import Path
import shutil
import tempfile
import unittest
from unittest.mock import patch
from zipfile import ZipFile

spec = importlib.util.spec_from_file_location("apple_release", Path(__file__).with_name("apple-release.py"))
release = importlib.util.module_from_spec(spec)
spec.loader.exec_module(release)


class AppleReleaseTests(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)
        self.output = self.root / "release"
        for platform, endings in release.PACKAGES.items():
            folder = self.root / f"Anibel.Net-{platform}" / f"1.2.3-7-{platform}"
            notices = folder / "Notices"
            shutil.copytree(release.APPLE / "Sources/Notices", notices)
            shutil.copy(release.ANIME4K_LICENSE, notices)
            for name in ("LICENSE", "Cargo.lock"):
                shutil.copyfile(release.ROOT / name, notices / name)
            (notices / "cargo/example").mkdir(parents=True)
            (notices / "cargo/example/LICENSE").write_text("test")
            shutil.copyfile(release.APPLE / "INSTALL.md", folder / "INSTALL.md")
            with (folder / "SHA256SUMS").open("w") as sums:
                for ending in endings:
                    package = folder / ("Anibel.Net-1.2.3-" + ending)
                    package.write_bytes(platform.encode())
                    sums.write(f"{release.checksum(package)}  ./{package.name}\n")

    def collect(self):
        with patch.object(release, "collect_sources") as sources, patch.object(
            release, "version_for", return_value=("1.2.3", "7")
        ), patch("sys.argv", ["apple-release.py", "apple-v1.2.3", str(self.root), str(self.output)]):
            sources.side_effect = lambda path: (path / "Subtitle-sources.zip").write_bytes(b"sources")
            release.main()

    def test_collects_all_three_workflow_folders_and_refuses_overwrite(self):
        self.collect()
        sums = (self.output / "SHA256SUMS").read_text().splitlines()
        self.assertEqual(len(sums), 9)
        for arch in ("arm64", "x86_64"):
            for suffix in ("zip", "dmg"):
                self.assertTrue((self.output / f"Anibel.Net-1.2.3-macOS-{arch}.{suffix}").is_file())
        for line in sums:
            digest, name = line.split("  ")
            self.assertEqual(digest, release.checksum(self.output / name))
        with ZipFile(self.output / "Notices.zip") as archive:
            for platform in release.PACKAGES:
                self.assertIn(platform + "/cargo/example/LICENSE", archive.namelist())
        with self.assertRaises(FileExistsError):
            self.collect()

    def test_missing_intel_dmg_leaves_no_release(self):
        next(self.root.glob("Anibel.Net-macos/*/*-x86_64.dmg")).unlink()
        with self.assertRaises(FileNotFoundError):
            self.collect()
        self.assertFalse(self.output.exists())

    def test_corrupt_device_package_leaves_no_release(self):
        next(self.root.glob("Anibel.Net-tvos/*/*.ipa")).write_bytes(b"changed")
        with self.assertRaisesRegex(ValueError, "checksum"):
            self.collect()
        self.assertFalse(self.output.exists())

    def test_inconsistent_notices_leave_no_release(self):
        next(self.root.glob("Anibel.Net-macos/*/Notices/License-fribidi.txt")).write_text("")
        with self.assertRaisesRegex(ValueError, "notice"):
            self.collect()
        self.assertFalse(self.output.exists())

    def test_tag_must_match_version_and_notes(self):
        (self.root / "Config").mkdir()
        (self.root / "Config/Shared.xcconfig").write_text("MARKETING_VERSION = 1.2.3\nCURRENT_PROJECT_VERSION = 7\n")
        with patch.object(release, "APPLE", self.root):
            with self.assertRaisesRegex(ValueError, "MARKETING_VERSION"):
                release.version_for("apple-v1.2.4")
            with self.assertRaisesRegex(ValueError, "notes"):
                release.version_for("apple-v1.2.3")
            (self.root / "releases").mkdir()
            (self.root / "releases/1.2.3.md").write_text("Першы выпуск")
            self.assertEqual(release.version_for("apple-v1.2.3"), ("1.2.3", "7"))


if __name__ == "__main__":
    unittest.main()

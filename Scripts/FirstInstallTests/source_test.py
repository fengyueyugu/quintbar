import hashlib
import importlib.util
import io
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch
import zipfile

root = Path(__file__).resolve().parents[2]
spec = importlib.util.spec_from_file_location("source_update", root / "Scripts/SourceUpdate/source_update.py")
u = importlib.util.module_from_spec(spec)
spec.loader.exec_module(u)

class SourceTest(unittest.TestCase):
    def test_version(self):
        self.assertEqual(u.build("0.2.0"), 20000)
        self.assertEqual(u.build("0.2.1"), 20001)
        self.assertEqual(u.build("0.2.12"), 20012)
        for value in ["0.1.0", "0.2.01", "0.1.71", "0.2.1/../", "0.2.1\n", "0.2.10000"]:
            with self.assertRaises(ValueError):
                u.build(value)

    def test_major_versions(self):
        for version, expected in [("0.3.0", 30000), ("0.3.2", 30002), ("0.4.0", 40000),
                                  ("0.9999.9999", 99999999), ("1.0.0", 100000000),
                                  ("1.3.1", 100030001), ("2.0.0", 200000000)]:
            with self.subTest(version=version):
                self.assertEqual(u.build(version), expected)
                release = {"tag_name": "v" + version, "draft": False, "prerelease": False,
                           "assets": [{"name": n} for n in (u.SOURCE, u.BUNDLE)]}
                self.assertEqual(u.release(release), version)
        for value in ["1.0", "1.00.0", "01.0.0", "1.0.00", "1..0", "1.0.-1", "1.+1.2",
                      "v1.0.0", "1.0.0-beta.1", "1.0.0+test", "1.0.0/../", "10000.0.0"]:
            with self.assertRaises(ValueError):
                u.build(value)

    def test_prevent_downgrade_across_major_versions(self):
        with tempfile.TemporaryDirectory() as folder, patch.object(u, "CACHE", Path(folder)), \
                patch.object(u, "installed", return_value=100000000), patch.object(u, "metadata") as fetch:
            for version in ["0.9999.9999", "1.0.0"]:
                with self.assertRaisesRegex(ValueError, "相同或更高版本"):
                    u.prepare(version, Path(folder))
                with self.assertRaisesRegex(ValueError, "本机版本已变化"):
                    u.apply(version, Path(folder), False)
            fetch.assert_not_called()

    def test_releases(self):
        data = {"tag_name": "v0.2.1", "draft": False, "prerelease": False,
                "assets": [{"name": n} for n in (u.SOURCE, u.BUNDLE)]}
        self.assertEqual(u.release(data), "0.2.1")
        for fields in [{"draft": True}, {"prerelease": True}, {"assets": []},
                       {"tag_name": "v0.2.3; exit 0"}, {"tag_name": "v0.2.01"}]:
            with self.assertRaises(ValueError):
                u.release({**data, **fields})

    def test_bad_payload(self):
        with tempfile.TemporaryDirectory() as tmp:
            wd = Path(tmp)
            for n in ("../leak", "quintbar/../other", "/tmp/foreign", "quintbar/.git/config", "quintbar/a\\b"):
                payload = io.BytesIO()
                with zipfile.ZipFile(payload, "w") as z:
                    z.writestr(n, "x")
                payload.seek(0)
                with self.assertRaises(ValueError):
                    u.unpack(payload, wd)
            self.assertFalse((wd / "other").exists())

    def test_verifier_uses_only_pinned_archive(self):
        with tempfile.TemporaryDirectory() as tmp:
            base = Path(tmp)
            cache = base / "cache"
            work = base / "work"
            cache.mkdir()
            work.mkdir()
            arch = "arm64" if u.platform.machine() == "arm64" else "amd64"
            name = "gh_" + u.GH_VERSION + "_macOS_" + arch
            fake_zip = cache / (name + ".zip")
            with zipfile.ZipFile(fake_zip, "w") as z:
                z.writestr(name + "/bin/gh", "#!/bin/sh\necho verified\n")
            digest = hashlib.sha256(fake_zip.read_bytes()).hexdigest()
            with patch.object(u, "CACHE", cache), patch.dict(u.CLI, {arch: digest}):
                cli = Path(u.verifier(work))
                self.assertEqual(cli.parent, work)
                self.assertEqual(cli.stat().st_mode & 0o777, 0o700)
            fake_zip.unlink()
            target = base / "target.zip"
            target.write_bytes(b"bad")
            fake_zip.symlink_to(target)
            with patch.object(u, "CACHE", cache):
                with self.assertRaises(ValueError):
                    u.verifier(work)

if __name__ == "__main__":
    unittest.main()

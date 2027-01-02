import hashlib
import tempfile
import unittest
from pathlib import Path

from scripts import desktop_manifest


class DesktopManifest(unittest.TestCase):
    def test_bundle_and_deploy_offer_schema_carries_previous_and_package_identity(self):
        with tempfile.TemporaryDirectory() as directory:
            files = []
            for platform, suffix in (("mac", "mac.zip"), ("windows", "windows-x86_64.zip"), ("linux", "linux-x86_64.tar.gz")):
                name = "neon-brass-0.2.0-%s" % suffix
                (Path(directory) / name).write_bytes((platform + " bytes").encode())
                files.append(platform + "=" + name)
            bundled = desktop_manifest.bundle_manifest(directory, "0.2.0", "abc123", "4.7.2", "0.1.9", files,
                                                       built_at="2027-01-02T00:00:00Z")
            self.assertEqual(bundled["previous"], "0.1.9")
            self.assertEqual(set(bundled["files"]), {"mac", "windows", "linux"})
            self.assertEqual(bundled["files"]["mac"]["sha256"], hashlib.sha256(b"mac bytes").hexdigest())
            published = desktop_manifest.published_manifest(bundled, "latest", "0.1.9", published_at="2027-01-02T00:01:00Z")
            self.assertEqual(published["previous"], "0.1.9")
            for platform, file in published["files"].items():
                self.assertEqual(file["key"], "desktop/0.2.0/" + file["name"])
                self.assertEqual(file["url"], "/download/files/0.2.0/" + file["name"])
                self.assertEqual(file["download"], "/download/" + platform)


if __name__ == "__main__":
    unittest.main()

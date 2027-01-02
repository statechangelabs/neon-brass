import hashlib
import unittest

from scripts import desktop_update_test as dut
from scripts import update_offer


class DesktopUpdateOffer(unittest.TestCase):
    def test_local_server_preserves_full_signed_offer_and_overrides_only_package_bytes(self):
        private, public = dut.make_loopback_test_key()
        files = {}
        for platform, suffix in (("mac", "mac.zip"), ("windows", "windows-x86_64.zip"), ("linux", "linux-x86_64.tar.gz")):
            name = "neon-brass-0.2.0-%s" % suffix
            files[platform] = {"name": name, "size": 1234, "sha256": hashlib.sha256(platform.encode()).hexdigest(),
                               "url": "/download/files/0.2.0/" + name}
        original = dut.sign_test_offer({"version": "0.2.0", "files": files}, private)
        self.assertTrue(update_offer.verify_offer(original, {"release": public})["ok"])
        site = dut.Site()
        try:
            dut.serve(site, original, "mac", b"the signed package bytes")
            self.assertEqual(site.manifest, original)
            self.assertEqual(set(site.manifest["files"]), {"mac", "windows", "linux"})
            path = site.manifest["files"]["mac"]["url"]
            self.assertEqual(site.files[path], b"the signed package bytes")
            self.assertEqual(site.manifest["signature"], original["signature"])
        finally:
            site.close()


if __name__ == "__main__":
    unittest.main()

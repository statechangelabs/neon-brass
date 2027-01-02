import hashlib
import os
import unittest
from unittest import mock

from scripts import desktop_update_test as dut
from scripts import update_offer


class DesktopUpdateOffer(unittest.TestCase):
    def test_test_fixture_signing_preserves_real_signatures_and_skips_previews(self):
        files = {}
        for platform, suffix in (("mac", "mac.zip"), ("windows", "windows-x86_64.zip"), ("linux", "linux-x86_64.tar.gz")):
            name = "neon-brass-0.2.0-%s" % suffix
            files[platform] = {"name": name, "size": 1234, "sha256": hashlib.sha256(platform.encode()).hexdigest(),
                               "url": "/download/files/0.2.0/" + name}
        new = {"version": "0.2.0", "files": files}
        current = {"version": "0.1.9", "files": {p: dict(f, name=f["name"].replace("0.2.0", "0.1.9"),
                                                          url=f["url"].replace("0.2.0", "0.1.9")) for p, f in files.items()}}
        signed_new, signed_current, test_pin = dut.prepare_local_offers(new, current)
        self.assertTrue(test_pin)
        self.assertTrue(update_offer.verify_offer(signed_new, {"release": test_pin})["ok"])
        self.assertTrue(update_offer.verify_offer(signed_current, {"release": test_pin})["ok"])

        supplied_private, supplied_public = dut.make_loopback_test_key()
        supplied = dut.sign_test_offer(new, supplied_private)
        supplied_current = dut.sign_test_offer(current, supplied_private)
        preserved_new, preserved_current, no_test_pin = dut.prepare_local_offers(supplied, supplied_current)
        self.assertEqual(preserved_new, supplied)
        self.assertEqual(preserved_current, supplied_current)
        self.assertEqual(no_test_pin, "")
        self.assertTrue(update_offer.verify_offer(preserved_new, {"release": supplied_public})["ok"])
        self.assertTrue(update_offer.verify_offer(preserved_current, {"release": supplied_public})["ok"])

        dated_current = {"version": "2027.01.02-0752df8", "files": {}}
        for platform, file in current["files"].items():
            dated_name = file["name"].replace("0.1.9", dated_current["version"])
            dated_current["files"][platform] = dict(file, name=dated_name,
                                                     url="/download/files/%s/%s" % (dated_current["version"], dated_name))
        latest_fixture = {"version": dut.TEST_UPDATE_VERSION, "files": {}}
        for platform, file in new["files"].items():
            latest_name = file["name"].replace("0.2.0", latest_fixture["version"])
            latest_fixture["files"][platform] = dict(file, name=latest_name,
                                                      url="/download/files/%s/%s" % (latest_fixture["version"], latest_name))
        latest_signed, dated_signed, dated_pin = dut.prepare_local_offers(latest_fixture, dated_current)
        self.assertTrue(dated_pin)
        self.assertTrue(update_offer.verify_offer(latest_signed, {"release": dated_pin})["ok"])
        self.assertTrue(update_offer.verify_offer(dated_signed, {"release": dated_pin})["ok"])

        semver_preview = {"version": "0.1.21-preview.0752df8", "files": {}}
        for platform, file in current["files"].items():
            preview_name = file["name"].replace("0.1.9", semver_preview["version"])
            semver_preview["files"][platform] = dict(file, name=preview_name,
                                                      url="/download/files/%s/%s" % (semver_preview["version"], preview_name))
        signed_preview = dut.sign_test_offer(semver_preview, supplied_private)
        self.assertTrue(update_offer.verify_offer(signed_preview, {"release": supplied_public})["ok"])
        paired_new, paired_current, preview_pin = dut.prepare_local_offers(new, semver_preview)
        self.assertTrue(paired_new["signature"])
        self.assertTrue(paired_current["signature"])
        self.assertTrue(update_offer.verify_offer(paired_current, {"release": preview_pin})["ok"])

        preview = dict(new, version="0.2.0-preview.abc")
        with mock.patch.object(update_offer, "sign_offer", side_effect=AssertionError("previews are not signed")) as signer:
            with self.assertRaisesRegex(ValueError, "supported versions"):
                dut.prepare_local_offers(preview, current)
        signer.assert_not_called()

        free_text_current = {"version": "preview"}
        candidate, no_current, free_text_pin = dut.prepare_local_offers(new, free_text_current, include_current=False)
        self.assertIsNone(no_current)
        self.assertTrue(free_text_pin)
        self.assertTrue(update_offer.verify_offer(candidate, {"release": free_text_pin})["ok"])

    def test_supplied_signed_fixtures_ignore_ambient_update_overrides(self):
        with mock.patch.dict(os.environ, {"NB_UPDATE_URL": "http://127.0.0.1:1/ambient", "NB_UPDATE_TEST_PUBLIC_KEY": "ambient"}):
            env = dut.update_test_environment("http://127.0.0.1:18181/download/latest.json", inherited=os.environ)
            self.assertEqual(env["NB_UPDATE_URL"], "http://127.0.0.1:18181/download/latest.json")
            self.assertNotIn("NB_UPDATE_TEST_PUBLIC_KEY", env)
            no_update_env = dut.update_test_environment(inherited=os.environ)
            self.assertNotIn("NB_UPDATE_URL", no_update_env)
            self.assertNotIn("NB_UPDATE_TEST_PUBLIC_KEY", no_update_env)
            generated_test_env = dut.update_test_environment("http://127.0.0.1:18181/download/latest.json", "fixture pin", os.environ)
            self.assertEqual(generated_test_env["NB_UPDATE_TEST_PUBLIC_KEY"], "fixture pin")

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

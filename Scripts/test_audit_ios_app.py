"""Exercise the packaged keyboard gate with a small ad hoc signed app on macOS."""

import plistlib
import subprocess
import tempfile
import unittest
from pathlib import Path

from audit_ios_app import HOST_ID, LEXICONS, ROOT, SOURCE, audit, versions


class DistributionTests(unittest.TestCase):
    def setUp(self):
        scratch = ROOT / ".scratch"
        scratch.mkdir(exist_ok=True)
        directory = tempfile.TemporaryDirectory(dir=scratch)
        self.addCleanup(directory.cleanup)
        self.app = Path(directory.name) / "SussurroIOS.app"
        self.keyboard = self.app / "PlugIns/SussurroKeyboard.appex"
        self.keyboard.mkdir(parents=True)
        for bundle in (self.app, self.keyboard):
            info = dict(versions(), CFBundleExecutable=bundle.stem, CFBundleIdentifier=HOST_ID,
                        CFBundlePackageType="APPL")
            if bundle == self.keyboard:
                info.update(CFBundleIdentifier=HOST_ID + ".keyboard", CFBundlePackageType="XPC!",
                            NSExtension={"NSExtensionPointIdentifier": "com.apple.keyboard-service"})
            (bundle / "Info.plist").write_bytes(plistlib.dumps(info))
            subprocess.run(["cp", "-c", "/usr/bin/true", bundle / bundle.stem], check=True)
        for name in LEXICONS:
            subprocess.run(["cp", "-c", SOURCE / name, self.keyboard / name], check=True)
        for name in ("PrivacyInfo.xcprivacy", "en.lproj/InfoPlist.strings", "pt-BR.lproj/InfoPlist.strings"):
            path = self.keyboard / name
            path.parent.mkdir(exist_ok=True)
            path.write_bytes(plistlib.dumps({"test": "fixture"}))

    def sign(self):
        for bundle in (self.keyboard, self.app):
            subprocess.run(["codesign", "--force", "--sign", "-", bundle], check=True)

    def test_clean_then_tampered(self):
        self.sign()
        audit(self.app)
        (self.keyboard / "PrivacyInfo.xcprivacy").write_bytes(b"modified")
        with self.assertRaises(subprocess.CalledProcessError):
            audit(self.app)

    def test_missing_keyboard(self):
        self.keyboard.rename(self.keyboard.with_suffix(".absent"))
        with self.assertRaisesRegex(ValueError, "Missing keyboard"):
            audit(self.app)

    def test_diagnostics(self):
        for name in ("SussurroKeyboard.debug.dylib", "SussurroKeyboard"):
            with self.subTest(name=name):
                path = self.keyboard / name
                path.write_bytes(b"\x00SUSDIAG\x00")
                with self.assertRaisesRegex(ValueError, "diagnostics-marked"):
                    audit(self.app)
                path.unlink()

    def test_stale_dictionary(self):
        (self.keyboard / LEXICONS[0]).write_bytes(b"old")
        with self.assertRaisesRegex(ValueError, "Stale or corrupt"):
            audit(self.app)

    def test_stale_version(self):
        path = self.keyboard / "Info.plist"
        info = plistlib.loads(path.read_bytes())
        info["CFBundleVersion"] = "stale"
        path.write_bytes(plistlib.dumps(info))
        with self.assertRaisesRegex(ValueError, "CFBundleVersion"):
            audit(self.app)

    def test_store_version_requires_matching_host_and_keyboard(self):
        for bundle in (self.app, self.keyboard):
            path = bundle / "Info.plist"
            info = plistlib.loads(path.read_bytes())
            info["CFBundleShortVersionString"] = "1.0"
            path.write_bytes(plistlib.dumps(info))
            if bundle == self.app:
                with self.assertRaisesRegex(ValueError, "SussurroKeyboard.appex: expected CFBundleShortVersionString"):
                    audit(self.app, app_store=True)
        self.sign()
        audit(self.app, app_store=True)
        with self.assertRaisesRegex(ValueError, "SussurroIOS.app: expected CFBundleShortVersionString"):
            audit(self.app)


if __name__ == "__main__":
    unittest.main()

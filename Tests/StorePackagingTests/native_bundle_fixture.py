"""Small native app fixture: no real build, signing identity or device access."""

from pathlib import Path
import plistlib
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[2]


class NativeBundleTestCase(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.app = Path(self.temp.name) / "Candidate.app"
        self.main = self.app / "Contents/MacOS/TravelMediaManager"
        self.main.parent.mkdir(parents=True)
        self.main.write_bytes(b"\xcf\xfa\xed\xfe" + b"fixture")
        self.resources = self.app / "Contents/Resources"
        licenses = self.resources / "Licenses"
        licenses.mkdir(parents=True)
        self.info = plistlib.loads((ROOT / "packaging/Info.plist").read_bytes())
        self.write_info()
        (self.resources / "PrivacyInfo.xcprivacy").write_bytes((ROOT / "packaging/PrivacyInfo.xcprivacy").read_bytes())
        (self.resources / "AppIcon.icns").write_bytes(b"fixture icon")
        (self.resources / "offline-cities.txt").write_bytes(b"fixture offline city index\n")
        for name in ("LICENSE", "NOTICE", "THIRD_PARTY_NOTICES.md"):
            (licenses / name).write_text("fixture notice\n")
        self.expected = plistlib.loads((ROOT / "packaging/store-app.entitlements").read_bytes())
        self.write_entitlements()

    def write_info(self):
        (self.app / "Contents/Info.plist").write_bytes(plistlib.dumps(self.info))

    def write_entitlements(self):
        (self.resources / "StoreBuildEntitlements.plist").write_bytes(plistlib.dumps(self.expected))

    def add_file(self, name, content=b"fixture"):
        path = self.app / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(content)
        return path

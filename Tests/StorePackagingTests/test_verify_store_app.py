import importlib.util
from pathlib import Path
import unittest
from unittest.mock import patch

from native_bundle_fixture import NativeBundleTestCase, ROOT


SPEC = importlib.util.spec_from_file_location("verify_store_app", ROOT / "scripts/verify-store-app.py")
VERIFY = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(VERIFY)


class StorePackagingTests(NativeBundleTestCase):
    def entitlements(self, path):
        return self.expected if path in (self.app, self.main) else {}

    def run_verification(self, entitlements=None):
        with patch.object(VERIFY, "codesign", return_value=b""), \
             patch.object(VERIFY, "developer_identity", return_value=("TEAM", "Developer ID Application: Test")), \
             patch.object(VERIFY, "entitlements", side_effect=entitlements or self.entitlements):
            return VERIFY.verify(self.app, self.expected)

    def test_native_app_needs_only_main_executable(self):
        self.assertEqual(self.run_verification(), 1)

    def test_candidate_metadata(self):
        self.assertEqual(self.info["CFBundleShortVersionString"], "0.3.2")
        self.assertEqual(self.info["CFBundleVersion"], "13")
        self.assertEqual(self.info["LSMinimumSystemVersion"], "14.0")
        self.assertEqual(set(self.expected), {
            "com.apple.security.app-sandbox",
            "com.apple.security.files.user-selected.read-write",
            "com.apple.security.network.client",
            "com.apple.security.device.usb",
            "com.apple.security.personal-information.photos-library",
        })

    def test_rejects_missing_public_permissions(self):
        original = self.expected.copy()
        for name in original:
            with self.subTest(entitlement=name):
                self.expected = {key: value for key, value in original.items() if key != name}
                with self.assertRaisesRegex(ValueError, "Missing required main entitlement"):
                    self.run_verification()

    def test_rejects_sandbox_and_runtime_exceptions_even_in_requested_config(self):
        for name, value in {
            "com.apple.security.temporary-exception.sbpl": ["(allow network-outbound)"],
            "com.apple.security.temporary-exception.files.absolute-path.read-only": ["/private/var/run/"],
            "com.apple.security.cs.disable-library-validation": True,
            "com.apple.security.inherit": True,
            "com.apple.security.get-task-allow": True,
        }.items():
            with self.subTest(entitlement=name):
                self.expected[name] = value
                self.write_entitlements()
                with self.assertRaisesRegex(ValueError, "Unsupported main entitlement"):
                    self.run_verification()
                del self.expected[name]

    def test_rejects_changed_signature_permissions(self):
        for changed in (self.app, self.main):
            with self.subTest(path=changed):
                def grants(path):
                    return {**self.expected, "com.apple.security.temporary-exception.sbpl": []} if path == changed else self.entitlements(path)
                with self.assertRaisesRegex(ValueError, "Main signature entitlements differ"):
                    self.run_verification(grants)

    def test_rejects_old_helpers_and_python_payloads(self):
        for name in (
            "Contents/Helpers/USBHelper.app/Contents/MacOS/iphone-usb-helper",
            "Contents/Resources/USBHelper/iphone-usb-helper",
            "Contents/Frameworks/Python.framework/Python",
            "Contents/Resources/base_library.zip",
            "Contents/Resources/renamed-runtime.dat",
            "Contents/Resources/iphone_usb_helper.py",
        ):
            with self.subTest(name=name):
                path = self.add_file(name)
                with self.assertRaisesRegex(ValueError, "Unexpected native app payload"):
                    self.run_verification()
                path.unlink()
                parent = path.parent
                while parent not in (self.resources, self.app / "Contents"):
                    parent.rmdir()
                    parent = parent.parent

    def test_rejects_extra_macho_disguised_as_resource(self):
        (self.resources / "AppIcon.icns").write_bytes(b"\xcf\xfa\xed\xfe" + b"renamed helper")
        with self.assertRaisesRegex(ValueError, "only its main Mach-O"):
            self.run_verification()

    def test_rejects_non_macho_main(self):
        self.main.write_text("not executable code")
        with self.assertRaisesRegex(ValueError, "only its main Mach-O"):
            self.run_verification()

    def test_rejects_missing_main(self):
        self.main.unlink()
        with self.assertRaisesRegex(ValueError, "Required native app file is missing"):
            self.run_verification()

    def test_rejects_external_symlink(self):
        external = Path(self.temp.name) / "outside"
        external.write_text("outside")
        (self.resources / "link").symlink_to(external)
        with self.assertRaisesRegex(ValueError, "Symbolic link leaves the app"):
            self.run_verification()

    def test_rejects_internal_payload_alias(self):
        (self.resources / "alias").symlink_to(self.main)
        with self.assertRaisesRegex(ValueError, "Unexpected native app payload"):
            self.run_verification()

    def test_rejects_missing_privacy_manifest(self):
        (self.resources / "PrivacyInfo.xcprivacy").unlink()
        with self.assertRaisesRegex(ValueError, "Required native app file is missing"):
            self.run_verification()

    def test_rejects_stale_entitlement_record(self):
        self.expected.pop("com.apple.security.device.usb")
        self.write_entitlements()
        self.expected["com.apple.security.device.usb"] = True
        with self.assertRaisesRegex(ValueError, "Bundled entitlement record differs"):
            self.run_verification()

    def test_rejects_system_versions_before_usb_sandbox_support(self):
        for minimum in ("13.0", "13.6.9", "invalid", 14):
            with self.subTest(minimum=minimum):
                self.info["LSMinimumSystemVersion"] = minimum
                self.write_info()
                with self.assertRaisesRegex(ValueError, "macOS 14.0 or later"):
                    self.run_verification()

    def test_rejects_missing_camera_purpose_string(self):
        self.info.pop("NSCameraUsageDescription")
        self.write_info()
        with self.assertRaisesRegex(ValueError, "NSCameraUsageDescription"):
            self.run_verification()

    def test_does_not_ignore_signature_failure(self):
        with patch.object(VERIFY, "codesign", side_effect=ValueError("invalid signature")):
            with self.assertRaisesRegex(ValueError, "invalid signature"):
                VERIFY.verify(self.app, self.expected)

    def test_rejects_mixed_signing_teams(self):
        with patch.object(VERIFY, "codesign", return_value=b""), \
             patch.object(VERIFY, "entitlements", side_effect=self.entitlements), \
             patch.object(VERIFY, "developer_identity", side_effect=lambda path: ("OTHER" if path == self.main else "TEAM", "Developer ID Application: Test")):
            with self.assertRaisesRegex(ValueError, "different signing team"):
                VERIFY.verify(self.app, self.expected)

    def test_developer_identity_requires_runtime_and_timestamp(self):
        valid = "TeamIdentifier=ABCDE12345\nAuthority=Developer ID Application: Test\nflags=0x10000(runtime)\nTimestamp=fixture\n"
        verifier = VERIFY._signature_verifier
        with patch.object(verifier, "codesign", return_value=valid):
            self.assertEqual(verifier.identity(self.main), ("ABCDE12345", "Developer ID Application: Test"))
        for details, message in (
            (valid.replace("0x10000", "0x0"), "hardened runtime is missing"),
            (valid.replace("Timestamp=fixture\n", ""), "secure timestamp is missing"),
        ):
            with self.subTest(message=message), patch.object(verifier, "codesign", return_value=details):
                with self.assertRaisesRegex(ValueError, message):
                    verifier.identity(self.main)


if __name__ == "__main__":
    unittest.main()

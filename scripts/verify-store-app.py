#!/usr/bin/env python3
"""Check the local sandbox candidate, not App Store acceptance or distribution signing."""

import argparse
import importlib.util
from pathlib import Path
import plistlib
import re
import subprocess
import sys


MACHO_MAGICS = {
    b"\xfe\xed\xfa\xce", b"\xce\xfa\xed\xfe",
    b"\xfe\xed\xfa\xcf", b"\xcf\xfa\xed\xfe",
    b"\xca\xfe\xba\xbe", b"\xbe\xba\xfe\xca",
    b"\xca\xfe\xba\xbf", b"\xbf\xba\xfe\xca",
}
MAIN_ENTITLEMENTS = {
    "com.apple.security.app-sandbox": True,
    "com.apple.security.files.user-selected.read-write": True,
    "com.apple.security.network.client": True,
    "com.apple.security.device.usb": True,
    "com.apple.security.personal-information.photos-library": True,
}
IDENTITY_ENTITLEMENTS = {"com.apple.application-identifier", "com.apple.developer.team-identifier"}
# The native target has no embedded frameworks, helpers or runtime archives.
# Keep an explicit resource list so a renamed legacy payload cannot slip past
# a filename blacklist. Add future app resources here only after reviewing them.
REQUIRED_FILES = {
    "Contents/Info.plist", "Contents/MacOS/TravelMediaManager",
    "Contents/Resources/AppIcon.icns", "Contents/Resources/PrivacyInfo.xcprivacy",
    "Contents/Resources/StoreBuildEntitlements.plist",
    "Contents/Resources/offline-cities.txt",
    "Contents/Resources/Licenses/LICENSE", "Contents/Resources/Licenses/NOTICE",
    "Contents/Resources/Licenses/THIRD_PARTY_NOTICES.md",
}
OPTIONAL_FILES = {"Contents/_CodeSignature/CodeResources", "Contents/embedded.provisionprofile"}
_signature_spec = importlib.util.spec_from_file_location(
    "travel_signature_verifier", Path(__file__).with_name("verify-app-signature.py"))
_signature_verifier = importlib.util.module_from_spec(_signature_spec)
_signature_spec.loader.exec_module(_signature_verifier)
developer_identity = _signature_verifier.identity
DEVELOPER_ID_REQUIREMENT = _signature_verifier.DEVELOPER_ID_REQUIREMENT


def codesign(*arguments):
    result = subprocess.run(["/usr/bin/codesign", *map(str, arguments)], capture_output=True)
    if result.returncode:
        raise ValueError(result.stderr.decode(errors="replace").strip())
    return result.stdout


def entitlements(path):
    raw = codesign("--display", "--entitlements", ":-", path)
    return plistlib.loads(raw) if raw.strip() else {}


def macho_files(app):
    binaries = []
    boundary = app.resolve(strict=True)
    for path in app.rglob("*"):
        if path.is_symlink():
            target = path.resolve(strict=True)
            if not target.is_relative_to(boundary):
                raise ValueError(f"Symbolic link leaves the app: {path}")
        elif path.is_file():
            with path.open("rb") as stream:
                if stream.read(4) in MACHO_MAGICS:
                    binaries.append(path)
    return sorted(binaries)


def validate_entitlements(expected, allow_identity=False):
    if not isinstance(expected, dict):
        raise ValueError("Expected an entitlement dictionary")
    for required in MAIN_ENTITLEMENTS:
        if expected.get(required) is not True:
            raise ValueError(f"Missing required main entitlement: {required}")
    allowed = set(MAIN_ENTITLEMENTS) | (IDENTITY_ENTITLEMENTS if allow_identity else set())
    unexpected = set(expected) - allowed
    if unexpected:
        raise ValueError("Unsupported main entitlement (no sandbox/runtime exceptions): " + ", ".join(sorted(unexpected)))
    claims = IDENTITY_ENTITLEMENTS & set(expected)
    if claims:
        team = expected.get("com.apple.developer.team-identifier", "")
        if (claims != IDENTITY_ENTITLEMENTS or not isinstance(team, str) or not re.fullmatch(r"[A-Z0-9]{10}", team)
                or expected["com.apple.application-identifier"] != f"{team}.io.github.waton1990.travel-media-manager"):
            raise ValueError("Invalid distribution identity entitlements")


def validate_payload(app, expected, allow_identity=False):
    """Verify the native layout independently of Developer ID or Store signing."""
    validate_entitlements(expected, allow_identity)
    binaries = macho_files(app)  # Also reject links that leave the bundle.
    allowed_files = REQUIRED_FILES | OPTIONAL_FILES
    allowed_directories = {str(parent) for name in allowed_files for parent in Path(name).parents if str(parent) != "."}
    for path in app.rglob("*"):
        name = path.relative_to(app).as_posix()
        if (path.is_symlink() or (path.is_dir() and name not in allowed_directories)
                or (not path.is_dir() and name not in allowed_files)):
            raise ValueError(f"Unexpected native app payload (legacy helpers/runtimes are not permitted): {name}")
    for name in sorted(REQUIRED_FILES):
        if not (app / name).is_file():
            raise ValueError(f"Required native app file is missing: {name}")
    with (app / "Contents/Info.plist").open("rb") as stream:
        info = plistlib.load(stream)
    with (app / "Contents/Resources/PrivacyInfo.xcprivacy").open("rb") as stream:
        privacy = plistlib.load(stream)
    if not isinstance(privacy, dict) or privacy.get("NSPrivacyTracking") is not False:
        raise ValueError("Expected the non-tracking privacy manifest")
    if not isinstance(privacy.get("NSPrivacyAccessedAPITypes"), list):
        raise ValueError("Privacy manifest is missing required-reason API declarations")
    if info.get("CFBundleIdentifier") != "io.github.waton1990.travel-media-manager":
        raise ValueError("Unexpected application bundle identifier")
    if info.get("CFBundleExecutable") != "TravelMediaManager":
        raise ValueError("Unexpected application executable")
    minimum = info.get("LSMinimumSystemVersion", "")
    if not isinstance(minimum, str) or not re.fullmatch(r"\d+\.\d+(?:\.\d+)?", minimum) or tuple(map(int, minimum.split("."))) < (14, 0):
        raise ValueError("Native USB sandbox requires macOS 14.0 or later")
    if not isinstance(info.get("NSCameraUsageDescription"), str) or not info["NSCameraUsageDescription"].strip():
        raise ValueError("Expected a nonempty NSCameraUsageDescription")
    configured = plistlib.loads((app / "Contents/Resources/StoreBuildEntitlements.plist").read_bytes())
    if configured != expected:
        raise ValueError("Bundled entitlement record differs from the requested configuration")
    main = app / "Contents/MacOS/TravelMediaManager"
    if binaries != [main]:
        raise ValueError("Native app must contain only its main Mach-O executable")
    return main, binaries


def verify(app, expected):
    main, binaries = validate_payload(app, expected)
    codesign("--verify", "--deep", "--strict", "--test-requirement", DEVELOPER_ID_REQUIREMENT, app)
    expected_identity = developer_identity(app)
    if entitlements(app) != expected or entitlements(main) != expected:
        raise ValueError("Main signature entitlements differ from the requested configuration")
    for path in binaries:
        codesign("--verify", "--strict", "--all-architectures", "--test-requirement", DEVELOPER_ID_REQUIREMENT, path)
        if developer_identity(path) != expected_identity:
            raise ValueError(f"Bundled code has a different signing team or identity: {path.relative_to(app)}")
        actual = entitlements(path)
        if actual != expected:
            raise ValueError(f"Unexpected code entitlements: {path.relative_to(app)}")
    return len(binaries)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("app", type=Path)
    parser.add_argument("--entitlements", type=Path,
                        default=Path(__file__).resolve().parent.parent / "packaging/store-app.entitlements")
    args = parser.parse_args()
    app = args.app.resolve(strict=True)
    if not app.is_dir() or app.suffix != ".app":
        raise ValueError("Expected an application bundle")
    with args.entitlements.open("rb") as stream:
        expected = plistlib.load(stream)
    count = verify(app, expected)
    print(f"PASS: local sandbox candidate and {count} Mach-O signatures/entitlements verified (same Developer ID, runtime, timestamps).")
    print("This check does not prove sandbox runtime behavior, distribution signing, or App Review acceptance.")


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, KeyError, plistlib.InvalidFileException) as error:
        print(f"Store candidate verification failed: {error}", file=sys.stderr)
        sys.exit(1)

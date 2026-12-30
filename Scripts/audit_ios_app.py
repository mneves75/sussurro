#!/usr/bin/env python3
"""Inspect the signed .app inside an unpacked IPA's Payload, or a simulator build."""

import argparse
import plistlib
import subprocess
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SOURCE = ROOT / "ios/SussurroKeyboard"
HOST_ID = "dev.mneves.Sussurro.ios"
LEXICONS = ("Lexicon-en.txt", "Lexicon-pt_br.txt")


def versions():
    settings = dict(line.split("=", 1) for line in (ROOT / "version.env").read_text().splitlines()
                    if line.startswith(("MARKETING_VERSION=", "BUILD_NUMBER=")))
    return {"CFBundleShortVersionString": settings["MARKETING_VERSION"],
            "CFBundleVersion": settings["BUILD_NUMBER"]}


def verified_info(bundle, identifier, version):
    info = plistlib.loads((bundle / "Info.plist").read_bytes())
    for key, expected in {**version, "CFBundleIdentifier": identifier}.items():
        if info.get(key) != expected:
            raise ValueError(f"{bundle.name}: expected {key}={expected}")
    return info


def audit(app, *, app_store=False):
    keyboard = app / "PlugIns/SussurroKeyboard.appex"
    if not keyboard.is_dir():
        raise ValueError(f"Missing keyboard in {app}")
    version = versions()
    if app_store:
        version["CFBundleShortVersionString"] = "1.0"
    verified_info(app, HOST_ID, version)
    info = verified_info(keyboard, HOST_ID + ".keyboard", version)
    if info.get("NSExtension", {}).get("NSExtensionPointIdentifier") != "com.apple.keyboard-service":
        raise ValueError("Incorrect keyboard extension point")
    if info.get("CFBundleExecutable") != "SussurroKeyboard":
        raise ValueError("Incorrect keyboard executable")
    # Debug builds can move the implementation out of the executable into a dylib.
    for binary in [keyboard / info["CFBundleExecutable"], *keyboard.glob("*.dylib")]:
        contents = binary.read_bytes()
        if not contents or b"SUSDIAG" in contents:
            raise ValueError(f"Empty or diagnostics-marked keyboard binary: {binary.name}")

    for name in LEXICONS:
        data = (keyboard / name).read_bytes()
        if not data or data != (SOURCE / name).read_bytes():
            raise ValueError(f"Stale or corrupt keyboard resource: {name}")
    for name in ("PrivacyInfo.xcprivacy", "en.lproj/InfoPlist.strings", "pt-BR.lproj/InfoPlist.strings"):
        if not (keyboard / name).read_bytes():
            raise ValueError(f"Empty keyboard resource: {name}")
    for bundle in (keyboard, app):
        subprocess.run(["codesign", "--verify", "--deep", "--strict", str(bundle)], check=True)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("app", type=Path)
    parser.add_argument("--app-store", action="store_true",
                        help="Expect App Store version 1.0 and the source build number on both bundles")
    args = parser.parse_args()
    try:
        audit(args.app, app_store=args.app_store)
    except (OSError, ValueError, plistlib.InvalidFileException, subprocess.CalledProcessError) as error:
        parser.error(str(error))
    print(f"Verified host and embedded keyboard signatures, versions, resources and diagnostics: {args.app}")

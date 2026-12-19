#!/usr/bin/env python3
"""Run the native lock view, real sandbox KeyStore, and VaultStore in an isolated directory."""
from pathlib import Path
import platform
import shutil
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
WORK = ROOT / ".build/LockScreenTests"
FIXTURES = ROOT / "script/lock-screen-tests"
STAGE = WORK / "source"
APP = STAGE / "Underpleat"


def prepare():
    if STAGE.exists():
        shutil.rmtree(STAGE)
    STAGE.mkdir(parents=True)
    for name in ("Underpleat", "Underpleat.xcodeproj"):
        shutil.copytree(ROOT / name, STAGE / name, ignore=shutil.ignore_patterns("xcuserdata"))
    shutil.copy2(ROOT / "Underpleat.xcconfig", STAGE)
    shutil.copy2(FIXTURES / "LockScreenChecks.swift", APP / "App/UnderpleatApp.swift")
    (APP / "Services/ExpiryNotifications.swift").write_text(
        "final class ExpiryNotifications { func sync(_ cards: [Card]) {} }\n"
    )


def run():
    prepare()
    products = WORK / "products"
    subprocess.run([
        "xcodebuild", "-quiet", "-project", str(STAGE / "Underpleat.xcodeproj"),
        "-scheme", "Underpleat", "-configuration", "Debug", "-derivedDataPath", str(WORK / "DerivedData"),
        "-destination", f"platform=macOS,arch={platform.machine()}",
        f"CONFIGURATION_BUILD_DIR={products}", "PRODUCT_BUNDLE_IDENTIFIER=local.underpleat.lock-screen-tests",
        "CODE_SIGNING_ALLOWED=NO", "CODE_SIGN_ENTITLEMENTS=", "ENABLE_APP_SANDBOX=NO", "build",
    ], check=True)
    app = products / "Underpleat.app"
    subprocess.run(["codesign", "--force", "--deep", "--sign", "-", str(app)], check=True)
    with tempfile.TemporaryDirectory(dir=WORK) as scratch:
        subprocess.run([str(app / "Contents/MacOS/Underpleat"), scratch], check=True, timeout=60)


if __name__ == "__main__":
    run()

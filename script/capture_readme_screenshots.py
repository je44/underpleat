#!/usr/bin/env python3
"""Capture native windows using a disposable, sample-only build of Underpleat."""

import argparse
from datetime import datetime
import hashlib
import json
import os
from pathlib import Path
import platform
import shutil
import signal
import struct
import subprocess
import time
from zoneinfo import ZoneInfo


ROOT = Path(__file__).resolve().parents[1]
WORK = ROOT / ".build" / "ReadmeScreenshots"
STAGE = WORK / "source"
SUPPORT = ROOT / "script" / "readme-screenshots"
SCENES = ("overview-light", "overview-dark", "phone-light", "bankcard-light", "privacy-dark")
LOCALES = ("en", "ja", "zh-Hant", "zh-Hans")


def append_source(path, text):
    with path.open("a") as output:
        output.write(text)


def stage_sample_app(stage, entry):
    if stage.exists():
        shutil.rmtree(stage)
    stage.mkdir(parents=True)
    for name in ("Underpleat", "Underpleat.xcodeproj"):
        shutil.copytree(ROOT / name, stage / name, ignore=shutil.ignore_patterns("xcuserdata"))
    shutil.copy2(ROOT / "Underpleat.xcconfig", stage)
    shutil.copy2(entry, stage / "Underpleat/App/UnderpleatApp.swift")
    shutil.copy2(SUPPORT / "SampleCards.swift", stage / "Underpleat/App/SampleCards.swift")
    shutil.copy2(SUPPORT / "SampleCards.json", stage / "Underpleat/Resources/ReadmeSampleCards.json")


def prepare():
    stage_sample_app(STAGE, SUPPORT / "PreviewApp.swift")
    # No real AppDelegate, vault initialization, Keychain access, idle timers,
    # disk sessions, notification registration or production defaults in this build.
    store_path = STAGE / "Underpleat/Stores/VaultStore.swift"
    source = store_path.read_text()
    needle = "        refreshAuthState()\n    }\n\n    func clearUnlockError()"
    if source.count(needle) != 1:
        raise RuntimeError("VaultStore initializer changed; review screenshot isolation before proceeding")
    store_path.write_text(source.replace(needle, "    }\n\n    func clearUnlockError()", 1))
    append_source(store_path, """
extension VaultStore {
    static func readmePreview(cards: [Card]) -> VaultStore {
        let store = VaultStore()
        store.cards = cards
        store.state = .unlocked
        store.autoLockDelay = .never
        return store
    }
}
""")
    append_source(STAGE / "Underpleat/AppKit/WorkspaceViewController.swift", """
extension WorkspaceViewController {
    func configureReadmePreview(cardID: UUID, category: CardCategory) {
        selectedCategory = category
        selectedCardID = cardID
        refresh()
    }
}
""")
    (STAGE / "Underpleat/Services/VaultEnvironment.swift").write_text("""
import Foundation
struct VaultEnvironment {
    let storageDirectory: URL
    let defaults: UserDefaults
    static let current: VaultEnvironment = {
        let defaults = UserDefaults(suiteName: "local.underpleat.readme-screenshots.preferences")!
        defaults.setVolatileDomain([
            "languageMode": previewArgument("--locale"),
            "AppleLanguages": [previewArgument("--locale")],
            "vaultPrivacyMode": "masked",
            "vaultMaskAllFields": previewArgument("--scene") == "privacy-dark",
            "vaultMaskStyle": previewArgument("--scene") == "privacy-dark" ? "gaussian" : "native",
            "vaultPreventScreenCapture": false,
            "autoLockSeconds": 0
        ], forName: UserDefaults.argumentDomain)
        return VaultEnvironment(
            storageDirectory: Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent("unused-vault"),
            defaults: defaults
        )
    }()
}
""")


def build(work=WORK, bundle_id="local.underpleat.readme-screenshots", settings=()):
    stage = work / "source"
    log_path = work / "build.log"
    with log_path.open("w") as log:
        result = subprocess.run([
            "xcodebuild", "-project", str(stage / "Underpleat.xcodeproj"),
            "-scheme", "Underpleat", "-configuration", "Release",
            "-destination", f"platform=macOS,arch={platform.machine()}",
            "-derivedDataPath", str(work / "DerivedData"),
            f"CONFIGURATION_BUILD_DIR={work / 'products'}",
            f"PRODUCT_BUNDLE_IDENTIFIER={bundle_id}",
            "CODE_SIGNING_ALLOWED=NO", "ENABLE_APP_SANDBOX=NO",
            "CODE_SIGN_ENTITLEMENTS=", *settings, "-quiet", "build"
        ], stdout=log, stderr=subprocess.STDOUT)
    if result.returncode:
        raise RuntimeError(f"Preview build failed. See {log_path}\n{log_path.read_text()[-6000:]}")
    app = work / "products/Underpleat.app"
    subprocess.run(["codesign", "--force", "--deep", "--sign", "-", str(app)], check=True)
    return app


def capture(app, locale, scene, output):
    ready = WORK / "ready.json"
    ready.unlink(missing_ok=True)
    subprocess.run(["open", "-n", str(app), "--args", "--locale", locale,
                    "--scene", scene, "--ready", str(ready)], check=True)
    metadata = None
    try:
        deadline = time.monotonic() + 30
        while not ready.exists():
            if time.monotonic() >= deadline:
                raise TimeoutError(f"Preview did not become ready: {locale}/{scene}")
            time.sleep(0.1)
        metadata = json.loads(ready.read_text())
        if metadata["language"] != locale or metadata["scene"] != scene:
            raise RuntimeError(f"Unexpected preview state: {metadata}")
        if not metadata["sampleDataOnly"] or metadata["cardCount"] != len(json.loads((SUPPORT / "SampleCards.json").read_text())["cards"]):
            raise RuntimeError(f"Unexpected sample data: {metadata}")
        path = output / locale / f"{scene}.png"
        path.parent.mkdir(parents=True, exist_ok=True)
        subprocess.run(["screencapture", "-x", "-o", "-l", str(metadata["windowID"]), str(path)], check=True)
        if not path.exists() or path.stat().st_size < 10000:
            raise RuntimeError(f"Screenshot is missing or empty: {path}")
        print(f"Captured {locale}/{scene}.png ({path.stat().st_size // 1024} KiB)", flush=True)
    finally:
        if metadata:
            try:
                os.kill(metadata["pid"], signal.SIGTERM)
            except ProcessLookupError:
                pass
            time.sleep(0.3)


def write_manifest(output, locales, scenes):
    images = []
    for locale in LOCALES:
        for scene in SCENES:
            path = output / locale / f"{scene}.png"
            if not path.exists():
                continue
            data = path.read_bytes()
            if data[:8] != b"\x89PNG\r\n\x1a\n":
                raise RuntimeError(f"Not a PNG: {path}")
            width, height = struct.unpack(">II", data[16:24])
            images.append({"file": str(path.relative_to(output)), "width": width,
                           "height": height, "bytes": len(data),
                           "sha256": hashlib.sha256(data).hexdigest()})
    source_commit = subprocess.check_output(["git", "rev-parse", "HEAD"], cwd=ROOT, text=True).strip()
    source_dirty = bool(subprocess.check_output([
        "git", "status", "--porcelain", "--untracked-files=no", "--",
        "Underpleat", "Underpleat.xcodeproj", "Underpleat.xcconfig", "script"
    ], cwd=ROOT, text=True).strip())
    manifest = {
        "sourceCommit": source_commit,
        "sourceWorkingTreeDirty": source_dirty,
        "capturedLocales": list(locales),
        "capturedScenes": list(scenes),
        "capturedAt": datetime.now(ZoneInfo("America/Los_Angeles")).isoformat(timespec="seconds"),
        "fixtureSHA256": hashlib.sha256((SUPPORT / "SampleCards.json").read_bytes()).hexdigest(),
        "sampleCardCount": len(json.loads((SUPPORT / "SampleCards.json").read_text())["cards"]),
        "sampleDataOnly": True,
        "captureMethod": "macOS screencapture of native preview windows",
        "images": images
    }
    (output / "manifest.json").write_text(json.dumps(manifest, ensure_ascii=False, indent=2) + "\n")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--locale", choices=LOCALES, action="append")
    parser.add_argument("--scene", choices=SCENES, action="append")
    parser.add_argument("--output", type=Path, default=ROOT / "docs/screenshots")
    args = parser.parse_args()
    prepare()
    app = build()
    try:
        for locale in args.locale or LOCALES:
            for scene in args.scene or SCENES:
                capture(app, locale, scene, args.output.resolve())
        write_manifest(args.output.resolve(), args.locale or LOCALES, args.scene or SCENES)
    finally:
        # Keep the disposable app out of the user's registered applications.
        registrar = Path("/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister")
        if registrar.exists():
            subprocess.run([str(registrar), "-u", str(app)], check=False)


if __name__ == "__main__":
    main()

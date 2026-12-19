#!/usr/bin/env python3
"""Check card content stability in an isolated native app using synthetic cards only."""
import argparse
import importlib.util
import json
import sys
from pathlib import Path
import subprocess
import time

sys.dont_write_bytecode = True

ROOT = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location("preview", ROOT / "script/capture_readme_screenshots.py")
preview = importlib.util.module_from_spec(spec)
spec.loader.exec_module(preview)
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("--source-ref", help="Run against a historical Git revision for regression comparison")
args = parser.parse_args()
preview.WORK = ROOT / (".build/CardStackLayoutBaseline" if args.source_ref else ".build/CardStackLayoutTests")
preview.STAGE = preview.WORK / "source"
preview.prepare()
if args.source_ref:
    for name in ("CardListViewController.swift", "CardStackPhysics.swift"):
        path = "Underpleat/AppKit/" + name
        (preview.STAGE / path).write_bytes(subprocess.check_output(["git", "show", args.source_ref + ":" + path], cwd=ROOT))
source = preview.STAGE / "Underpleat/AppKit/CardListViewController.swift"
# Older revisions used the same tick body directly in the display-link callback.
# Expose that body only in the disposable copy; its calculations and order stay intact.
if "private func advancePhysicsFrame" not in source.read_text():
    text = source.read_text()
    needle = "        let dt = min(max(rawDt, 1.0 / 240.0), 1.0 / 30.0)\n"
    if text.count(needle) != 1:
        raise RuntimeError("Historical tick changed; review the regression adapter")
    source.write_text(text.replace(needle, needle + "        advancePhysicsFrame(dt: dt)\n    }\n\n    private func advancePhysicsFrame(dt: TimeInterval) {\n", 1))
with source.open("a") as out:
    for name in ("LayoutChecks.swift", "DetachSlotChecks.swift"):
        out.write((ROOT / "script/card-stack-tests" / name).read_text())
grouping_checks = ""
if not args.source_ref:
    # Historical geometry baselines predate the new drag-group policy/API.
    with source.open("a") as out:
        out.write((ROOT / "script/card-stack-tests/DragGroupingChecks.swift").read_text())
    with (preview.STAGE / "Underpleat/Stores/VaultStore.swift").open("a") as out:
        out.write((ROOT / "script/card-stack-tests/DragGroupingStoreChecks.swift").read_text())
    grouping_checks = '''
        let grouping = runDragGroupingChecks()
        let persistence = VaultStore.checkDragGroupingPersistence()
        result["dragGrouping"] = grouping
        result["dragGroupingPersistence"] = persistence
        result["passed"] = result["passed"] as? Bool == true && grouping["passed"] as? Bool == true && persistence["passed"] as? Bool == true
'''
(preview.STAGE / "Underpleat/App/UnderpleatApp.swift").write_text('''
import AppKit
@main enum LayoutCheckApp {
    static var delegate: LayoutCheckDelegate?
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let delegate = MainActor.assumeIsolated { LayoutCheckDelegate() }
        self.delegate = delegate
        app.delegate = delegate
        app.run()
    }
}
@MainActor final class LayoutCheckDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        var result = runCardStackLayoutChecks()
        // DRAG_GROUPING_CHECKS
        let data = try! JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys])
        try! data.write(to: URL(fileURLWithPath: previewArgument("--ready")))
        NSApp.terminate(nil)
    }
}
'''.replace("        // DRAG_GROUPING_CHECKS", grouping_checks))
app = preview.build(work=preview.WORK, bundle_id="local.underpleat.card-stack-layout-tests")
result = preview.WORK / "results.json"
result.unlink(missing_ok=True)
registrar = Path("/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister")
try:
    subprocess.run(["open", "-n", str(app), "--args", "--locale", "en", "--scene", "overview-light", "--ready", str(result)], check=True)
    deadline = time.monotonic() + 45
    while not result.exists():
        if time.monotonic() > deadline:
            raise RuntimeError("Native layout checks timed out")
        time.sleep(0.1)
    report = json.loads(result.read_text())
    report["source"] = args.source_ref or "working tree"
    print(json.dumps(report, indent=2))
finally:
    subprocess.run([str(registrar), "-u", str(app)], check=False)
raise SystemExit(0 if report["passed"] else 1)

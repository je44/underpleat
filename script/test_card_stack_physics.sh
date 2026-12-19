#!/usr/bin/env bash
set -euo pipefail

# Compile the actual production file, without AppKit or a vault. An optional
# source path allows exactly the same regressions to run against a saved baseline.
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source_path="${1:-$root/Underpleat/AppKit/CardStackPhysics.swift}"
scratch="$(mktemp -d "${TMPDIR:-/tmp}/underpleat-physics.XXXXXX")"
trap 'rm -rf "$scratch"' EXIT

cat > "$scratch/main.swift" <<'SWIFT'
import Foundation
import CoreGraphics

// Minimal compile-only definitions for the presentation code sharing the file.
// The tests below exercise the production physics and geometry, not these stubs.
enum ItemCategory { case email, phone, login, subscription, social, wifi, card, license, identity, note, password }
struct VaultPrivacy {}
enum CardCategory {
    case all, favorites, tag, template
    func includes(_ card: Card) -> Bool { true }
}
struct Card: Equatable {
    var id = UUID()
    var itemCategory: ItemCategory = .login
    var linkedIdentityIDs: [UUID] = []
    var favorite = false
    var favoritedAt: Date?
    var manualGroupID: UUID?
    var manualGroupIsCover: Bool?
    var manualGroupOrder: Int?
    func matches(_ query: String, privacy: VaultPrivacy) -> Bool { true }
    static func allItemsSortOrder(_ lhs: Card, _ rhs: Card) -> Bool { defaultSortOrder(lhs, rhs) }
    static func defaultSortOrder(_ lhs: Card, _ rhs: Card) -> Bool { lhs.id.uuidString < rhs.id.uuidString }
}
// Presentation-only dependency. Its real policy is covered by the native
// DragGroupingChecks suite; no grouping code may execute in these physics tests.
enum CardDragGrouping {
    enum Rejection { case linkedGroup }
    static func rejection(for card: Card, target: Card) -> Rejection? { fatalError("presentation stub") }
    static func isValidGroup(_ members: [Card]) -> Bool { fatalError("presentation stub") }
}

var checks = 0
var failures = 0
func expect(_ condition: @autoclosure () -> Bool, _ message: @autoclosure () -> String) {
    checks += 1
    if !condition() {
        failures += 1
        if failures <= 20 { print("FAIL: \(message())") }
    }
}
func exact(_ state: CardStackPhysicsState) -> Bool {
    !state.isDragging && state.progress == state.target && state.velocity == 0
        && state.children.allSatisfy { $0.progress == state.target && $0.velocity == 0 }
}
func travel(_ index: Int) -> CGFloat {
    CardStackMath.expandedChildY(index: index) - CardStackMath.collapsedChildY(index: index)
}
func uniform(_ count: Int, _ progress: CGFloat) -> CardStackPhysicsState {
    var state = CardStackPhysicsState(childCount: count, expanded: false)
    state.progress = progress
    state.children = Array(repeating: .init(progress: progress, velocity: 0), count: count)
    return state
}

// Continuous height even at the old 0.05 height switch and 0.01 deep-child gate.
var maximumBoundaryJump: CGFloat = 0
for count in [0, 1, 2, 3, 4, 32, 256, 1024] {
    for boundary: CGFloat in [0, 0.01, 0.04, 0.05, 0.08, 0.18, 0.35, 1] {
        let a = uniform(count, boundary - 1e-9).geometry()
        let b = uniform(count, boundary + 1e-9).geometry()
        let jump = abs(a.totalHeight - b.totalHeight)
        maximumBoundaryJump = max(maximumBoundaryJump, jump)
        expect(jump < 0.001, "height discontinuity n=\(count), p=\(boundary): \(jump) pt")
        expect(a.children.allSatisfy { $0.height == CardStackMetrics.childHeight }, "fixed child frame height")
    }
    var previous: CGFloat = 0
    for sample in 0...1000 {
        let g = uniform(count, CGFloat(sample) / 1000).geometry()
        expect(g.totalHeight >= previous - 1e-9, "height reverses while expanding n=\(count), sample=\(sample)")
        previous = g.totalHeight
    }
    let collapsed = CardStackPhysicsState(childCount: count, expanded: false)
    let expanded = CardStackPhysicsState(childCount: count, expanded: true)
    expect(collapsed.geometry().totalHeight == CardStackMath.collapsedStackHeight(childCount: count), "collapsed endpoint n=\(count)")
    let expandedHeight = count == 0 ? CardStackMetrics.parentHeight
        : CardStackMath.expandedChildY(index: count - 1) + CardStackMetrics.childHeight
    expect(expanded.geometry().totalHeight == expandedHeight, "expanded endpoint n=\(count)")
}
// Uniform peeking strip height across visible layers & cap at 4 total cards (1 parent + 3 peeking children).
let cappedCollapsed = CardStackPhysicsState(childCount: 8, expanded: false).geometry()
let expectedStrip = CardStackMetrics.peekOffsets[0]
for i in 0..<CardStackMetrics.maxVisiblePeekLayers {
    let prevBottom = i == 0 ? CardStackMetrics.parentHeight : (cappedCollapsed.children[i - 1].y + cappedCollapsed.children[i - 1].height)
    let curBottom = cappedCollapsed.children[i].y + cappedCollapsed.children[i].height
    expect(abs((curBottom - prevBottom) - expectedStrip) < 1e-6, "peek strip height mismatch at layer \(i): \(curBottom - prevBottom)")
    expect(cappedCollapsed.children[i].wrapOpacity > 0, "visible peek layer \(i) should have opacity > 0")
    expect(cappedCollapsed.children[i].isPeekInteractive, "visible peek layer \(i) should be peek-interactive")
    expect(cappedCollapsed.children[i].indentX == CardStackMetrics.peekIndents[i], "collapsed child \(i) indent mismatch")
    expect(cappedCollapsed.children[i].scaleX == 1, "collapsed child \(i) should stay right-flush")
}
for i in CardStackMetrics.maxVisiblePeekLayers..<cappedCollapsed.children.count {
    expect(cappedCollapsed.children[i].wrapOpacity == 0, "deep collapsed child \(i) must be hidden")
    expect(!cappedCollapsed.children[i].isPeekInteractive, "deep collapsed child \(i) must not be peek-interactive")
}
let cappedHeight = CardStackPhysicsState(childCount: CardStackMetrics.maxVisiblePeekLayers, expanded: false).geometry().totalHeight
expect(cappedCollapsed.totalHeight == cappedHeight, "collapsed stack height must cap at 4 cards")
print(String(format: "Geometry: maximum boundary jump %.9f pt (epsilon ±1e-9)", Double(maximumBoundaryJump)))

// Near-terminal states used to be skipped by both step() and its caller's guard.
var observedFalseWithResidual = 0
for count in [0, 1, 3, 256, 1024] {
    for expanded in [false, true] {
        let target: CGFloat = expanded ? 1 : 0
        var state = CardStackPhysicsState(childCount: count, expanded: expanded)
        state.progress = target + 0.0004
        state.velocity = 0.0008
        state.children = Array(repeating: .init(progress: target + 0.0004, velocity: 0.0008), count: count)
        expect(!state.isSettled, "nonexact state reported settled n=\(count), target=\(target)")
        let active = state.step(dt: 1.0 / 60)
        if !active && !exact(state) { observedFalseWithResidual += 1 }
        expect(active || exact(state), "false returned with residual state n=\(count), target=\(target)")
    }
}

var scenarios = 0
var maximumSettleTime: Double = 0
var maximumSnapDistance: CGFloat = 0
var maximumLatentMovement: CGFloat = 0
var snapBudgetFailures = 0
func settle(_ initial: CardStackPhysicsState, dt: Double, label: String) {
    scenarios += 1
    var state = initial
    var stopped = false
    // Include the controller's isSettled guard: it must not strand residuals.
    for frame in 0..<Int(12 / dt) {
        if state.isSettled {
            expect(exact(state), "caller skipped a nonexact terminal state: \(label)")
            stopped = true
            maximumSettleTime = max(maximumSettleTime, Double(frame) * dt)
            break
        }
        let before = state
        let active = state.step(dt: dt)
        for i in state.children.indices {
            if state.children[i].progress == state.target && state.children[i].velocity == 0
                && before.children[i].progress != state.target {
                // Conservative upper bound on the visible correction (linear travel
                // also bounds the endpoint rubber-band derivatives).
                let correction = abs(before.children[i].progress - state.target) * travel(i)
                maximumSnapDistance = max(maximumSnapDistance, correction)
                if correction > 0.125 { snapBudgetFailures += 1 }
            }
        }
        if !active {
            if !exact(state) { observedFalseWithResidual += 1 }
            expect(exact(state), "false returned before exact terminal state: \(label)")
            expect(state.isSettled, "false returned but isSettled disagrees: \(label)")
            stopped = true
            maximumSettleTime = max(maximumSettleTime, Double(frame + 1) * dt)
            break
        }
        expect(!state.isSettled, "step returned true after settling: \(label)")
    }
    expect(stopped, "did not settle within 12 seconds: \(label)")
    let terminal = state
    let geometry = state.geometry()
    for _ in 0..<8 {
        let active = state.step(dt: dt)
        let after = state.geometry()
        var displacement = abs(after.totalHeight - geometry.totalHeight)
        for i in after.children.indices {
            displacement = max(displacement, abs(after.children[i].y - geometry.children[i].y))
        }
        maximumLatentMovement = max(maximumLatentMovement, displacement)
        expect(!active && state == terminal && after == geometry, "latent state/geometry movement after stop: \(label)")
    }
}

// Exercise both sides of the old settle/snap dead zone, including a stopped
// driver with one deep child still moving. The controller must keep ticking.
for count in [0, 1, 3, 256, 1024] {
    for expanded in [false, true] {
        for sign: CGFloat in [-1, 1] {
            var state = CardStackPhysicsState(childCount: count, expanded: expanded)
            state.progress += sign * 0.0004
            state.velocity = -sign * 0.0008
            for i in state.children.indices {
                state.children[i].progress += sign * 0.0004
                state.children[i].velocity = sign * 0.0008
            }
            settle(state, dt: 1.0 / 60, label: "near terminal n=\(count), target=\(expanded), sign=\(sign)")
            if count > 0 {
                state = CardStackPhysicsState(childCount: count, expanded: expanded)
                state.children[count - 1].progress += sign * 0.0004
                state.children[count - 1].velocity = sign * 0.0008
                settle(state, dt: 1.0 / 60, label: "deep child residual n=\(count), target=\(expanded), sign=\(sign)")
            }
        }
    }
}

for count in [0, 1, 2, 3, 4, 16, 64, 256, 1024] {
    for dt in [1.0 / 30, 1.0 / 60, 1.0 / 120, 1.0 / 240] {
        for expanded in [false, true] {
            for initialVelocity: CGFloat in [0, -7, 7] {
                var state = CardStackPhysicsState(childCount: count, expanded: !expanded)
                state.launch(expanded: expanded, initialVelocity: initialVelocity)
                settle(state, dt: dt, label: "n=\(count), dt=\(dt), target=\(expanded), v=\(initialVelocity)")
            }
            for reversalFrame in [1, 7, 19] {
                var state = CardStackPhysicsState(childCount: count, expanded: !expanded)
                state.launch(expanded: expanded)
                for _ in 0..<reversalFrame { state.step(dt: dt) }
                let before = state
                state.launch(expanded: !expanded)
                expect(state.progress == before.progress && state.children == before.children, "reversal changed positions")
                settle(state, dt: dt, label: "reversal n=\(count), dt=\(dt), frame=\(reversalFrame)")
            }
        }
    }
}

// Drag both ways, across both rubber-band edges, and hold exactly at an endpoint.
for count in [0, 1, 3, 32, 256, 1024] {
    for start: CGFloat in [0, 1] {
        for delta: CGFloat in [-1.4, -0.35, 0, 0.35, 1.4] {
            for releaseVelocity: CGFloat in [-1600, 0, 1600] {
                var state = CardStackPhysicsState(childCount: count, expanded: start == 1)
                state.applyDrag(startProgress: start, deltaY: delta * CardStackMath.dragSpan(childCount: count))
                let heldProgress = state.progress
                for _ in 0..<24 {
                    expect(state.step(dt: 1.0 / 60), "drag incorrectly stopped n=\(count)")
                    expect(!state.isSettled && state.progress == heldProgress, "drag moved the main spring")
                }
                let decision = state.dragReleaseDecision(velocityPxPerSec: releaseVelocity)
                expect(abs(decision.launchVelocity) <= 7, "release velocity clamp")
                state.launch(expanded: decision.shouldExpand, initialVelocity: decision.launchVelocity)
                settle(state, dt: 1.0 / 60, label: "drag n=\(count), start=\(start), delta=\(delta), v=\(releaseVelocity)")
            }
        }
    }
}

// Multiple reversals and drag interruption under a jittery display cadence.
for count in [1, 3, 32, 256, 1024] {
    var state = CardStackPhysicsState(childCount: count, expanded: false)
    for frame in 0..<120 {
        if frame % 7 == 0 { state.launch(expanded: (frame / 7) % 2 == 0) }
        if frame == 46 || frame == 47 {
            state.applyDrag(startProgress: state.progress, deltaY: frame == 46 ? -80 : 120)
        }
        state.step(dt: [1.0 / 240, 1.0 / 60, 1.0 / 30][frame % 3])
    }
    for expanded in [false, true] {
        state.launch(expanded: expanded)
        settle(state, dt: 1.0 / 120, label: "repeated reversal/drag n=\(count), target=\(expanded)")
    }
}

// Child-count changes during a flight and after completion, plus Reduce Motion.
for expanded in [false, true] {
    var state = CardStackPhysicsState(childCount: 3, expanded: !expanded)
    state.launch(expanded: expanded)
    for _ in 0..<9 { state.step(dt: 1.0 / 60) }
    state.syncChildCount(256)
    settle(state, dt: 1.0 / 60, label: "grow during flight")
    state.syncChildCount(1)
    settle(state, dt: 1.0 / 60, label: "shrink after stop")
    state.syncChildCount(-1)
    expect(state.children.isEmpty, "negative child count")
    state.syncChildCount(32)
    state.launch(expanded: !expanded, initialVelocity: 7, reduceMotion: true)
    expect(exact(state), "Reduce Motion did not snap exactly")
    settle(state, dt: 1.0 / 60, label: "Reduce Motion")
}

// Retain the production dt clamp for dropped/duplicate display-link timestamps.
for rawDt in [-1.0, 0, 1e-6, 0.5, 10] {
    var actual = CardStackPhysicsState(childCount: 32, expanded: false)
    actual.launch(expanded: true)
    var clamped = actual
    actual.step(dt: rawDt)
    clamped.step(dt: min(max(rawDt, 1.0 / 240), 1.0 / 30))
    expect(actual == clamped, "dt clamp changed for \(rawDt)")
}

// Independent recurrence for the original springs, without end-of-flight snapping.
// Compare the first 0.4 s to protect the spring feel and cascade from retuning.
func referenceStep(_ state: inout CardStackPhysicsState, dt: CGFloat) {
    let expanding = state.target > 0.5
    let k: CGFloat = expanding ? 205 : 320
    let c: CGFloat = expanding ? 17.8 : 2 * sqrt(320)
    state.velocity += (-k * (state.progress - state.target) - c * state.velocity) * dt
    state.progress += state.velocity * dt
    let clamped = min(1, max(0, state.progress))
    for i in state.children.indices {
        let stagger = expanding ? CGFloat(i) * 0.048 : CGFloat(state.children.count - 1 - i) * 0.035
        let desired = expanding ? max(0, state.progress - stagger * (1 - clamped))
            : min(1, state.progress + stagger * clamped)
        let kChild: CGFloat = expanding
            ? max(160, 240 - CGFloat(i) * 11)
            : max(220, 320 - CGFloat(i) * 12)
        let cChild: CGFloat = expanding
            ? max(16.2, 20.6 - CGFloat(i) * 0.55)
            : 2 * sqrt(kChild)
        state.children[i].velocity += (-kChild * (state.children[i].progress - desired)
            - cChild * state.children[i].velocity) * dt
        state.children[i].progress += state.children[i].velocity * dt
    }
}

// Click-to-collapse must be monotonic in totalHeight (no post-collapse rebound jolting the next card).
for count in [1, 2, 3, 4, 12] {
    var s = CardStackPhysicsState(childCount: count, expanded: true)
    s.launch(expanded: false)
    var prevHeight = s.geometry().totalHeight
    for _ in 0..<180 {
        let active = s.step(dt: 1.0 / 60)
        let h = s.geometry().totalHeight
        expect(h <= prevHeight + 1e-6, "collapse height rebounded n=\(count): \(prevHeight) -> \(h)")
        prevHeight = h
        if !active { break }
    }
}
var maximumTrajectoryDifference: CGFloat = 0
for count in [1, 3, 32] {
    for expanded in [false, true] {
        var actual = CardStackPhysicsState(childCount: count, expanded: !expanded)
        actual.launch(expanded: expanded)
        var reference = actual
        for _ in 0..<24 {
            actual.step(dt: 1.0 / 60)
            referenceStep(&reference, dt: 1.0 / 60)
            maximumTrajectoryDifference = max(maximumTrajectoryDifference, abs(actual.progress - reference.progress))
            maximumTrajectoryDifference = max(maximumTrajectoryDifference, abs(actual.velocity - reference.velocity))
            for i in actual.children.indices {
                maximumTrajectoryDifference = max(maximumTrajectoryDifference,
                    abs(actual.children[i].progress - reference.children[i].progress))
                maximumTrajectoryDifference = max(maximumTrajectoryDifference,
                    abs(actual.children[i].velocity - reference.children[i].velocity))
            }
        }
    }
}
expect(maximumTrajectoryDifference < 1e-12, "spring/cascade trajectory changed before settling: \(maximumTrajectoryDifference)")
expect(snapBudgetFailures == 0, "\(snapBudgetFailures) child snaps exceeded 0.125 pt")
print(String(format: "Settling: %d scenarios, maximum %.3f s; false-with-residual %d", scenarios, maximumSettleTime, observedFalseWithResidual))
print(String(format: "Terminal correction: maximum %.6f pt; after-stop movement %.9f pt", Double(maximumSnapDistance), Double(maximumLatentMovement)))
print(String(format: "Original first-0.4s spring/cascade trajectory: maximum difference %.12f", Double(maximumTrajectoryDifference)))
print("\(failures == 0 ? "PASS" : "FAIL"): \(checks) checks, \(failures) failures")
if failures != 0 { exit(1) }
SWIFT

swiftc -O "$source_path" "$scratch/main.swift" -o "$scratch/physics-tests"
"$scratch/physics-tests"

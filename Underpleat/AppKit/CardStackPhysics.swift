import Foundation
import CoreGraphics

// MARK: - Declarative Authority Tiers & Child Sort Hierarchy (All Items Only)

/// Exhaustive 3-tier authority model governing linked-card stack hierarchy in `.all` (DAG: leaf -> subIdentity -> rootIdentity).
enum CardAuthorityTier: Int, Comparable {
    /// Tier 1 (Root Identity): `.email`. Highest-authority stack parent; never folds into another card.
    case rootIdentity = 0
    /// Tier 2 (Sub-Identity): `.phone`. Folds under a linked Tier 1 email; acts as a stack parent only when unattached to any email.
    case subIdentity = 1
    /// Tier 3 (Leaf Item): services, credentials, assets, notes. Never acts as a stack parent.
    case leaf = 2

    static func < (lhs: CardAuthorityTier, rhs: CardAuthorityTier) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

extension ItemCategory {
    /// Exhaustive authority tier mapping (no default branch so any new category must declare its tier at compile time).
    var authorityTier: CardAuthorityTier {
        switch self {
        case .email:
            return .rootIdentity
        case .phone:
            return .subIdentity
        case .login, .subscription, .social, .wifi, .card, .license, .identity, .note, .password:
            return .leaf
        }
    }

    /// Exhaustive sort rank for children inside an expanded stack (Tier 2 identity -> frequent services -> assets & notes).
    var childSortRank: Int {
        switch self {
        case .phone: return 0
        case .login: return 1
        case .subscription: return 2
        case .social: return 3
        case .wifi: return 4
        case .card: return 5
        case .license: return 6
        case .identity: return 7
        case .note: return 8
        case .password: return 9
        case .email: return 10
        }
    }
}

enum CardStackAuthority {
    /// Resolves the root parent anchor ID for every foldable card using strict tier dominance and transitive lifting:
    /// - Tier 1 (`.email`) never folds into any card (including other `.email` cards).
    /// - Tier 2 (`.phone`) folds under a linked Tier 1 `.email` (forward `phone -> email` preferred, then reverse `email -> phone` by `allItemsSortOrder`).
    /// - Tier 3 (leaf) prefers its highest-authority linked identity (`Tier 1 > Tier 2`), lifting links on a folded Tier 2 card to its Tier 1 root.
    static func resolveParentAnchors(in allCards: [Card]) -> [UUID: UUID] {
        let cardsByID = Dictionary(allCards.map { ($0.id, $0) }, uniquingKeysWith: { _, latest in latest })
        let sortedRootIdentities = allCards
            .filter { $0.itemCategory.authorityTier == .rootIdentity }
            .sorted(by: Card.allItemsSortOrder)

        var parentByCardID: [UUID: UUID] = [:]

        // Pass 1: Tier 2 (Sub-Identity) -> Tier 1 (Root Identity)
        for card in allCards where card.itemCategory.authorityTier == .subIdentity {
            if let directRootID = firstLinkedTarget(of: card, matching: .rootIdentity, cardsByID: cardsByID) {
                parentByCardID[card.id] = directRootID
            } else if let reverseRoot = sortedRootIdentities.first(where: { $0.linkedIdentityIDs.contains(card.id) }) {
                parentByCardID[card.id] = reverseRoot.id
            }
        }

        // Pass 2: Tier 3 (Leaf) -> highest reachable authority (Tier 1 > Tier 2, with transitive lifting through Tier 2)
        for card in allCards where card.itemCategory.authorityTier == .leaf {
            if let directRootID = firstLinkedTarget(of: card, matching: .rootIdentity, cardsByID: cardsByID) {
                parentByCardID[card.id] = directRootID
            } else if let subID = firstLinkedTarget(of: card, matching: .subIdentity, cardsByID: cardsByID) {
                parentByCardID[card.id] = parentByCardID[subID] ?? subID
            }
        }

        return parentByCardID
    }

    /// Option A (Structure-First) child sort inside an expanded stack:
    /// 1. Bound Tier 2 sub-identities (`.phone`) pinned first (favorited first, then `defaultSortOrder`).
    /// 2. Favorited leaf children (ascending `favoritedAt`, then `childSortRank`, then `defaultSortOrder`).
    /// 3. Remaining leaf children ordered by declarative `childSortRank`, then `defaultSortOrder`.
    static func childSortOrder(_ lhs: Card, _ rhs: Card) -> Bool {
        let lhsIsSubIdentity = lhs.itemCategory.authorityTier == .subIdentity
        let rhsIsSubIdentity = rhs.itemCategory.authorityTier == .subIdentity
        if lhsIsSubIdentity != rhsIsSubIdentity {
            return lhsIsSubIdentity
        }

        if lhs.favorite != rhs.favorite {
            return lhs.favorite
        }
        if lhs.favorite {
            switch (lhs.favoritedAt, rhs.favoritedAt) {
            case let (l?, r?) where l != r:
                return l < r
            case (nil, _?):
                return true
            case (_?, nil):
                return false
            default:
                break
            }
        }

        let lhsRank = lhs.itemCategory.childSortRank
        let rhsRank = rhs.itemCategory.childSortRank
        if lhsRank != rhsRank {
            return lhsRank < rhsRank
        }
        return Card.defaultSortOrder(lhs, rhs)
    }

    private static func firstLinkedTarget(
        of card: Card,
        matching tier: CardAuthorityTier,
        cardsByID: [UUID: Card]
    ) -> UUID? {
        card.linkedIdentityIDs.first { targetID in
            targetID != card.id && cardsByID[targetID]?.itemCategory.authorityTier == tier
        }
    }
}

// MARK: - Scheme B Linked & Manual Peer Card Grouping Model

enum CardStackKind: Equatable {
    /// The list assembles these stacks from editor-selected identity links.
    case autoLinked
    /// A peer stack created by long-press dragging, with detachable children.
    case manualPeer(groupID: UUID)

    var isManual: Bool {
        if case .manualPeer = self { return true }
        return false
    }
}

struct CardStackGroup: Equatable {
    let anchor: Card
    let children: [Card]
    let forceExpanded: Bool
    let kind: CardStackKind

    init(anchor: Card, children: [Card], forceExpanded: Bool, kind: CardStackKind = .autoLinked) {
        self.anchor = anchor
        self.children = children
        self.forceExpanded = forceExpanded
        self.kind = kind
    }

    var isManual: Bool { kind.isManual }

    func dragGroupingRejection(for card: Card) -> CardDragGrouping.Rejection? {
        guard isManual else { return .linkedGroup }
        return ([anchor] + children).lazy.compactMap {
            CardDragGrouping.rejection(for: card, target: $0)
        }.first
    }
}

struct CardListPresentation: Equatable {
    let stacks: [CardStackGroup]
    let singles: [Card]
    let showSections: Bool
    let totalVisibleCount: Int
    let visibleCardIDs: Set<UUID>
    let parentAnchorByChildID: [UUID: UUID]

    var isEmpty: Bool { stacks.isEmpty && singles.isEmpty }

    /// Builds Scheme B presentation for the middle list:
    /// - In `.all`: editor-linked identity hierarchy (`CardStackAuthority`) + compatible drag groups.
    /// - In specific categories (`.template`): compatible drag groups + standalone items.
    /// - In `.favorites` / `.tag`: flat list so filtered slices stay directly scannable.
    static func build(
        allCards: [Card],
        category: CardCategory,
        searchQuery: String,
        privacy: VaultPrivacy
    ) -> CardListPresentation {
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        // Validate complete groups before category/identity filtering can hide
        // an incompatible legacy member and make a partial group look valid.
        var allMembersByGroup: [UUID: [Card]] = [:]
        for card in allCards {
            if let id = card.manualGroupID { allMembersByGroup[id, default: []].append(card) }
        }
        let validGroupIDs = Set(allMembersByGroup.compactMap { id, members in
            CardDragGrouping.isValidGroup(members) ? id : nil
        })

        switch category {
        case .favorites, .tag:
            let filtered = allCards.filter {
                category.includes($0) && $0.matches(query, privacy: privacy)
            }
            return CardListPresentation(
                stacks: [],
                singles: filtered,
                showSections: false,
                totalVisibleCount: filtered.count,
                visibleCardIDs: Set(filtered.map(\.id)),
                parentAnchorByChildID: [:]
            )

        case .template:
            let categoryCards = allCards.filter { category.includes($0) }
            let manualResult = buildManualPeerStacks(from: categoryCards, validGroupIDs: validGroupIDs, query: query, privacy: privacy)
            let singles = categoryCards.filter {
                !manualResult.consumedIDs.contains($0.id) && (query.isEmpty || $0.matches(query, privacy: privacy))
            }
            return finalizePresentation(
                stacks: manualResult.stacks,
                singles: singles,
                parentAnchorByChildID: manualResult.parentAnchorByChildID
            )

        case .all:
            var parentAnchorByChildID = CardStackAuthority.resolveParentAnchors(in: allCards)
            var childrenByAnchor: [UUID: [Card]] = [:]
            for card in allCards {
                if let anchorID = parentAnchorByChildID[card.id] {
                    childrenByAnchor[anchorID, default: []].append(card)
                }
            }

            let topCards = allCards
                .filter { parentAnchorByChildID[$0.id] == nil }
                .sorted(by: Card.allItemsSortOrder)

            var autoStacks: [CardStackGroup] = []
            var ungroupedTopCards: [Card] = []

            for card in topCards {
                let rawChildren = (childrenByAnchor[card.id] ?? []).sorted(by: CardStackAuthority.childSortOrder)
                if !rawChildren.isEmpty {
                    if !query.isEmpty {
                        let anchorMatches = card.matches(query, privacy: privacy)
                        let matchingChildren = rawChildren.filter { $0.matches(query, privacy: privacy) }
                        guard anchorMatches || !matchingChildren.isEmpty else { continue }
                        autoStacks.append(
                            CardStackGroup(
                                anchor: card,
                                children: matchingChildren.isEmpty ? rawChildren : matchingChildren,
                                forceExpanded: !matchingChildren.isEmpty,
                                kind: .autoLinked
                            )
                        )
                    } else {
                        autoStacks.append(
                            CardStackGroup(
                                anchor: card,
                                children: rawChildren,
                                forceExpanded: false,
                                kind: .autoLinked
                            )
                        )
                    }
                } else {
                    ungroupedTopCards.append(card)
                }
            }

            let manualResult = buildManualPeerStacks(from: ungroupedTopCards, validGroupIDs: validGroupIDs, query: query, privacy: privacy)
            for (childID, anchorID) in manualResult.parentAnchorByChildID {
                parentAnchorByChildID[childID] = anchorID
            }

            let singles = ungroupedTopCards.filter {
                !manualResult.consumedIDs.contains($0.id) && (query.isEmpty || $0.matches(query, privacy: privacy))
            }

            return finalizePresentation(
                stacks: autoStacks + manualResult.stacks,
                singles: singles,
                parentAnchorByChildID: parentAnchorByChildID
            )
        }
    }

    private static func buildManualPeerStacks(
        from candidates: [Card],
        validGroupIDs: Set<UUID>,
        query: String,
        privacy: VaultPrivacy
    ) -> (stacks: [CardStackGroup], consumedIDs: Set<UUID>, parentAnchorByChildID: [UUID: UUID]) {
        var membersByGroup: [UUID: [Card]] = [:]
        for card in candidates {
            if let groupID = card.manualGroupID {
                membersByGroup[groupID, default: []].append(card)
            }
        }

        var stacks: [CardStackGroup] = []
        var consumedIDs: Set<UUID> = []
        var parentByChild: [UUID: UUID] = [:]

        for (groupID, rawMembers) in membersByGroup {
            guard validGroupIDs.contains(groupID), rawMembers.count >= 2 else { continue }

            let ordered = rawMembers.sorted { lhs, rhs in
                let lCover = lhs.manualGroupIsCover == true
                let rCover = rhs.manualGroupIsCover == true
                if lCover != rCover { return lCover }
                let lo = lhs.manualGroupOrder ?? Int.max
                let ro = rhs.manualGroupOrder ?? Int.max
                if lo != ro { return lo < ro }
                return Card.defaultSortOrder(lhs, rhs)
            }

            let anchor = ordered[0]
            let allChildren = Array(ordered.dropFirst())
            consumedIDs.insert(anchor.id)
            for child in allChildren {
                consumedIDs.insert(child.id)
                parentByChild[child.id] = anchor.id
            }

            if !query.isEmpty {
                let anchorMatches = anchor.matches(query, privacy: privacy)
                let matchingChildren = allChildren.filter { $0.matches(query, privacy: privacy) }
                guard anchorMatches || !matchingChildren.isEmpty else { continue }
                stacks.append(
                    CardStackGroup(
                        anchor: anchor,
                        children: matchingChildren.isEmpty ? allChildren : matchingChildren,
                        forceExpanded: !matchingChildren.isEmpty,
                        kind: .manualPeer(groupID: groupID)
                    )
                )
            } else {
                stacks.append(
                    CardStackGroup(
                        anchor: anchor,
                        children: allChildren,
                        forceExpanded: false,
                        kind: .manualPeer(groupID: groupID)
                    )
                )
            }
        }

        stacks.sort { Card.allItemsSortOrder($0.anchor, $1.anchor) }
        return (stacks, consumedIDs, parentByChild)
    }

    private static func finalizePresentation(
        stacks: [CardStackGroup],
        singles: [Card],
        parentAnchorByChildID: [UUID: UUID]
    ) -> CardListPresentation {
        var visibleIDs: Set<UUID> = []
        visibleIDs.reserveCapacity(singles.count + stacks.count * 3)
        for stack in stacks {
            visibleIDs.insert(stack.anchor.id)
            for child in stack.children {
                visibleIDs.insert(child.id)
            }
        }
        for single in singles {
            visibleIDs.insert(single.id)
        }

        return CardListPresentation(
            stacks: stacks,
            singles: singles,
            showSections: !stacks.isEmpty && !singles.isEmpty,
            totalVisibleCount: visibleIDs.count,
            visibleCardIDs: visibleIDs,
            parentAnchorByChildID: parentAnchorByChildID
        )
    }
}

// MARK: - Scheme B Manual Drag, Hover-Intent & Magnetic Snap Constants

enum CardManualDragMetrics {
    static let holdDuration: CFTimeInterval = 0.65
    static let holdSilentGrace: CFTimeInterval = 0.14
    static let pressSelectionExitDuration: CFTimeInterval = 0.18
    static let touchSlopRadius: CGFloat = 8
    static let enterMagneticRadius: CGFloat = 18
    static let exitMagneticRadius: CGFloat = 22
    static let enterHorizontalRadius: CGFloat = 44
    static let exitHorizontalRadius: CGFloat = 52
    static let hoverIntentDwell: CFTimeInterval = 0.18
    static let detachIntentDwell: CFTimeInterval = 0.095
    static let hoverIntentSpeedLimit: CGFloat = 260
    static let magneticPull: CGFloat = 0.34
    static let dragFloatScale: CGFloat = 1.025
    static let returnFocusDuration: CGFloat = 0.18
    static let dragShrinkScale: CGFloat = 0.78
    static let targetGrowScale: CGFloat = 1.026
    static let nonMatchingDimAlpha: CGFloat = 0.34

    static func magneticNormalizedDistance(
        dy: CGFloat,
        dx: CGFloat,
        verticalRadius: CGFloat,
        horizontalRadius: CGFloat
    ) -> CGFloat {
        hypot(dy / max(1, verticalRadius), dx / max(1, horizontalRadius))
    }

    /// C1 radial falloff from 1.0 inside the center pocket (u <= 0.16) down to 0.0 at exit (u == 1.0),
    /// eliminating any position or scale step jump when pulling a card back out of a merge target.
    static func magneticTaper(normalizedExitDistance u: CGFloat) -> CGFloat {
        1 - CardStackMath.smoothstep(CardStackMath.clamp((u - 0.16) / 0.84, 0, 1))
    }
}

// MARK: - Stack Geometry & Physics Constants (Scheme B Prototype)

enum CardStackMetrics {
    static let parentHeight: CGFloat = 58
    static let childHeight: CGFloat = 54
    static let childGap: CGFloat = 5
    static let childTopGap: CGFloat = 6
    static let childIndent: CGFloat = 14
    static let peekOffsets: [CGFloat] = [4.5, 9.0, 13.5]
    // Left-edge stepped staircase (14 -> 21 -> 28pt) with right edge always flush with the parent card.
    static let peekIndents: [CGFloat] = [14, 21, 28]
    static let maxVisiblePeekLayers: Int = peekOffsets.count // 1 parent + 3 peeking children = 4 cards max
    static let deepCollapsedIndent: CGFloat = 35

    static let singleRowHeight: CGFloat = 56
    static let sectionHeadingHeight: CGFloat = 20
    static let sectionDividerHeight: CGFloat = 9
    static let stackSpacing: CGFloat = 8
    static let horizontalInset: CGFloat = 10
    static let topInset: CGFloat = 4
    static let bottomInset: CGFloat = 22
}

enum CardStackMath {
    static func clamp(_ value: CGFloat, _ lower: CGFloat, _ upper: CGFloat) -> CGFloat {
        min(upper, max(lower, value))
    }

    static func smoothstep(_ x: CGFloat) -> CGFloat {
        let t = clamp(x, 0, 1)
        return t * t * (3 - 2 * t)
    }

    /// Apple WWDC 2018 Fluid Interfaces rubber-band resistance formula.
    static func rubberband(overshoot: CGFloat, dimension: CGFloat, constant: CGFloat = 0.55) -> CGFloat {
        guard dimension > 0 else { return 0 }
        return (overshoot * dimension * constant) / (dimension + constant * abs(overshoot))
    }

    /// Apple Fluid Interfaces momentum projection for flick-to-expand/collapse gestures.
    static func projectMomentum(velocityPxPerSec: CGFloat, deceleration: CGFloat = 0.994) -> CGFloat {
        (velocityPxPerSec / 1000) * deceleration / (1 - deceleration)
    }

    static func collapsedChildY(index: Int) -> CGFloat {
        let peekSlot = min(index, CardStackMetrics.peekOffsets.count - 1)
        // Offset by (parentHeight - childHeight) so each child's bottom edge sits at parentHeight + peekOffsets[peekSlot].
        return CardStackMetrics.parentHeight - CardStackMetrics.childHeight + CardStackMetrics.peekOffsets[peekSlot]
    }

    static func collapsedStackHeight(childCount: Int) -> CGFloat {
        let layers = min(childCount, CardStackMetrics.maxVisiblePeekLayers)
        guard layers > 0 else { return CardStackMetrics.parentHeight }
        return CardStackMetrics.parentHeight + CardStackMetrics.peekOffsets[layers - 1]
    }

    static func expandedChildY(index: Int) -> CGFloat {
        CardStackMetrics.parentHeight
            + CardStackMetrics.childTopGap
            + CGFloat(index) * (CardStackMetrics.childHeight + CardStackMetrics.childGap)
    }

    static func expandedStackHeight(childCount: Int) -> CGFloat {
        guard childCount > 0 else { return CardStackMetrics.parentHeight }
        return CardStackMetrics.parentHeight
            + CardStackMetrics.childTopGap
            + CGFloat(childCount) * CardStackMetrics.childHeight
            + CGFloat(childCount - 1) * CardStackMetrics.childGap
            + 2
    }

    static func dragSpan(childCount: Int) -> CGFloat {
        max(120, expandedStackHeight(childCount: childCount) - collapsedStackHeight(childCount: childCount))
    }
}

// MARK: - Under-Damped Stack Spring + Inertial Cascade + Rubber-Band Engine

struct CardStackPhysicsState: Equatable {
    struct ChildSpring: Equatable {
        var progress: CGFloat
        var velocity: CGFloat
    }

    struct ChildGeometry: Equatable {
        let progress: CGFloat
        let y: CGFloat
        let height: CGFloat
        let indentX: CGFloat
        let scaleX: CGFloat
        let wrapOpacity: CGFloat
        let contentOpacity: CGFloat
        let isCardInteractive: Bool
        let isPeekInteractive: Bool
    }

    struct Geometry: Equatable {
        let totalHeight: CGFloat
        let chevronDegrees: CGFloat
        let railHeight: CGFloat
        let railOpacity: CGFloat
        let children: [ChildGeometry]
    }

    var progress: CGFloat
    var velocity: CGFloat = 0
    var target: CGFloat
    var isDragging: Bool = false
    var children: [ChildSpring]

    init(childCount: Int, expanded: Bool) {
        let initial: CGFloat = expanded ? 1 : 0
        self.progress = initial
        self.target = initial
        self.children = Array(repeating: ChildSpring(progress: initial, velocity: 0), count: max(0, childCount))
    }

    var isSettled: Bool {
        guard !isDragging else { return false }
        guard progress == target && velocity == 0 else { return false }
        return children.allSatisfy { $0.progress == target && $0.velocity == 0 }
    }

    private func childTravel(at index: Int) -> CGFloat {
        CardStackMath.expandedChildY(index: index) - CardStackMath.collapsedChildY(index: index)
    }

    /// Keep the original normalized tolerances for short travel, but bound the
    /// terminal correction to a tenth of a point even for very deep stacks.
    private func canSnap(progress: CGFloat, velocity: CGFloat, motionScale: CGFloat) -> Bool {
        let scale = max(1, motionScale)
        return abs(progress - target) < min(0.0008, 0.1 / scale)
            && abs(velocity) < min(0.0025, 0.5 / scale)
    }

    mutating func syncChildCount(_ count: Int) {
        let safeCount = max(0, count)
        if children.count == safeCount { return }
        if children.count < safeCount {
            let fill = ChildSpring(progress: progress, velocity: 0)
            children.append(contentsOf: repeatElement(fill, count: safeCount - children.count))
        } else {
            children.removeLast(children.count - safeCount)
        }
    }

    mutating func snap(expanded: Bool) {
        let val: CGFloat = expanded ? 1 : 0
        isDragging = false
        progress = val
        target = val
        velocity = 0
        for idx in children.indices {
            children[idx] = ChildSpring(progress: val, velocity: 0)
        }
    }

    mutating func launch(expanded: Bool, initialVelocity: CGFloat = 0, reduceMotion: Bool = false) {
        if reduceMotion {
            snap(expanded: expanded)
            return
        }
        isDragging = false
        target = expanded ? 1 : 0
        if initialVelocity != 0 {
            velocity = initialVelocity
        } else {
            velocity = expanded ? max(velocity, 1.35) : min(velocity, -1.2)
        }
    }

    mutating func applyDrag(startProgress: CGFloat, deltaY: CGFloat) {
        let span = CardStackMath.dragSpan(childCount: children.count)
        let raw = startProgress + deltaY / span
        if raw > 1 {
            progress = 1 + CardStackMath.rubberband(overshoot: (raw - 1) * span, dimension: 150, constant: 0.55) / span
        } else if raw < 0 {
            progress = CardStackMath.rubberband(overshoot: raw * span, dimension: 90, constant: 0.55) / span
        } else {
            progress = raw
        }
        velocity = 0
        isDragging = true
    }

    func dragReleaseDecision(velocityPxPerSec: CGFloat) -> (shouldExpand: Bool, launchVelocity: CGFloat) {
        let span = CardStackMath.dragSpan(childCount: children.count)
        let projectedY = progress * span + CardStackMath.projectMomentum(velocityPxPerSec: velocityPxPerSec, deceleration: 0.994)
        let shouldExpand = projectedY > span * 0.42
        let launchVelocity = CardStackMath.clamp(velocityPxPerSec / span, -7, 7)
        return (shouldExpand, launchVelocity)
    }

    /// Advances main and per-child springs by `dt` seconds. Returns `false` only
    /// when not dragging and every spring is exactly at target with zero velocity.
    @discardableResult
    mutating func step(dt rawDt: TimeInterval) -> Bool {
        let dt = CGFloat(min(max(rawDt, 1.0 / 240.0), 1.0 / 30.0))
        if isSettled { return false }

        let count = children.count
        let expanding = target > 0.5
        let cascadeStep: CGFloat = expanding ? 0.048 : 0.035

        if !isDragging {
            // Under-damped spring on expand (ζ≈0.62) for lively feel; critically damped on collapse (ζ=1.0)
            // so folded cards settle cleanly without rebounding and jolting the next stack's Y position.
            let k: CGFloat = expanding ? 205 : 320
            let c: CGFloat = expanding ? 17.8 : 2 * sqrt(320)
            let disp = progress - target
            let acc = -k * disp - c * velocity
            velocity += acc * dt
            progress += velocity * dt

            // A main-progress correction also moves each child's staggered
            // destination. Bound that amplified travel before snapping the driver.
            let motionScale = count > 0
                ? childTravel(at: count - 1) * (1 + CGFloat(count - 1) * cascadeStep)
                : 1
            if canSnap(progress: progress, velocity: velocity, motionScale: motionScale) {
                progress = target
                velocity = 0
            }
        }

        for i in 0..<count {
            var ch = children[i]
            let stagger = CGFloat(expanding ? i : count - 1 - i) * cascadeStep
            let clampedP = CardStackMath.clamp(progress, 0, 1)
            let desired: CGFloat
            if isDragging {
                desired = progress
            } else if target > 0.5 {
                desired = max(0, progress - stagger * (1 - clampedP))
            } else {
                desired = min(1, progress + stagger * clampedP)
            }

            let kChild: CGFloat = expanding
                ? max(160, 240 - CGFloat(i) * 11)
                : max(220, 320 - CGFloat(i) * 12)
            let cChild: CGFloat = expanding
                ? max(16.2, 20.6 - CGFloat(i) * 0.55)
                : 2 * sqrt(kChild)
            let disp = ch.progress - desired
            let acc = -kChild * disp - cChild * ch.velocity
            ch.velocity += acc * dt
            ch.progress += ch.velocity * dt

            // Only finalize children once their driver is exact; otherwise a
            // subsequent tick can pull a snapped child away from its endpoint.
            if !isDragging && progress == target && velocity == 0
                && canSnap(progress: ch.progress, velocity: ch.velocity, motionScale: childTravel(at: i)) {
                ch.progress = target
                ch.velocity = 0
            }
            children[i] = ch
        }

        return !isSettled
    }

    func geometry() -> Geometry {
        let count = children.count
        let baseHeight = CardStackMath.collapsedStackHeight(childCount: count)
        var maxBottom = baseHeight
        var childGeoms: [ChildGeometry] = []
        childGeoms.reserveCapacity(count)

        for i in 0..<count {
            let cp = children[i].progress
            let collapsedY = CardStackMath.collapsedChildY(index: i)
            let collapsedIndent = i < CardStackMetrics.peekIndents.count
                ? CardStackMetrics.peekIndents[i]
                : CardStackMetrics.deepCollapsedIndent
            let targetY = CardStackMath.expandedChildY(index: i)

            let y: CGFloat
            if cp >= 0 && cp <= 1 {
                y = collapsedY + (targetY - collapsedY) * cp
            } else if cp > 1 {
                let extra = cp - 1
                let stretch = CardStackMath.rubberband(
                    overshoot: extra * (74 + CGFloat(i) * 20),
                    dimension: 115,
                    constant: 0.65
                )
                y = targetY + stretch
            } else {
                let compress = CardStackMath.rubberband(overshoot: cp * 22, dimension: 24, constant: 0.5)
                y = max(0, collapsedY + compress)
            }

            let scaleT = CardStackMath.clamp(cp, 0, 1)
            let easeT = CardStackMath.smoothstep(scaleT)
            let scaleX: CGFloat = 1
            let indentX = collapsedIndent + (CardStackMetrics.childIndent - collapsedIndent) * easeT

            let wrapOpacity: CGFloat
            if i >= CardStackMetrics.maxVisiblePeekLayers {
                wrapOpacity = CardStackMath.smoothstep(CardStackMath.clamp((cp - 0.04) / 0.32, 0, 1))
            } else if i == 0 {
                wrapOpacity = 1
            } else if i == 1 {
                wrapOpacity = 0.94 + 0.06 * scaleT
            } else {
                wrapOpacity = 0.86 + 0.14 * scaleT
            }

            let contentOpacity = CardStackMath.smoothstep(CardStackMath.clamp((cp - 0.18) / 0.45, 0, 1))
            // Use the actual, fixed child frame height throughout the motion.
            // Include deep children continuously: the old cp > 0.01 gate could
            // introduce a large height jump when their travel spans many rows.
            maxBottom = max(maxBottom, y + CardStackMetrics.childHeight)

            childGeoms.append(
                ChildGeometry(
                    progress: cp,
                    y: y,
                    height: CardStackMetrics.childHeight,
                    indentX: indentX,
                    scaleX: scaleX,
                    wrapOpacity: wrapOpacity,
                    contentOpacity: contentOpacity,
                    isCardInteractive: cp > 0.35,
                    isPeekInteractive: i < CardStackMetrics.maxVisiblePeekLayers && progress < 0.15
                )
            )
        }

        let liveHeight = max(CardStackMetrics.parentHeight, maxBottom)
        let chevronDegrees = CardStackMath.clamp(progress, -0.1, 1.15) * 180
        let railOpacity = CardStackMath.smoothstep(CardStackMath.clamp((progress - 0.15) / 0.55, 0, 1))
        let lastChildCenter = count > 0
            ? CardStackMath.expandedChildY(index: count - 1) + CardStackMetrics.childHeight * 0.5 - CardStackMetrics.parentHeight
            : 0
        let rawRailH = max(0, liveHeight - CardStackMetrics.parentHeight - CardStackMetrics.childHeight * 0.5)
        let railHeight = count > 0 ? min(rawRailH, lastChildCenter + 18) : 0

        return Geometry(
            totalHeight: liveHeight,
            chevronDegrees: chevronDegrees,
            railHeight: railHeight,
            railOpacity: railOpacity,
            children: childGeoms
        )
    }
}

import AppKit
import QuartzCore
import SwiftUI

/// Fixed-center in-window Settings modal mounted inside the main window above a 26% dark backdrop.
/// Staying inside a single NSWindow eliminates multi-window Z-order fights, drag stutter, and cross-app occlusion.
@MainActor
final class SettingsWindowController {
    static let defaultContentSize = NSSize(width: 782, height: 548)
    static let backdropAlpha: CGFloat = ModalBackdropView.standardAlpha
    private static let outerMargin: CGFloat = 24
    private static let cornerRadius: CGFloat = 14
    private static let monitoredEvents: NSEvent.EventTypeMask = [
        .keyDown,
        .leftMouseDown, .leftMouseUp, .leftMouseDragged,
        .rightMouseDown, .rightMouseUp, .rightMouseDragged,
        .otherMouseDown, .otherMouseUp, .otherMouseDragged,
        .mouseMoved, .cursorUpdate, .scrollWheel
    ]

    private let vault: VaultStore
    private let onPreferenceChange: () -> Void
    private let onVisibilityChange: ((Bool) -> Void)?
    private let overlayController = VaultFloatingOverlayController()

    private weak var hostWindow: NSWindow?
    private var backdropView: ModalBackdropView?
    private var cardWrapperView: SettingsModalCardView?
    private var hostingView: NonDraggableHostingView<SettingsRootView>?
    private let eventMonitor = SettingsEventMonitor()

    private(set) var isPresented = false

    init(
        vault: VaultStore,
        onPreferenceChange: @escaping () -> Void,
        onVisibilityChange: ((Bool) -> Void)? = nil
    ) {
        self.vault = vault
        self.onPreferenceChange = onPreferenceChange
        self.onVisibilityChange = onVisibilityChange
    }

    func present(centeredIn parentWindow: NSWindow?) {
        guard let parentWindow, let contentView = parentWindow.contentView else { return }

        if isPresented, hostWindow === parentWindow, let backdropView, let cardWrapperView {
            if backdropView.superview !== contentView {
                backdropView.removeFromSuperview()
                ModalBackdropView.pin(backdropView, in: contentView)
            }
            if cardWrapperView.superview !== contentView {
                cardWrapperView.removeFromSuperview()
                pinCard(cardWrapperView, in: contentView, above: backdropView)
            }
            return
        }

        close(animated: false)

        hostWindow = parentWindow
        isPresented = true
        onVisibilityChange?(true)
        parentWindow.makeFirstResponder(nil)

        let scrim = ModalBackdropView.attach(to: contentView, alpha: Self.backdropAlpha)
        backdropView = scrim

        let hostView: NonDraggableHostingView<SettingsRootView>
        if let existing = hostingView {
            hostView = existing
        } else {
            let rootView = SettingsRootView(
                vault: vault,
                overlayController: overlayController,
                onPreferenceChange: onPreferenceChange,
                onClose: { [weak self] in self?.close(animated: true) }
            )
            let created = NonDraggableHostingView(rootView: rootView)
            created.sizingOptions = []
            hostingView = created
            hostView = created
        }

        let card = SettingsModalCardView(contentView: hostView, cornerRadius: Self.cornerRadius)
        pinCard(card, in: contentView, above: scrim)
        cardWrapperView = card
        contentView.layoutSubtreeIfNeeded()

        installEventMonitor()

        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            card.alphaValue = 0
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.15
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                card.animator().alphaValue = 1
            }
        }
    }

    func close(animated: Bool = false) {
        guard isPresented || backdropView != nil || cardWrapperView != nil else { return }
        overlayController.dismiss()
        eventMonitor.remove()

        let scrim = backdropView
        let card = cardWrapperView
        let host = hostingView
        backdropView = nil
        cardWrapperView = nil
        hostingView = nil
        hostWindow = nil
        isPresented = false
        onVisibilityChange?(false)

        scrim?.dismiss(animated: animated)
        if let card {
            card.isDismissing = true
            if animated, card.superview != nil, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                NSAnimationContext.runAnimationGroup({ ctx in
                    ctx.duration = 0.12
                    card.animator().alphaValue = 0
                }, completionHandler: { [weak card] in
                    Task { @MainActor in
                        _ = host
                        card?.removeFromSuperview()
                    }
                })
            } else {
                card.removeFromSuperview()
            }
        }
    }

    private func pinCard(_ card: NSView, in contentView: NSView, above scrim: NSView) {
        contentView.addSubview(card, positioned: .above, relativeTo: scrim)

        let preferredWidth = card.widthAnchor.constraint(equalToConstant: Self.defaultContentSize.width)
        preferredWidth.priority = .defaultHigh
        let preferredHeight = card.heightAnchor.constraint(equalToConstant: Self.defaultContentSize.height)
        preferredHeight.priority = .defaultHigh

        NSLayoutConstraint.activate([
            card.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
            card.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            preferredWidth,
            preferredHeight,
            card.widthAnchor.constraint(lessThanOrEqualTo: contentView.widthAnchor, constant: -Self.outerMargin * 2),
            card.heightAnchor.constraint(lessThanOrEqualTo: contentView.heightAnchor, constant: -Self.outerMargin * 2),
            card.widthAnchor.constraint(greaterThanOrEqualToConstant: 640),
            card.heightAnchor.constraint(greaterThanOrEqualToConstant: 440)
        ])
    }

    private func installEventMonitor() {
        guard eventMonitor.token == nil else { return }
        eventMonitor.token = NSEvent.addLocalMonitorForEvents(matching: Self.monitoredEvents) { [weak self] event in
            guard let self,
                  self.isPresented,
                  let hostWindow = self.hostWindow,
                  event.window === hostWindow,
                  hostWindow.attachedSheet == nil else {
                return event
            }
            if event.type != .keyDown {
                if let card = self.cardWrapperView, let contentView = hostWindow.contentView {
                    let pt = contentView.convert(event.locationInWindow, from: nil)
                    if !card.frame.contains(pt) {
                        NSCursor.arrow.set()
                        if Self.hitsStandardWindowButton(event, in: hostWindow) {
                            return event
                        }
                        if event.type == .mouseMoved {
                            return event
                        }
                        return nil
                    }
                }
                return event
            }
            // Esc closes an open Settings dropdown first, otherwise closes the Settings modal itself.
            if event.keyCode == 53 {
                if self.overlayController.active != nil {
                    self.overlayController.dismiss()
                } else {
                    self.close(animated: true)
                }
                return nil
            }
            // Block workspace-only shortcuts (e.g. ⌘E Edit / ⌘S Save / ⌘N New / ⌘F Search) while Settings is open.
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            if flags == .command,
               let key = event.charactersIgnoringModifiers?.lowercased(),
               key == "e" || key == "s" || key == "n" || key == "f" {
                return nil
            }
            return event
        }
    }

    private static func hitsStandardWindowButton(_ event: NSEvent, in window: NSWindow) -> Bool {
        for kind: NSWindow.ButtonType in [.closeButton, .miniaturizeButton, .zoomButton] {
            if let btn = window.standardWindowButton(kind),
               let superview = btn.superview {
                let pt = superview.convert(event.locationInWindow, from: nil)
                if btn.frame.contains(pt) {
                    return true
                }
            }
        }
        return false
    }
}

/// Outer shadow + inner continuous-corner clip container that blocks window-background dragging.
@MainActor
private final class SettingsModalCardView: NSView {
    private let clipView = NSView()
    private let borderLayer = CAShapeLayer()
    private let cornerRadius: CGFloat
    var isDismissing = false

    init(contentView: NSView, cornerRadius: CGFloat) {
        self.cornerRadius = cornerRadius
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true

        shadow = NSShadow()
        layer?.shadowColor = NSColor.black.cgColor
        layer?.shadowOpacity = 0.28
        layer?.shadowRadius = 26
        layer?.shadowOffset = NSSize(width: 0, height: -10)

        clipView.translatesAutoresizingMaskIntoConstraints = false
        clipView.wantsLayer = true
        clipView.layer?.cornerRadius = cornerRadius
        clipView.layer?.cornerCurve = .continuous
        clipView.layer?.masksToBounds = true
        addSubview(clipView)

        contentView.translatesAutoresizingMaskIntoConstraints = false
        clipView.addSubview(contentView)

        borderLayer.fillColor = nil
        borderLayer.lineWidth = 1.0
        clipView.layer?.addSublayer(borderLayer)

        NSLayoutConstraint.activate([
            clipView.topAnchor.constraint(equalTo: topAnchor),
            clipView.bottomAnchor.constraint(equalTo: bottomAnchor),
            clipView.leadingAnchor.constraint(equalTo: leadingAnchor),
            clipView.trailingAnchor.constraint(equalTo: trailingAnchor),

            contentView.topAnchor.constraint(equalTo: clipView.topAnchor),
            contentView.bottomAnchor.constraint(equalTo: clipView.bottomAnchor),
            contentView.leadingAnchor.constraint(equalTo: clipView.leadingAnchor),
            contentView.trailingAnchor.constraint(equalTo: clipView.trailingAnchor)
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var mouseDownCanMoveWindow: Bool { false }
    override var wantsUpdateLayer: Bool { true }

    override func layout() {
        super.layout()
        let rect = bounds
        if rect.width > 0, rect.height > 0 {
            let cgPath = CGPath(roundedRect: rect, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)
            layer?.shadowPath = cgPath
            borderLayer.frame = rect
            borderLayer.path = cgPath
        }
    }

    override func updateLayer() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            clipView.layer?.backgroundColor = VaultColor.detailBg.cgColor
            borderLayer.strokeColor = VaultColor.cardBorder.cgColor
        }
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isDismissing else { return nil }
        return super.hitTest(point)
    }
}

private final class NonDraggableHostingView<Content: View>: NSHostingView<Content> {
    override var mouseDownCanMoveWindow: Bool { false }
}

private final class SettingsEventMonitor {
    var token: Any?

    func remove() {
        if let token {
            NSEvent.removeMonitor(token)
            self.token = nil
        }
    }

    deinit {
        remove()
    }
}

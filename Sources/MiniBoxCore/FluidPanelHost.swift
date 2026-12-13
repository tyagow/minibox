import AppKit
import Observation
import QuartzCore
import SwiftUI

/// Tiered keyboard-focus policy for independent fluid panels (Astra 6.3 × Neon converged contract).
public enum FluidFocusPolicy: Equatable, Sendable {
    /// Never takes keyboard focus (`Faixa`, `Resposta`).
    case passive
    /// Takes focus only when an interactive control/selection requests it (`Lente`).
    case keyOnDemand
    /// Takes focus reliably on first click without activating `NSApp` (`Leitura`).
    case keyOnClick
}

/// Independent borderless, non-activating, opaque-interior Obsidian panel.
/// Zero `.moveToActiveSpace`, `hidesOnDeactivate = false`, and native WindowServer click-through on transparent outer corners.
@MainActor
public final class FluidPanel: NSPanel {
    public var focusPolicy: FluidFocusPolicy = .passive {
        didSet {
            becomesKeyOnlyIfNeeded = (focusPolicy == .keyOnDemand)
        }
    }
    public var onEscape: (() -> Void)?
    public var onKeyDown: ((NSEvent) -> Bool)?
    public var onPerformKeyEquivalent: ((NSEvent) -> Bool)?

    public override var canBecomeKey: Bool { focusPolicy != .passive }
    public override var canBecomeMain: Bool { false }

    public static func make(frame: NSRect, focusPolicy: FluidFocusPolicy, accessibilityTitle: String) -> FluidPanel {
        let panel = FluidPanel(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.focusPolicy = focusPolicy
        panel.becomesKeyOnlyIfNeeded = (focusPolicy == .keyOnDemand)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        panel.level = .floating
        // R11: Never combine `.canJoinAllSpaces` with `.moveToActiveSpace`.
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.setAccessibilityTitle(accessibilityTitle)
        return panel
    }

    public override func cancelOperation(_ sender: Any?) {
        if let onEscape {
            onEscape()
        } else {
            super.cancelOperation(sender)
        }
    }

    public override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if let onPerformKeyEquivalent, onPerformKeyEquivalent(event) {
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    public override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, let onKeyDown, onKeyDown(event) {
            return
        }
        super.sendEvent(event)
    }
}

/// First-mouse hosting view so passive non-key Fluid panels (`Faixa`, `Resposta`) deliver clicks to SwiftUI Buttons on click #1.
@MainActor
private final class FluidHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Weak trampoline keeping `CADisplayLink` free of retain cycles and safe under Swift 6.1 strict concurrency.
@MainActor
private final class FluidDisplayLinkProxy: NSObject {
    private let onTick: @MainActor (CADisplayLink) -> Void

    init(onTick: @escaping @MainActor (CADisplayLink) -> Void) {
        self.onTick = onTick
    }

    @objc func tick(_ link: CADisplayLink) {
        onTick(link)
    }
}

/// Shared `@MainActor` spatial coordinator driving up to 4 independent `FluidPanel` satellites with Split-Plane 120Hz motion.
/// Inside the `CADisplayLink` tick, ONLY pixel-snapped `panel.setFrameOrigin(_:)` is called (zero resize, zero shadow churn).
@MainActor @Observable
public final class FluidSceneCoordinator {
    public static let shared = FluidSceneCoordinator()

    public struct SatelliteState {
        public let role: FluidSatelliteRole
        public let panel: FluidPanel
        public var baseFrame: CGRect
        public var isManuallyPositioned: Bool
        public var isManuallyResized: Bool
        public var isProtected: Bool
        public var isDismissing: Bool
        public var onManualMove: ((CGRect) -> Void)?
        public var onManualResize: ((CGRect) -> Void)?
        public var onDismissComplete: (() -> Void)?
    }

    @ObservationIgnored private var satellites: [FluidSatelliteRole: SatelliteState] = [:]
    @ObservationIgnored private var engine = FluidSpringEngine()
    @ObservationIgnored private var displayLink: CADisplayLink?
    @ObservationIgnored private var displayLinkProxy: FluidDisplayLinkProxy?
    @ObservationIgnored private var lastTimestamp: CFTimeInterval?
    @ObservationIgnored private var activeDragRole: FluidSatelliteRole?
    @ObservationIgnored private var activeResizeRole: FluidSatelliteRole?
    @ObservationIgnored private var screenObserver: NSObjectProtocol?

    public private(set) var visibleRoles: Set<FluidSatelliteRole> = []

    /// Diagnostic counter for tests proving zero `setFrameSize` mutations occur inside display-link ticks.
    @ObservationIgnored public private(set) var originOnlyTickCount: Int = 0

    public init() {
        if NSApp != nil {
            screenObserver = NotificationCenter.default.addObserver(
                forName: NSApplication.didChangeScreenParametersNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.clampAllSatellitesToVisibleScreens()
                }
            }
        }
    }

    public func panel(for role: FluidSatelliteRole) -> FluidPanel? {
        satellites[role]?.panel
    }

    public func frame(for role: FluidSatelliteRole) -> CGRect? {
        satellites[role]?.panel.frame ?? satellites[role]?.baseFrame
    }

    public func isVisible(_ role: FluidSatelliteRole) -> Bool {
        satellites[role]?.panel.isVisible == true && satellites[role]?.isDismissing == false
    }

    public func occupiedFrames(excluding excluded: Set<FluidSatelliteRole> = []) -> [CGRect] {
        satellites.values
            .filter { !excluded.contains($0.role) && !$0.isDismissing && $0.panel.isVisible }
            .map { $0.baseFrame }
    }

    /// Shows or updates a typed satellite. Frame sizes commit once outside the spring loop; origins glide at 120Hz.
    @discardableResult
    public func upsert<Content: View>(
        role: FluidSatelliteRole,
        targetFrame: CGRect,
        bloomFrom anchorFrame: CGRect? = nil,
        focusPolicy: FluidFocusPolicy,
        accessibilityTitle: String,
        isProtected: Bool = false,
        isManuallyPositioned: Bool = false,
        isManuallyResized: Bool = false,
        profile: FluidSpringProfile = .bloom,
        onEscape: (() -> Void)? = nil,
        onKeyDown: ((NSEvent) -> Bool)? = nil,
        onPerformKeyEquivalent: ((NSEvent) -> Bool)? = nil,
        onManualMove: ((CGRect) -> Void)? = nil,
        onManualResize: ((CGRect) -> Void)? = nil,
        content: Content
    ) -> FluidPanel {
        let calm = isCalmEnvironment()
        let visible = screenVisibleFrame(for: targetFrame)
        let clampedTarget = FluidSpatialLayout.clamp(targetFrame, to: visible)
        let startOrigin: CGPoint
        if let existing = satellites[role] {
            let existingStart = existing.panel.frame.origin
            existing.panel.focusPolicy = focusPolicy
            existing.panel.onEscape = onEscape
            existing.panel.onKeyDown = onKeyDown
            existing.panel.onPerformKeyEquivalent = onPerformKeyEquivalent

            // Preserve existing FluidHostingView when type matches so SwiftUI @State / @FocusState survives updates.
            let hostView: NSView
            if let typedHost = existing.panel.contentView as? FluidHostingView<Content> {
                typedHost.rootView = content
                hostView = typedHost
            } else {
                let host = FluidHostingView(rootView: content)
                host.sizingOptions = []
                existing.panel.contentView = host
                hostView = host
            }

            // Commit size changes strictly outside the display-link loop, clamped cleanly inside the visible screen.
            if existing.panel.frame.size != clampedTarget.size {
                let safeIntermediate = FluidSpatialLayout.clamp(CGRect(origin: existingStart, size: clampedTarget.size), to: visible)
                existing.panel.setFrame(safeIntermediate, display: true)
                existing.panel.invalidateShadow()
                startOrigin = safeIntermediate.origin
            } else {
                startOrigin = existingStart
            }

            satellites[role]?.baseFrame = clampedTarget
            satellites[role]?.isProtected = isProtected
            satellites[role]?.isManuallyPositioned = isManuallyPositioned
            satellites[role]?.isManuallyResized = isManuallyResized
            satellites[role]?.isDismissing = false
            satellites[role]?.onManualMove = onManualMove
            satellites[role]?.onManualResize = onManualResize
            satellites[role]?.onDismissComplete = nil

            if calm || !existing.panel.occlusionState.contains(.visible) {
                engine.snap(clampedTarget.origin, for: role.rawValue)
                existing.panel.setFrameOrigin(FluidSpringEngine.snapToPixel(clampedTarget.origin, backingScale: existing.panel.backingScaleFactor))
            } else {
                engine.setTarget(clampedTarget.origin, for: role.rawValue, startOrigin: startOrigin, profile: profile)
                ensureDisplayLink(hostView: hostView)
            }
            existing.panel.orderFrontRegardless()
            visibleRoles.insert(role)
            return existing.panel
        }

        if let anchorFrame, !calm {
            let rawStart = FluidSpatialLayout.bloomStartOrigin(for: clampedTarget, from: anchorFrame)
            startOrigin = FluidSpatialLayout.clamp(CGRect(origin: rawStart, size: clampedTarget.size), to: visible).origin
        } else {
            startOrigin = clampedTarget.origin
        }

        let initialFrame = CGRect(origin: startOrigin, size: clampedTarget.size)
        let panel = FluidPanel.make(frame: initialFrame, focusPolicy: focusPolicy, accessibilityTitle: accessibilityTitle)
        panel.onEscape = onEscape
        panel.onKeyDown = onKeyDown
        panel.onPerformKeyEquivalent = onPerformKeyEquivalent

        let host = FluidHostingView(rootView: content)
        host.sizingOptions = []
        panel.contentView = host

        MiniBoxWindowDragInstaller.install(on: panel, policy: MiniBoxWindowDragPolicy(
            shouldAllowDrag: { [weak self] in
                self?.activeResizeRole == nil
            },
            onBegin: { [weak self] in
                self?.beginDrag(role: role)
            },
            onMove: { [weak self] window in
                self?.continueDrag(role: role, frame: window.frame)
            },
            onEnd: { [weak self] window in
                self?.endDrag(role: role, frame: window.frame)
            }
        ))

        satellites[role] = SatelliteState(
            role: role,
            panel: panel,
            baseFrame: clampedTarget,
            isManuallyPositioned: isManuallyPositioned,
            isManuallyResized: isManuallyResized,
            isProtected: isProtected,
            isDismissing: false,
            onManualMove: onManualMove,
            onManualResize: onManualResize,
            onDismissComplete: nil
        )
        visibleRoles.insert(role)
        panel.orderFrontRegardless()

        if calm || !panel.occlusionState.contains(.visible) {
            engine.snap(clampedTarget.origin, for: role.rawValue)
            panel.setFrameOrigin(FluidSpringEngine.snapToPixel(clampedTarget.origin, backingScale: panel.backingScaleFactor))
        } else {
            engine.setTarget(clampedTarget.origin, for: role.rawValue, startOrigin: startOrigin, profile: profile)
            ensureDisplayLink(hostView: host)
        }

        return panel
    }

    /// Smoothly retracts a satellite toward `anchorFrame` (if provided) and tears down its window cleanly.
    public func dismiss(role: FluidSatelliteRole, retractTo anchorFrame: CGRect? = nil, immediate: Bool = false) {
        guard let state = satellites[role] else { return }
        let calm = immediate || isCalmEnvironment() || !state.panel.isVisible || !state.panel.occlusionState.contains(.visible)
        if calm || anchorFrame == nil {
            teardown(role: role)
            return
        }

        let retractOrigin = FluidSpatialLayout.bloomStartOrigin(for: state.panel.frame, from: anchorFrame!, distance: 16)
        satellites[role]?.isDismissing = true
        satellites[role]?.onDismissComplete = { [weak self] in
            self?.teardown(role: role)
        }
        engine.setTarget(retractOrigin, for: role.rawValue, startOrigin: state.panel.frame.origin, profile: .retract)
        if let view = state.panel.contentView {
            ensureDisplayLink(hostView: view)
        } else {
            teardown(role: role)
        }
    }

    public func dismissAll(immediate: Bool = true) {
        let roles = Array(satellites.keys)
        for role in roles {
            dismiss(role: role, immediate: immediate)
        }
    }

    public func setProtected(_ protected: Bool, for role: FluidSatelliteRole) {
        satellites[role]?.isProtected = protected
    }

    /// Updates only the resting target origin of an existing panel (e.g., when a sibling moves) using the 120Hz spring engine.
    public func glide(role: FluidSatelliteRole, to origin: CGPoint, profile: FluidSpringProfile = .reposition) {
        guard let state = satellites[role], !state.isDismissing else { return }
        satellites[role]?.baseFrame.origin = origin
        if isCalmEnvironment() || !state.panel.occlusionState.contains(.visible) {
            engine.snap(origin, for: role.rawValue)
            state.panel.setFrameOrigin(FluidSpringEngine.snapToPixel(origin, backingScale: state.panel.backingScaleFactor))
            return
        }
        engine.setTarget(origin, for: role.rawValue, startOrigin: state.panel.frame.origin, profile: profile)
        if let view = state.panel.contentView {
            ensureDisplayLink(hostView: view)
        }
    }

    /// Smoothly updates a panel's size anchored to its top edge (`maxY`) strictly outside `CADisplayLink`.
    public func updateContentSize(role: FluidSatelliteRole, size: CGSize, respectManualResize: Bool = true) {
        guard let state = satellites[role], !state.isDismissing else { return }
        if respectManualResize, state.isManuallyResized { return }
        let visible = screenVisibleFrame(for: state.panel.frame)
        let target = FluidSpatialLayout.resizeAnchoredTop(current: state.panel.frame, newSize: size, in: visible)
        guard target != state.panel.frame else { return }
        satellites[role]?.baseFrame = target
        engine.snap(target.origin, for: role.rawValue)
        state.panel.setFrame(target, display: true)
        state.panel.invalidateShadow()
    }

    public func isManuallyResized(_ role: FluidSatelliteRole) -> Bool {
        satellites[role]?.isManuallyResized == true
    }

    public func clearManualResize(_ role: FluidSatelliteRole) {
        satellites[role]?.isManuallyResized = false
    }

    // MARK: - Live Edge & Corner Resize (Outside CADisplayLink — Zero Split-Plane Violation)

    public func beginResize(role: FluidSatelliteRole) {
        activeResizeRole = role
        if let frame = satellites[role]?.panel.frame {
            engine.snap(frame.origin, for: role.rawValue)
        }
    }

    public func continueResize(role: FluidSatelliteRole, frame: CGRect) {
        guard activeResizeRole == role, let state = satellites[role] else { return }
        satellites[role]?.baseFrame = frame
        engine.snap(frame.origin, for: role.rawValue)
        state.panel.setFrame(frame, display: true, animate: false)
    }

    public func endResize(role: FluidSatelliteRole, frame: CGRect) {
        activeResizeRole = nil
        guard let state = satellites[role] else { return }
        let visible = screenVisibleFrame(for: frame)
        let clamped = FluidSpatialLayout.clamp(frame, to: visible)
        satellites[role]?.baseFrame = clamped
        satellites[role]?.isManuallyResized = true
        engine.snap(clamped.origin, for: role.rawValue)
        state.panel.setFrame(clamped, display: true, animate: false)
        state.panel.invalidateShadow()
        state.onManualResize?(clamped)

        // If resized panel now covers >= 15% of an unpinned auto-placed sibling, glide the sibling cleanly out of the way.
        for (otherRole, other) in satellites where otherRole != role && !other.isDismissing && other.panel.isVisible {
            let locked = other.isProtected || other.isManuallyPositioned || other.panel.isKeyWindow
            let otherBlockers = satellites.values
                .filter { $0.role != role && $0.role != otherRole && !$0.isDismissing && $0.panel.isVisible }
                .map(\.baseFrame)
            if let relocated = FluidSpatialLayout.resolveDropDisplacedSibling(
                dropped: clamped,
                sibling: other.baseFrame,
                isProtected: locked,
                protectedRects: otherBlockers,
                in: visible
            ) {
                satellites[otherRole]?.baseFrame = relocated
                glide(role: otherRole, to: relocated.origin, profile: .reposition)
            }
        }
    }

    // MARK: - 3-Phase Hybrid Drag Physics

    private func beginDrag(role: FluidSatelliteRole) {
        activeDragRole = role
        if let frame = satellites[role]?.panel.frame {
            engine.snap(frame.origin, for: role.rawValue)
        }
    }

    private func continueDrag(role: FluidSatelliteRole, frame: CGRect) {
        guard activeDragRole == role, satellites[role] != nil else { return }
        satellites[role]?.baseFrame = frame
        engine.snap(frame.origin, for: role.rawValue)

        guard !isCalmEnvironment() else { return }
        let visible = screenVisibleFrame(for: frame)

        // Bounded calm ripple (<= 12pt) for the nearest unpinned auto-placed sibling only.
        var nearestSibling: (role: FluidSatelliteRole, distance: CGFloat)?
        for (otherRole, other) in satellites where otherRole != role && !other.isDismissing && other.panel.isVisible {
            let locked = other.isProtected || other.isManuallyPositioned || other.panel.isKeyWindow
            if locked { continue }
            let d = FluidSpatialLayout.edgeDistance(frame, other.baseFrame)
            if nearestSibling == nil || d < nearestSibling!.distance {
                nearestSibling = (otherRole, d)
            }
        }

        for (otherRole, other) in satellites where otherRole != role && !other.isDismissing && other.panel.isVisible {
            let isNearest = nearestSibling?.role == otherRole
            let locked = other.isProtected || other.isManuallyPositioned || other.panel.isKeyWindow
            let offset = isNearest
                ? FluidSpatialLayout.dragRippleOffset(dragged: frame, sibling: other.baseFrame, isProtected: locked)
                : .zero
            let desired = CGRect(
                x: other.baseFrame.origin.x + offset.dx,
                y: other.baseFrame.origin.y + offset.dy,
                width: other.baseFrame.width,
                height: other.baseFrame.height
            )
            let clamped = FluidSpatialLayout.clamp(desired, to: visible)
            engine.setTarget(clamped.origin, for: otherRole.rawValue, startOrigin: other.panel.frame.origin, profile: .ripple)
            if let view = other.panel.contentView {
                ensureDisplayLink(hostView: view)
            }
        }
    }

    private func endDrag(role: FluidSatelliteRole, frame: CGRect) {
        activeDragRole = nil
        guard let draggedState = satellites[role] else { return }
        let visible = screenVisibleFrame(for: frame)
        let siblingFrames = satellites.values
            .filter { $0.role != role && !$0.isDismissing && $0.panel.isVisible }
            .map(\.baseFrame)

        let snappedOrigin = FluidSpatialLayout.magneticSnapOrigin(for: frame, near: siblingFrames, in: visible)
        let finalDropped = CGRect(origin: snappedOrigin, size: frame.size)
        satellites[role]?.baseFrame = finalDropped
        satellites[role]?.isManuallyPositioned = true
        draggedState.onManualMove?(finalDropped)

        if isCalmEnvironment() || !draggedState.panel.occlusionState.contains(.visible) {
            engine.snap(finalDropped.origin, for: role.rawValue)
            draggedState.panel.setFrameOrigin(FluidSpringEngine.snapToPixel(finalDropped.origin, backingScale: draggedState.panel.backingScaleFactor))
        } else {
            engine.setTarget(finalDropped.origin, for: role.rawValue, startOrigin: frame.origin, profile: .reposition)
            if let view = draggedState.panel.contentView {
                ensureDisplayLink(hostView: view)
            }
        }

        // Phase 3b: Return rippled siblings to base OR smoothly re-slot if dropped overlapping >= 15%.
        for (otherRole, other) in satellites where otherRole != role && !other.isDismissing && other.panel.isVisible {
            let locked = other.isProtected || other.isManuallyPositioned || other.panel.isKeyWindow
            let otherBlockers = satellites.values
                .filter { $0.role != role && $0.role != otherRole && !$0.isDismissing && $0.panel.isVisible }
                .map(\.baseFrame)
            if let relocated = FluidSpatialLayout.resolveDropDisplacedSibling(
                dropped: finalDropped,
                sibling: other.baseFrame,
                isProtected: locked,
                protectedRects: otherBlockers,
                in: visible
            ) {
                satellites[otherRole]?.baseFrame = relocated
                glide(role: otherRole, to: relocated.origin, profile: .reposition)
            } else {
                glide(role: otherRole, to: other.baseFrame.origin, profile: .reposition)
            }
        }
    }

    // MARK: - Split-Plane 120Hz Display Link Loop (Origin-Only!)

    private func ensureDisplayLink(hostView: NSView) {
        guard displayLink == nil else { return }
        let proxy = FluidDisplayLinkProxy { [weak self] link in
            self?.tick(link)
        }
        let link = hostView.displayLink(target: proxy, selector: #selector(FluidDisplayLinkProxy.tick(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
        displayLinkProxy = proxy
        displayLink = link
        lastTimestamp = nil
    }

    private func stopDisplayLink() {
        displayLink?.invalidate()
        displayLink = nil
        displayLinkProxy = nil
        lastTimestamp = nil
    }

    public var isDisplayLinkActive: Bool { displayLink != nil }

    private func tick(_ link: CADisplayLink) {
        let now = link.targetTimestamp
        let dt: Double
        if let last = lastTimestamp {
            dt = max(0, now - last)
        } else {
            dt = max(1.0 / 120.0, now - link.timestamp)
        }
        lastTimestamp = now

        let calm = isCalmEnvironment()
        let stillMoving = engine.step(dt: dt, isCalm: calm)
        originOnlyTickCount += 1

        var completedDismissals: [() -> Void] = []
        for (role, state) in satellites {
            guard role != activeDragRole, role != activeResizeRole, let pos = engine.position(for: role.rawValue) else { continue }
            let snapped = FluidSpringEngine.snapToPixel(pos, backingScale: state.panel.backingScaleFactor)
            if hypot(state.panel.frame.origin.x - snapped.x, state.panel.frame.origin.y - snapped.y) >= 0.25 {
                // Split-Plane Law: ONLY setFrameOrigin inside the vsync loop!
                state.panel.setFrameOrigin(snapped)
            }
            if state.isDismissing, engine.bodies[role.rawValue]?.isResting == true, let completion = state.onDismissComplete {
                completedDismissals.append(completion)
            }
        }

        for completion in completedDismissals {
            completion()
        }

        if !stillMoving || satellites.isEmpty {
            stopDisplayLink()
        }
    }

    private func teardown(role: FluidSatelliteRole) {
        guard let state = satellites.removeValue(forKey: role) else { return }
        visibleRoles.remove(role)
        engine.remove(role.rawValue)
        MiniBoxUnifiedSurfaceBus.shared.notifySurfaceHidden(window: state.panel)
        state.panel.orderOut(nil)
        state.panel.contentView = nil
        state.panel.close()
        if satellites.isEmpty || !engine.isMoving {
            stopDisplayLink()
        }
    }

    private func clampAllSatellitesToVisibleScreens() {
        for (role, state) in satellites where !state.isDismissing {
            let visible = screenVisibleFrame(for: state.baseFrame)
            let clamped = FluidSpatialLayout.clamp(state.baseFrame, to: visible)
            if clamped != state.baseFrame {
                satellites[role]?.baseFrame = clamped
                glide(role: role, to: clamped.origin, profile: .reposition)
            }
        }
    }

    private func screenVisibleFrame(for frame: CGRect) -> CGRect {
        guard NSApp != nil else { return CGRect(x: 0, y: 0, width: 1440, height: 900) }
        let screens = NSScreen.screens
        guard !screens.isEmpty else { return CGRect(x: 0, y: 0, width: 1440, height: 900) }
        let center = CGPoint(x: frame.midX, y: frame.midY)
        if let match = screens.first(where: { $0.frame.contains(center) }) {
            return match.visibleFrame
        }
        // Largest overlap first, then nearest screen center — never strand on NSScreen.main when half off-screen.
        let best = screens.max { lhs, rhs in
            let la = lhs.frame.intersection(frame)
            let ra = rhs.frame.intersection(frame)
            let lArea = (la.isNull || la.isEmpty) ? 0 : la.width * la.height
            let rArea = (ra.isNull || ra.isEmpty) ? 0 : ra.width * ra.height
            if lArea != rArea { return lArea < rArea }
            let ld = hypot(lhs.frame.midX - frame.midX, lhs.frame.midY - frame.midY)
            let rd = hypot(rhs.frame.midX - frame.midX, rhs.frame.midY - frame.midY)
            return ld > rd
        }
        return (best ?? NSScreen.main ?? screens[0]).visibleFrame
    }

    private func isCalmEnvironment() -> Bool {
        NSApp == nil || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }
}

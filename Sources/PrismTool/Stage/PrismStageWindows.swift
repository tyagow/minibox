import AppKit
import MiniBoxCore
import QuartzCore
import SwiftUI

// MARK: - 3D Transform Math

public enum PrismStageTransform {
    /// Builds the card transform: scale → pitch → yaw → translate → perspective (`m34 = -1/900`).
    /// Returns the exact identity when flat so text stays razor-sharp at rest / on hover.
    public static func make(
        yawDegrees: Double,
        pitchDegrees: Double,
        scale: Double = 1,
        translateZ: Double = 0,
        translateY: Double = 0
    ) -> CATransform3D {
        if yawDegrees == 0, pitchDegrees == 0, scale == 1, translateZ == 0, translateY == 0 {
            return CATransform3DIdentity
        }
        var t = CATransform3DIdentity
        t.m34 = -1.0 / PrismStageMetrics.perspectiveDistance
        t = CATransform3DTranslate(t, 0, CGFloat(translateY), CGFloat(translateZ))
        t = CATransform3DRotate(t, CGFloat(yawDegrees * .pi / 180), 0, 1, 0)
        // Positive pitch = top edge recedes (y-up layer space ⇒ negative rotation about X).
        t = CATransform3DRotate(t, CGFloat(-pitchDegrees * .pi / 180), 1, 0, 0)
        t = CATransform3DScale(t, CGFloat(scale), CGFloat(scale), 1)
        return t
    }

    /// Projects a centered point through a transform (y-up space, origin at the card center).
    public static func project(_ point: CGPoint, through t: CATransform3D) -> CGPoint {
        let x = point.x
        let y = point.y
        let px = x * t.m11 + y * t.m21 + t.m41
        let py = x * t.m12 + y * t.m22 + t.m42
        let pw = x * t.m14 + y * t.m24 + t.m44
        guard abs(pw) > 1e-6 else { return point }
        return CGPoint(x: px / pw, y: py / pw)
    }

    /// Insets (left, bottom, right, top) of the largest axis-aligned rect fully covered by the
    /// projected card — keeps the untransformed behind-window blur hidden beneath the tilted glass.
    public static func coveredInsets(size: CGSize, transform t: CATransform3D) -> NSEdgeInsets {
        let hw = size.width / 2
        let hh = size.height / 2
        let lt = project(CGPoint(x: -hw, y: hh), through: t)
        let lb = project(CGPoint(x: -hw, y: -hh), through: t)
        let rt = project(CGPoint(x: hw, y: hh), through: t)
        let rb = project(CGPoint(x: hw, y: -hh), through: t)
        let left = max(0, max(lt.x, lb.x) + hw)
        let right = max(0, hw - min(rt.x, rb.x))
        let bottom = max(0, max(lb.y, rb.y) + hh)
        let top = max(0, hh - min(lt.y, rt.y))
        return NSEdgeInsets(top: top, left: left, bottom: bottom, right: right)
    }
}

// MARK: - Panel

final class PrismStagePanel: NSPanel {
    var role: PrismStagePanelRole?
    var isDraggingCard = false

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    /// Esc is routed through the Stage key monitor (lock-aware); never beep.
    override func cancelOperation(_ sender: Any?) {}
}

final class PrismStageHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        // The original pill backgrounds drag immediately on mouseDown. Route those pixels
        // through the same threshold and drag lifecycle as the rest of the header.
        return hit is PrismStageDragHandle.DragView ? self : hit
    }
}

/// Observable per-panel 3D motion state driven cleanly through SwiftUI `.rotation3DEffect`
/// (avoids AppKit `CALayer.anchorPoint` mutations that drift `NSView` frames off-window).
@MainActor
@Observable
final class PrismStagePanelMotionState {
    var yaw: Double = 0
    var pitch: Double = 0
    var scale: CGFloat = 1
    var opacity: Double = 1
    var offsetY: CGFloat = 0
}

// MARK: - 3D Card Container

@MainActor
final class PrismStageCardContainerView: NSView {
    var onHoverChanged: ((Bool) -> Void)?

    let motion = PrismStagePanelMotionState()
    private let hostingView: NSView
    private var trackingArea: NSTrackingArea?
    private var entranceTask: Task<Void, Never>?
    private var exitTask: Task<Void, Never>?

    private(set) var restYaw: Double = 0
    private(set) var restPitch: Double = 0
    private(set) var isHovered = false
    var reduceMotion = false

    private var pad: CGFloat { PrismStageMetrics.windowPadding }

    init(frame: NSRect, role: PrismStagePanelRole, model: PrismStageModel) {
        let motionState = motion
        // The Stage lock guards Esc only. Keep the header, pills and empty glass draggable.
        let host = PrismStageHostingView(
            rootView: PrismStagePanelRootView(role: role, model: model, motion: motionState)
                .miniBoxWindowDragHandle()
        )
        host.sizingOptions = []
        hostingView = host
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor

        hostingView.frame = NSRect(origin: .zero, size: frame.size)
        hostingView.autoresizingMask = [.width, .height]
        addSubview(hostingView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override var isFlipped: Bool { false }

    override func layout() {
        super.layout()
        hostingView.frame = bounds
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        let area = NSTrackingArea(
            rect: bounds.insetBy(dx: pad, dy: pad),
            options: [.mouseEnteredAndExited, .activeAlways],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        guard !isHovered else { return }
        isHovered = true
        onHoverChanged?(true)
    }

    override func mouseExited(with event: NSEvent) {
        guard isHovered else { return }
        isHovered = false
        onHoverChanged?(false)
    }

    // MARK: Transform targets

    var restTransform: CATransform3D {
        reduceMotion ? CATransform3DIdentity : PrismStageTransform.make(yawDegrees: restYaw, pitchDegrees: restPitch)
    }

    var hoverTransform: CATransform3D {
        CATransform3DIdentity
    }

    func setRestingTilt(yaw: Double, pitch: Double) {
        restYaw = yaw
        restPitch = pitch
        motion.yaw = (reduceMotion || isHovered) ? 0 : yaw
        motion.pitch = (reduceMotion || isHovered) ? 0 : pitch
    }

    // MARK: Animations

    /// Choreographed entrance: recessed 3D depth → crisp spring settle (~340ms).
    func animateEntrance(entranceYaw: Double, entrancePitch: Double, delay: CFTimeInterval) {
        entranceTask?.cancel()
        exitTask?.cancel()

        let targetYaw = (reduceMotion || isHovered) ? 0 : restYaw
        let targetPitch = (reduceMotion || isHovered) ? 0 : restPitch

        if reduceMotion {
            motion.yaw = 0
            motion.pitch = 0
            motion.scale = 1
            motion.offsetY = 0
            motion.opacity = 0
        } else {
            motion.yaw = entranceYaw
            motion.pitch = entrancePitch
            motion.scale = CGFloat(PrismStageMetrics.entranceScale)
            motion.offsetY = 14
            motion.opacity = 0
        }

        let delayMs = Int((delay * 1000).rounded())
        entranceTask = Task { @MainActor [weak self] in
            if delayMs > 0 {
                try? await Task.sleep(for: .milliseconds(delayMs))
            }
            guard !Task.isCancelled, let self else { return }
            let anim: Animation = self.reduceMotion
                ? .easeOut(duration: 0.18)
                : .spring(response: 0.36, dampingFraction: 0.80)
            withAnimation(anim) {
                self.motion.yaw = targetYaw
                self.motion.pitch = targetPitch
                self.motion.scale = 1
                self.motion.offsetY = 0
                self.motion.opacity = 1
            }
        }
    }

    /// Smoothly morphs the resting tilt (mode switch).
    func animateRestingTilt(yaw: Double, pitch: Double, duration: CFTimeInterval) {
        restYaw = yaw
        restPitch = pitch
        let targetYaw = (reduceMotion || isHovered) ? 0 : yaw
        let targetPitch = (reduceMotion || isHovered) ? 0 : pitch
        if reduceMotion || duration <= 0 {
            motion.yaw = targetYaw
            motion.pitch = targetPitch
        } else {
            withAnimation(.easeInOut(duration: duration)) {
                motion.yaw = targetYaw
                motion.pitch = targetPitch
            }
        }
    }

    func setHoverFlattened(_ hovering: Bool) {
        if isHovered != hovering { isHovered = hovering }
        let targetYaw = (reduceMotion || hovering) ? 0 : restYaw
        let targetPitch = (reduceMotion || hovering) ? 0 : restPitch
        if reduceMotion {
            motion.yaw = 0
            motion.pitch = 0
        } else {
            withAnimation(.spring(response: 0.24, dampingFraction: 0.86)) {
                motion.yaw = targetYaw
                motion.pitch = targetPitch
            }
        }
    }

    /// Smooth 3D exit: recede + fade (opacity-only under Reduce Motion).
    func animateExit(delay: CFTimeInterval) {
        entranceTask?.cancel()
        exitTask?.cancel()
        let delayMs = Int((delay * 1000).rounded())
        exitTask = Task { @MainActor [weak self] in
            if delayMs > 0 {
                try? await Task.sleep(for: .milliseconds(delayMs))
            }
            guard !Task.isCancelled, let self else { return }
            withAnimation(.easeIn(duration: 0.18)) {
                if !self.reduceMotion {
                    self.motion.yaw = self.restYaw * 1.4
                    self.motion.pitch = self.restPitch - 4
                    self.motion.scale = 0.93
                    self.motion.offsetY = 10
                }
                self.motion.opacity = 0
            }
        }
    }
}

// MARK: - Subtle Zen Focus Backdrop Dimmer

/// Full-screen, click-through translucent backdrop ordered strictly beneath both Stage cards
/// (`.floating`) and luminous tethers (`floating - 1`). Only active in `Theater` and `Deck`.
@MainActor
final class PrismStageZenDimmerController {
    private var panel: NSPanel?
    private var isVisible = false
    private var visibilityGeneration: UInt64 = 0

    var isShown: Bool { panel?.isVisible == true && isVisible }

    func show(on screen: NSScreen, animated: Bool, reduceMotion: Bool) {
        let frame = screen.frame
        let backdrop: NSPanel
        if let existing = panel {
            backdrop = existing
        } else {
            // minibox-audit:ignore APPKIT-004 -- Full-screen click-through backdrop dimmer
            backdrop = NSPanel(
                contentRect: frame,
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            backdrop.isOpaque = false
            backdrop.backgroundColor = NSColor.black.withAlphaComponent(0.24)
            backdrop.hasShadow = false
            backdrop.hidesOnDeactivate = false
            backdrop.isReleasedWhenClosed = false
            backdrop.isFloatingPanel = false
            backdrop.ignoresMouseEvents = true
            // Strictly below connector overlay (`floating - 1`) and Stage panels (`floating`).
            backdrop.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue - 2)
            backdrop.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .stationary]
            backdrop.animationBehavior = .none
            panel = backdrop
        }
        if backdrop.frame != frame {
            backdrop.setFrame(frame, display: false)
        }

        let wasVisible = isVisible && backdrop.isVisible
        isVisible = true
        visibilityGeneration &+= 1

        let shouldAnimate = animated && !reduceMotion
        if !wasVisible {
            backdrop.alphaValue = shouldAnimate ? 0 : 1
            backdrop.orderFront(nil)
        }
        if shouldAnimate {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.24
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                backdrop.animator().alphaValue = 1
            }
        } else {
            backdrop.alphaValue = 1
        }
    }

    func syncScreen(_ screen: NSScreen) {
        guard let panel else { return }
        let frame = screen.frame
        if panel.frame != frame {
            panel.setFrame(frame, display: false)
        }
    }

    func hide(animated: Bool, reduceMotion: Bool) {
        guard let panel else { return }
        isVisible = false
        visibilityGeneration &+= 1
        let gen = visibilityGeneration
        guard animated && !reduceMotion else {
            panel.alphaValue = 0
            panel.orderOut(nil)
            return
        }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.20
            ctx.timingFunction = CAMediaTimingFunction(name: .easeIn)
            panel.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.visibilityGeneration == gen, !self.isVisible else { return }
                self.panel?.orderOut(nil)
            }
        })
    }

    func close() {
        isVisible = false
        visibilityGeneration &+= 1
        panel?.orderOut(nil)
        panel?.close()
        panel = nil
    }
}

// MARK: - Stage Actions (UI → Controller)

@MainActor
protocol PrismStageActions: AnyObject {
    func selectMode(_ mode: PrismStageLayoutMode)
    func ask(prompt: String, displayPrompt: String?, tier: PrismTier, origin: PrismStagePanelRole?)
    func submitInput()
    func toggleSound()
    func toggleConnectors()
    func toggleZenDimmer()
    func toggleLock()
    func toggleAutoNarrate()
    func selectLanguageMode(_ mode: AudioBriefLanguageMode)
    func rebriefInCurrentLanguage()
    func realign()
    func broadcastToTicker()
    func broadcastAnswerToTicker(_ turn: PrismConversationTurn)
    func expandToFullCard(showVisual: Bool, turnID: UUID?)
    func healMermaid(turnID: UUID, brokenSource: String, errorMessage: String)
    func hideStageWindow()
    func closeStage()
    func retryPlan()
    func toggleNarration()
    func speakBrief()
    func speakCard(_ card: PrismStageInsightCard, role: PrismStagePanelRole)
    func speakReply(_ turn: PrismConversationTurn)
    func setAssistantExpanded(_ expanded: Bool)
    func selectAssistantView(_ view: PrismStageModel.AssistantView)
    func toggleCanvas()
    func stepAssistant(by delta: Int)
    func retryTurn(_ turn: PrismConversationTurn)
    func copyToClipboard(_ text: String, label: String)
}

// MARK: - Stage Controller

/// User placement is in global screen coordinates. A different monitor or an overlap with a
/// generated slot is intentional. Only explicitly resized cards override adaptive dimensions.
struct PrismStagePanelOverrides {
    var origins: [PrismStagePanelRole: CGPoint] = [:]
    var sizes: [PrismStagePanelRole: CGSize] = [:]

    func frame(for role: PrismStagePanelRole, proposed: CGRect) -> CGRect {
        var result = proposed
        if let origin = origins[role] { result.origin = origin }
        if let size = sizes[role] {
            result.size.width = size.width
            if role != .dock { result.size.height = size.height }
        }
        return result
    }

    mutating func reset() {
        origins.removeAll()
        sizes.removeAll()
    }
}

/// Orchestrates Prism Spatial Stage: four floating 3D glass panels + luminous tether overlay +
/// procedural sound + neural narration + a live assistant running on a real, persisted `PrismCardSession`.
@MainActor
public final class PrismStageController: NSObject, NSWindowDelegate {
    /// Hands the live session to the full Prism Card (zero context loss).
    public var onExpandToFullCard: (@MainActor (_ session: PrismCardSession, _ showVisual: Bool, _ turnID: UUID?) -> Void)?
    /// Notifies the coordinator whenever Stage is dismissed so stale async fetches can be invalidated.
    public var onDismissed: (@MainActor () -> Void)?

    public private(set) var isPresented: Bool = false
    public private(set) var isHidden: Bool = false
    public var currentLayoutMode: PrismStageLayoutMode? { model?.layoutMode }
    public var activeSessionID: UUID? { model?.session.sessionID }
    public var activeSession: PrismCardSession? { model?.session }

    let speechEngine: SpeechEngine
    let audioConfig: AudioBriefConfigStore
    private let defaults: UserDefaults
    let sound: PrismStageSoundEngine
    private var overlays: [NSScreen: PrismStageConnectorOverlayController] = [:]
    private var narratedRole: PrismStagePanelRole? {
        didSet { overlays.values.forEach { $0.model.narratedRole = narratedRole } }
    }
    private let zenDimmer = PrismStageZenDimmerController()

    private(set) var model: PrismStageModel?
    private var panels: [PrismStagePanelRole: PrismStagePanel] = [:]
    private var containers: [PrismStagePanelRole: PrismStageCardContainerView] = [:]
    private var exitingPanels: [PrismStagePanel] = []
    private var currentLayout: PrismStageLayout?
    private var stageScreen: NSScreen?
    private var hasContextSatellite = false
    private var overrides = PrismStagePanelOverrides()
    private var isApplyingProgrammaticLayout = false
    private var planTask: Task<Void, Never>?
    private var turnWatchTask: Task<Void, Never>?
    private var voicePreparationTask: Task<Void, Never>?
    private var spokenTranslationCache: [String: String] = [:]
    private var keyMonitor: Any?
    private var screenObserver: NSObjectProtocol?
    private var planCache: [String: PrismStagePlan] = [:]
    private var planCacheOrder: [String] = []
    private var presentationGeneration: UInt64 = 0
    private var visibilityGeneration: UInt64 = 0
    private static let maxPlanCacheEntries = 16

    public init(
        speechEngine: SpeechEngine,
        audioConfig: AudioBriefConfigStore = .shared,
        defaults: UserDefaults = .standard
    ) {
        self.speechEngine = speechEngine
        self.audioConfig = audioConfig
        self.defaults = defaults
        self.sound = PrismStageSoundEngine(isEnabled: PrismStagePreferences.soundEnabled(defaults: defaults))
        super.init()
        let existingIdleHandler = speechEngine.onPlaybackDidIdle
        speechEngine.onPlaybackDidIdle = { [weak self] priorOwner in
            existingIdleHandler?(priorOwner)
            guard let self, let model = self.model else { return }
            if priorOwner == nil || priorOwner == model.speechOwnerID {
                if !model.isPreparingVoice {
                    model.narration = nil
                    self.narratedRole = nil
                }
            }
        }
    }

    // MARK: Present

    /// Creates a new persisted `PrismCardSession` from ingested input and explodes it into the Stage.
    public func present(ingested: IngestedText, layout: PrismStageLayoutMode? = nil, on screen: NSScreen? = nil) {
        let session = PrismCardSession(ingested: ingested)
        present(session: session, layout: layout, on: screen)
    }

    public func focusExisting() {
        guard isPresented else { return }
        if isHidden {
            showStage()
            return
        }
        NSApp?.activate(ignoringOtherApps: true)
        for panel in orderedStageWindows {
            panel.orderFront(nil)
        }
        panels[.dock]?.makeKey()
        overlays.values.forEach { $0.orderBelow(orderedStageWindows) }
    }

    /// Temporarily hides all Spatial Stage windows WITHOUT cancelling the live session, plan, or narration.
    public func hideStage() {
        guard isPresented, !isHidden else { return }
        isHidden = true
        visibilityGeneration &+= 1
        let gen = visibilityGeneration
        overlays.values.forEach { $0.hide(animated: true) }
        zenDimmer.hide(animated: true, reduceMotion: model?.reduceMotion ?? false)
        let currentPanels = Array(panels.values)
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.14
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            for panel in currentPanels {
                panel.animator().alphaValue = 0
            }
        }, completionHandler: { [weak self] in
            Task { @MainActor in
                guard let self, self.visibilityGeneration == gen, self.isHidden else { return }
                for panel in currentPanels {
                    panel.orderOut(nil)
                }
            }
        })
    }

    /// Restores a temporarily hidden Spatial Stage with every panel frame and live session preserved.
    public func showStage() {
        guard isPresented, isHidden else { return }
        isHidden = false
        visibilityGeneration &+= 1
        NSApp?.activate(ignoringOtherApps: true)
        let ordered = orderedStageWindows
        for panel in ordered {
            panel.alphaValue = 0
            panel.orderFront(nil)
        }
        panels[.dock]?.makeKey()
        syncConnectorScreens(frames: currentFramesFromWindows(), animated: true)
        syncZenDimmer(animated: true)
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.16
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            for panel in ordered {
                panel.animator().alphaValue = 1
            }
        }
    }

    /// Toggles visibility of the active Spatial Stage without losing the session.
    @discardableResult
    public func toggleVisibility() -> Bool {
        guard isPresented else { return false }
        if isHidden {
            showStage()
        } else {
            hideStage()
        }
        return true
    }

    private func flushExitingPanels() {
        guard !exitingPanels.isEmpty else { return }
        let stale = exitingPanels
        exitingPanels.removeAll()
        for panel in stale {
            panel.delegate = nil
            panel.ignoresMouseEvents = true
            panel.orderOut(nil)
            panel.close()
        }
    }

    private func planCacheKey(for session: PrismCardSession) -> String {
        let sourceText = session.hasOriginalSourceText ? session.ingested.text : session.latestMarkdown
        return PrismContentFingerprint.make(
            sourceText: sourceText,
            imagePNGData: session.ingested.imagePNGData,
            systemContextID: session.systemContext?.id,
            extraKey: audioConfig.languageMode.rawValue
        )
    }

    private func contentHints(for plan: PrismStagePlan?, session: PrismCardSession) -> PrismStageContentHints {
        guard let plan else { return .none }
        return PrismStageContentHints.estimated(
            for: plan,
            hasImage: session.ingested.hasImage,
            sourceTextLength: session.ingested.text.count
        )
    }

    private func storeCachedPlan(_ plan: PrismStagePlan, forKey key: String) {
        guard !key.isEmpty else { return }
        planCache[key] = plan
        planCacheOrder.removeAll(where: { $0 == key })
        planCacheOrder.append(key)
        while planCacheOrder.count > Self.maxPlanCacheEntries {
            let evicted = planCacheOrder.removeFirst()
            planCache.removeValue(forKey: evicted)
        }
        PrismStagePlanCache.shared.store(plan, forKey: key)
    }

    /// Adopts an existing live `PrismCardSession` (e.g. handed off from the Prism Card) — zero context loss.
    /// `screen` defaults to the display under the mouse pointer.
    public func present(session: PrismCardSession, layout: PrismStageLayoutMode? = nil, on screen: NSScreen? = nil) {
        guard NSApp != nil else { return }
        flushExitingPanels()
        if isPresented {
            let sameSession = model?.session === session
            tearDown(animated: false, stopSpeech: !sameSession, cancelSessionRun: !sameSession)
        }

        let mode = layout ?? PrismStagePreferences.layoutMode(defaults: defaults)
        let mouse = NSEvent.mouseLocation
        guard let screen = screen ?? NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.main else { return }

        presentationGeneration &+= 1
        stageScreen = screen
        overrides.reset()
        hasContextSatellite = PrismStageContextPolicy.hasContextSatellite(
            hasImage: session.ingested.hasImage,
            captureMethod: session.ingested.method,
            sourceAppName: session.ingested.sourceAppName,
            wordCount: session.ingested.wordCount
        )

        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let model = PrismStageModel(
            session: session,
            speechEngine: speechEngine,
            layoutMode: mode,
            languageMode: audioConfig.languageMode,
            soundEnabled: PrismStagePreferences.soundEnabled(defaults: defaults),
            showConnectors: PrismStagePreferences.showConnectors(defaults: defaults),
            zenDimmerEnabled: PrismStagePreferences.zenDimmerEnabled(defaults: defaults),
            autoNarrate: PrismStagePreferences.autoNarrate(defaults: defaults),
            isLocked: PrismStagePreferences.locked(defaults: defaults),
            reduceMotion: reduceMotion
        )
        model.actions = self
        self.model = model
        isPresented = true
        isHidden = false

        // Rebuild browsable assistant drawer turns from the session's follow-up history (and any in-flight turn).
        let followUpTurns = session.turns.filter { $0.displayPrompt != PrismStagePromptBuilder.displayPrompt }
        if !followUpTurns.isEmpty {
            model.assistantTurnIDs = followUpTurns.map(\.id)
            model.assistantCursor = followUpTurns.count - 1
            if let turn = followUpTurns.last {
                model.assistantView = .preferred(for: turn)
                model.isAssistantExpanded = turn.visualArtifact != nil
            }
            if let running = followUpTurns.last(where: \.isRunning) {
                model.isAssistantExpanded = true
                watchTurn(running.id)
            }
        }

        let cacheKey = planCacheKey(for: session)
        let cachedPlan: PrismStagePlan?
        if !cacheKey.isEmpty {
            if let mem = planCache[cacheKey] {
                cachedPlan = mem
            } else if let disk = PrismStagePlanCache.shared.plan(forKey: cacheKey) {
                planCache[cacheKey] = disk
                cachedPlan = disk
            } else {
                cachedPlan = nil
            }
        } else {
            cachedPlan = nil
        }
        let layoutResult = PrismStageGeometryCalculator.layout(
            mode: mode,
            visibleFrame: screen.visibleFrame,
            hasContextSatellite: hasContextSatellite,
            isAssistantExpanded: model.isAssistantExpanded,
            contentHints: contentHints(for: cachedPlan, session: session)
        )
        currentLayout = layoutResult
        model.visibleRoles = Set(layoutResult.roles)

        var resolved = resolveSavedFrames(for: layoutResult, on: screen, isAssistantExpanded: model.isAssistantExpanded)
        sizeVisualDock(&resolved, on: screen)

        sound.isEnabled = model.soundEnabled
        sound.prewarm()

        NSApp?.activate(ignoringOtherApps: true)
        isApplyingProgrammaticLayout = true
        for placement in layoutResult.placements {
            let cardFrame = resolved[placement.role] ?? placement.frame
            let effectivePlacement = PrismStagePanelPlacement(
                role: placement.role,
                frame: cardFrame,
                yawDegrees: placement.yawDegrees,
                pitchDegrees: placement.pitchDegrees,
                entranceYawDegrees: placement.entranceYawDegrees,
                entrancePitchDegrees: placement.entrancePitchDegrees
            )
            let panel = makePanel(for: effectivePlacement, model: model, reduceMotion: reduceMotion)
            panels[placement.role] = panel
            panel.orderFront(nil)
        }
        isApplyingProgrammaticLayout = false
        panels[.dock]?.makeKey()

        narratedRole = nil
        syncConnectorScreens(frames: resolved, animated: true)
        syncZenDimmer(animated: true)

        for placement in layoutResult.placements {
            let delay = Double(placement.role.entranceOrder) * PrismStageMetrics.entranceStagger
            containers[placement.role]?.animateEntrance(
                entranceYaw: placement.entranceYawDegrees,
                entrancePitch: placement.entrancePitchDegrees,
                delay: delay
            )
        }
        sound.play(.stageOpen)

        installKeyMonitor()
        observeScreenChanges()

        if let cached = cachedPlan {
            model.plan = cached
            model.wasLoadedFromCache = true
            model.phase = .ready
            if !model.session.turns.contains(where: { $0.displayPrompt == PrismStagePromptBuilder.displayPrompt }) {
                let cachedTurn = PrismConversationTurn(
                    prompt: nil,
                    displayPrompt: PrismStagePromptBuilder.displayPrompt,
                    markdown: cached.formattedMarkdown,
                    status: "",
                    metrics: "Cache · 0ms",
                    isRunning: false,
                    tier: .quickSummary
                )
                model.session.turns.insert(cachedTurn, at: 0)
            }
            if model.autoNarrate { speak(text: cached.narrationScript, target: .brief) }
        } else {
            generatePlan()
        }
    }

    public func dismiss(animated: Bool = true) {
        guard isPresented else { return }
        if animated { sound.play(.stageClose) }
        tearDown(animated: animated, stopSpeech: true, cancelSessionRun: true)
        onDismissed?()
    }

    /// Releases ownership of the active session cleanly without cancelling its in-flight run (for Full Card adoption).
    public func surrenderActiveSession() -> PrismCardSession? {
        guard isPresented, let session = model?.session else { return nil }
        tearDown(animated: false, stopSpeech: true, cancelSessionRun: false)
        return session
    }

    // MARK: Panels

    private func makePanel(for placement: PrismStagePanelPlacement, model: PrismStageModel, reduceMotion: Bool) -> PrismStagePanel {
        let frame = PrismStageMetrics.windowFrame(forCardFrame: placement.frame)
        let panel = PrismStagePanel(
            contentRect: frame,
            styleMask: [.borderless, .resizable],
            backing: .buffered,
            defer: false
        )
        let pad2 = PrismStageMetrics.windowPadding * 2
        let minCard = PrismStageMetrics.minCardSize(for: placement.role)
        let maxCard = PrismStageMetrics.maxCardSize(for: placement.role)
        panel.minSize = NSSize(width: minCard.width + pad2, height: minCard.height + pad2)
        panel.maxSize = NSSize(width: maxCard.width + pad2, height: maxCard.height + pad2)
        panel.role = placement.role
        panel.title = "Prism Spatial Stage · \(placement.role.title)"
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.isFloatingPanel = false
        panel.level = .floating
        panel.becomesKeyOnlyIfNeeded = false
        panel.animationBehavior = .none
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.delegate = self

        let container = PrismStageCardContainerView(
            frame: NSRect(origin: .zero, size: frame.size),
            role: placement.role,
            model: model
        )
        container.reduceMotion = reduceMotion
        container.autoresizingMask = [.width, .height]
        let role = placement.role
        container.onHoverChanged = { [weak self, weak panel] hovering in
            guard let self, let panel, self.panels[role] === panel else { return }
            self.panelHoverChanged(role: role, hovering: hovering)
        }
        // Keep the interactive Assistant Dock 100% flat at rest so TextField/button hit-testing is razor-sharp.
        let restYaw = role == .dock ? 0 : placement.yawDegrees
        let restPitch = role == .dock ? 0 : placement.pitchDegrees
        container.setRestingTilt(yaw: restYaw, pitch: restPitch)
        panel.contentView = container
        MiniBoxWindowDragInstaller.install(on: panel, policy: .init(
            onBegin: { [weak panel] in panel?.isDraggingCard = true },
            onEnd: { [weak self] window in
                guard let panel = window as? PrismStagePanel else { return }
                self?.recordMove(of: panel)
                panel.isDraggingCard = false
                self?.savePlacement(of: panel)
            }
        ))
        containers[role] = container
        panel.setFrame(frame, display: false)
        return panel
    }

    private var orderedStageWindows: [NSWindow] {
        PrismStagePanelRole.allCases.compactMap { panels[$0] }
    }

    private func activeScreen() -> NSScreen? {
        // Moving a single card (even the dock) must not migrate the whole formation.
        if let stageScreen, NSScreen.screens.contains(stageScreen) { return stageScreen }
        return panels[.dock]?.screen ?? panels.values.first?.screen ?? NSScreen.main
    }

    private func displayKey(for screen: NSScreen) -> String {
        "\(Int(screen.visibleFrame.width))x\(Int(screen.visibleFrame.height))"
    }

    private func resolveSavedFrames(
        for layout: PrismStageLayout,
        on screen: NSScreen,
        isAssistantExpanded: Bool
    ) -> [PrismStagePanelRole: CGRect] {
        let saved = PrismStagePreferences.savedFrames(
            for: layout.mode,
            displayKey: displayKey(for: screen),
            defaults: defaults
        )
        var frames = layout.frames
        for (role, raw) in saved {
            guard let base = frames[role] else { continue }
            let minSize = PrismStageMetrics.minCardSize(for: role)
            let maxSize = PrismStageMetrics.maxCardSize(for: role)
            var card = raw
            if role == .dock && isAssistantExpanded { card.size.height = max(raw.height, base.height) }
            guard card.width >= minSize.width - 1, card.width <= maxSize.width + 1,
                  card.height >= minSize.height - 1, card.height <= maxSize.height + 1,
                  Self.hasVisibleHeader(card) else { continue }
            frames[role] = card
            overrides.origins[role] = card.origin
            overrides.sizes[role] = card.size
        }
        return frames
    }

    private static func hasVisibleHeader(_ frame: CGRect) -> Bool {
        let header = CGRect(x: frame.minX, y: frame.maxY - 44, width: frame.width, height: 44)
        return NSScreen.screens.contains { $0.visibleFrame.intersects(header) }
    }

    /// A full-screen overlay clips at its display boundary. Use the same global curves on
    /// each display spanned by the cards, with a local canvas origin for each screen.
    private func syncConnectorScreens(
        frames: [PrismStagePanelRole: CGRect], animated: Bool, live: Bool = false
    ) {
        guard let model, model.showConnectors, !isHidden, let layout = currentLayout else { return }
        let extent = frames.values.reduce(CGRect.null) { $0.union($1) }
        let screens = NSScreen.screens.filter { $0.frame.intersects(extent) }
        for screen in overlays.keys where !screens.contains(screen) {
            overlays.removeValue(forKey: screen)?.close()
        }
        for screen in screens {
            if live, overlays[screen] != nil { continue }
            let overlay = overlays[screen] ?? PrismStageConnectorOverlayController()
            overlays[screen] = overlay
            overlay.model.reduceMotion = model.reduceMotion
            overlay.model.highlightedRole = model.hoveredRole ?? model.keyboardFocusedRole
            overlay.model.narratedRole = narratedRole
            let visible = overlay.isShown && overlay.model.isVisible
            overlay.model.morph(to: frames, connectors: layout.connectors, animated: visible && animated)
            if visible {
                overlay.syncScreen(screen)
                overlay.orderBelow(orderedStageWindows)
            } else {
                overlay.show(on: screen, below: orderedStageWindows, animated: animated)
            }
        }
    }

    private func syncZenDimmer(animated: Bool) {
        guard let model, isPresented, !isHidden,
              model.zenDimmerEnabled, model.layoutMode.supportsZenDimmer,
              let screen = activeScreen() else {
            zenDimmer.hide(animated: animated, reduceMotion: model?.reduceMotion ?? false)
            return
        }
        zenDimmer.show(on: screen, animated: animated, reduceMotion: model.reduceMotion)
    }

    private func sizeVisualDock(_ frames: inout [PrismStagePanelRole: CGRect], on screen: NSScreen) {
        guard let model, model.isAssistantExpanded, model.assistantView == .visual,
              let card = frames[.dock], panels[.dock]?.isDraggingCard != true,
              panels[.dock]?.inLiveResize != true else { return }
        let display = panels[.dock]?.screen ?? NSScreen.screens.first { $0.visibleFrame.contains(card.origin) } ?? screen
        frames[.dock] = PrismStageMetrics.visualDockFrame(
            card, in: display.visibleFrame, theater: model.theaterCanvas,
            manualSize: overrides.sizes[.dock], moved: overrides.origins[.dock] != nil
        )
    }

    /// Computes the current formation and morphs every panel (frames + resting tilt + tethers).
    private func applyLayout(
        animated: Bool,
        spring: Bool = false,
        respectUserMoves: Bool,
        loadSavedFrames: Bool = false
    ) {
        guard let model, let screen = activeScreen() else { return }
        let layout = PrismStageGeometryCalculator.layout(
            mode: model.layoutMode,
            visibleFrame: screen.visibleFrame,
            hasContextSatellite: hasContextSatellite,
            isAssistantExpanded: model.isAssistantExpanded,
            contentHints: contentHints(for: model.plan, session: model.session)
        )
        currentLayout = layout
        stageScreen = screen
        model.visibleRoles = Set(layout.roles)
        if let focused = model.keyboardFocusedRole, !model.visibleRoles.contains(focused) {
            model.keyboardFocusedRole = nil
        }
        let reduceMotion = model.reduceMotion
        let duration = (animated && !reduceMotion) ? PrismStageMetrics.morphDuration : 0
        isApplyingProgrammaticLayout = true

        var targetFrames = layout.frames
        if respectUserMoves {
            for placement in layout.placements {
                let role = placement.role
                if let panel = panels[role], panel.isDraggingCard {
                    targetFrames[role] = PrismStageMetrics.cardFrame(forWindowFrame: panel.frame)
                } else {
                    var card = overrides.frame(for: role, proposed: placement.frame)
                    // Keep a newly expanded dock's header reachable without losing its saved origin.
                    if !Self.hasVisibleHeader(card), let bounds = panels[role]?.screen?.visibleFrame {
                        card.origin.y = bounds.maxY - card.height
                    }
                    targetFrames[role] = card
                }
            }
        } else {
            overrides.reset()
            if loadSavedFrames {
                targetFrames = resolveSavedFrames(for: layout, on: screen, isAssistantExpanded: model.isAssistantExpanded)
            }
        }

        sizeVisualDock(&targetFrames, on: screen)

        // Existing panels morph in place.
        if duration > 0 {
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = duration
                ctx.allowsImplicitAnimation = true
                ctx.timingFunction = spring
                    ? CAMediaTimingFunction(controlPoints: 0.32, 1.28, 0.52, 1)
                    : CAMediaTimingFunction(name: .easeInEaseOut)
                for placement in layout.placements {
                    guard let panel = panels[placement.role], !panel.isDraggingCard, !panel.inLiveResize, let card = targetFrames[placement.role] else { continue }
                    let windowFrame = PrismStageMetrics.windowFrame(forCardFrame: card)
                    if panel.frame != windowFrame { panel.animator().setFrame(windowFrame, display: true) }
                }
            }, completionHandler: { [weak self] in
                Task { @MainActor [weak self] in
                    self?.isApplyingProgrammaticLayout = false
                }
            })
        } else {
            for placement in layout.placements {
                guard let panel = panels[placement.role], !panel.isDraggingCard, !panel.inLiveResize, let card = targetFrames[placement.role] else { continue }
                let windowFrame = PrismStageMetrics.windowFrame(forCardFrame: card)
                panel.setFrame(windowFrame, display: true)
            }
            isApplyingProgrammaticLayout = false
        }
        for placement in layout.placements {
            let restYaw = placement.role == .dock ? 0 : placement.yawDegrees
            let restPitch = placement.role == .dock ? 0 : placement.pitchDegrees
            containers[placement.role]?.animateRestingTilt(
                yaw: restYaw,
                pitch: restPitch,
                duration: duration
            )
        }

        // Panels that join this formation enter with the choreographed wave.
        for placement in layout.placements where panels[placement.role] == nil {
            let cardFrame = targetFrames[placement.role] ?? placement.frame
            let effectivePlacement = PrismStagePanelPlacement(
                role: placement.role,
                frame: cardFrame,
                yawDegrees: placement.yawDegrees,
                pitchDegrees: placement.pitchDegrees,
                entranceYawDegrees: placement.entranceYawDegrees,
                entrancePitchDegrees: placement.entrancePitchDegrees
            )
            let panel = makePanel(for: effectivePlacement, model: model, reduceMotion: reduceMotion)
            panels[placement.role] = panel
            panel.orderFront(nil)
            containers[placement.role]?.animateEntrance(
                entranceYaw: placement.entranceYawDegrees,
                entrancePitch: placement.entrancePitchDegrees,
                delay: duration > 0 ? 0.08 : 0
            )
        }

        // Panels that leave this formation become non-interactive immediately, recede, and close cleanly.
        let leaving = panels.keys.filter { !layout.roles.contains($0) }
        for role in leaving {
            guard let panel = panels.removeValue(forKey: role) else { continue }
            let container = containers.removeValue(forKey: role)
            panel.delegate = nil
            panel.ignoresMouseEvents = true
            container?.onHoverChanged = nil
            exitingPanels.append(panel)
            container?.animateExit(delay: 0)
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(240))
                panel.orderOut(nil)
                panel.close()
                self?.exitingPanels.removeAll(where: { $0 === panel })
            }
        }

        syncConnectorScreens(frames: targetFrames, animated: duration > 0)
        syncZenDimmer(animated: animated)
    }

    private func panelHoverChanged(role: PrismStagePanelRole, hovering: Bool) {
        guard let model else { return }
        if hovering {
            model.hoveredRole = role
        } else if model.hoveredRole == role {
            model.hoveredRole = nil
        }
        overlays.values.forEach { $0.model.highlightedRole = model.hoveredRole ?? model.keyboardFocusedRole }
        containers[role]?.setHoverFlattened(hovering)
    }

    // MARK: Teardown

    private func tearDown(animated: Bool, stopSpeech: Bool, cancelSessionRun: Bool) {
        planTask?.cancel()
        planTask = nil
        turnWatchTask?.cancel()
        turnWatchTask = nil
        voicePreparationTask?.cancel()
        voicePreparationTask = nil
        removeKeyMonitor()
        removeScreenObserver()

        if cancelSessionRun, let session = model?.session, session.isRunning {
            session.cancel()
        }
        if stopSpeech, let model, model.isStageSpeechActive {
            speechEngine.stop()
        }

        let reduceMotion = model?.reduceMotion ?? false
        let closing = panels
        let closingContainers = containers
        panels = [:]
        containers = [:]
        currentLayout = nil
        model?.actions = nil
        model = nil
        isPresented = false
        isHidden = false
        visibilityGeneration &+= 1
        isApplyingProgrammaticLayout = false
        narratedRole = nil
        overlays.values.forEach { $0.hide(animated: animated) }
        if animated {
            zenDimmer.hide(animated: true, reduceMotion: reduceMotion)
        } else {
            zenDimmer.close()
        }

        // Immediately detach delegates, hover handlers & mouse input so outgoing panels can never interfere.
        for (role, panel) in closing {
            panel.delegate = nil
            panel.ignoresMouseEvents = true
            closingContainers[role]?.onHoverChanged = nil
        }

        let generation = presentationGeneration
        if animated {
            exitingPanels.append(contentsOf: closing.values)
            let ordered = closing.keys.sorted { $0.entranceOrder > $1.entranceOrder }
            for (index, role) in ordered.enumerated() {
                closingContainers[role]?.animateExit(delay: Double(index) * 0.03)
            }
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(340))
                for panel in closing.values {
                    panel.orderOut(nil)
                    panel.close()
                    self?.exitingPanels.removeAll(where: { $0 === panel })
                }
                guard let self, !self.isPresented, self.presentationGeneration == generation else { return }
                self.sound.shutdown()
            }
        } else {
            for panel in closing.values {
                panel.orderOut(nil)
                panel.close()
            }
            sound.shutdown()
        }
    }

    // MARK: NSWindowDelegate

    public func windowDidMove(_ notification: Notification) {
        guard let panel = notification.object as? PrismStagePanel,
              panel.isDraggingCard || !isApplyingProgrammaticLayout else { return }
        recordMove(of: panel)
        if !panel.isDraggingCard && !panel.inLiveResize { savePlacement(of: panel) }
    }

    private func recordMove(of panel: PrismStagePanel) {
        guard let role = panel.role, panels[role] === panel else { return }
        let card = PrismStageMetrics.cardFrame(forWindowFrame: panel.frame)
        overrides.origins[role] = card.origin
        // Add the next canvas as soon as the card straddles a display boundary.
        if !overlays.keys.contains(where: { $0.frame.contains(card) }) {
            syncConnectorScreens(frames: currentFramesFromWindows(), animated: false, live: true)
        }
        overlays.values.forEach { $0.model.setLiveFrame(card, for: role) }
    }

    public func windowDidResize(_ notification: Notification) {
        guard let panel = notification.object as? PrismStagePanel,
              let role = panel.role, panels[role] === panel, !isApplyingProgrammaticLayout else { return }
        let card = PrismStageMetrics.cardFrame(forWindowFrame: panel.frame)
        overrides.sizes[role] = card.size
        recordMove(of: panel)
        if !panel.inLiveResize { savePlacement(of: panel) }
    }

    public func windowDidEndLiveResize(_ notification: Notification) {
        if let panel = notification.object as? PrismStagePanel { savePlacement(of: panel) }
    }

    private func savePlacement(of panel: PrismStagePanel) {
        guard let role = panel.role, panels[role] === panel, let model, let screen = activeScreen() else { return }
        if overlays.count > 1 {
            syncConnectorScreens(frames: currentFramesFromWindows(), animated: false, live: true)
        }
        PrismStagePreferences.saveFrame(
            PrismStageMetrics.cardFrame(forWindowFrame: panel.frame),
            for: role,
            mode: model.layoutMode,
            displayKey: displayKey(for: screen),
            defaults: defaults
        )
    }

    public func windowDidBecomeKey(_ notification: Notification) {
        overlays.values.forEach { $0.orderBelow(orderedStageWindows) }
    }

    // MARK: Keyboard

    private func installKeyMonitor() {
        removeKeyMonitor()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            return self.handleKeyDown(event)
        }
    }

    private func removeKeyMonitor() {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
    }

    private func handleKeyDown(_ event: NSEvent) -> NSEvent? {
        guard let window = event.window as? PrismStagePanel,
              panels.values.contains(where: { $0 === window }),
              let model else { return event }

        let responderTextView = window.firstResponder as? NSTextView
        let isEditingText = responderTextView?.isEditable == true || window.firstResponder is NSTextField
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        let chars = event.charactersIgnoringModifiers ?? ""

        // Esc: respect IME marked text first, then blur text field, then close (unless locked).
        if event.keyCode == 53 {
            if let textView = responderTextView, textView.hasMarkedText() {
                return event
            }
            if isEditingText {
                window.makeFirstResponder(nil)
                return nil
            }
            if model.isLocked {
                model.flashLockHint()
                return nil
            }
            closeStage()
            return nil
        }

        if flags == .command, chars.lowercased() == "w" {
            closeStage()
            return nil
        }

        // ⌘C: copy focused role's primary content when not editing text and no text range is selected.
        if !isEditingText, flags == .command, chars.lowercased() == "c" {
            if let textView = responderTextView, textView.selectedRange().length > 0 {
                return event
            }
            let targetRole = model.keyboardFocusedRole ?? model.hoveredRole ?? window.role ?? .signal
            if copyPrimaryContent(for: targetRole, model: model) {
                return nil
            }
            return event
        }

        // Tab / Shift+Tab: cycle keyboard focus across visible Stage panels.
        if !isEditingText, event.keyCode == 48, (flags.isEmpty || flags == .shift) {
            let orderedRoles: [PrismStagePanelRole] = [.signal, .insights, .context, .dock]
                .filter { model.visibleRoles.contains($0) }
            guard !orderedRoles.isEmpty else { return nil }
            let backward = flags == .shift
            let nextRole: PrismStagePanelRole
            if let current = model.keyboardFocusedRole, let idx = orderedRoles.firstIndex(of: current) {
                let delta = backward ? -1 : 1
                nextRole = orderedRoles[(idx + delta + orderedRoles.count) % orderedRoles.count]
            } else {
                nextRole = backward ? orderedRoles[orderedRoles.count - 1] : orderedRoles[0]
            }
            model.keyboardFocusedRole = nextRole
            overlays.values.forEach { $0.model.highlightedRole = nextRole }
            sound.play(.cardSelect, pan: pan(for: nextRole))
            return nil
        }

        guard !isEditingText, flags.isEmpty else { return event }

        if let digit = Int(chars), let mode = PrismStageLayoutMode(keyNumber: digit) {
            if !event.isARepeat { selectMode(mode) }
            return nil
        }
        if chars == "/" || event.keyCode == 36 {
            if !event.isARepeat { focusAssistantInput() }
            return nil
        }
        if model.layoutMode == .orbit {
            switch chars.lowercased() {
            case "v", "c":
                guard let turn = model.activeAssistantTurn, turn.visualArtifact != nil, !turn.isRunning else { return event }
                guard !event.isARepeat else { return nil }
                if chars.lowercased() == "c" {
                    model.pinnedVisualID = model.pinnedVisualID == turn.id ? nil : turn.id
                    selectAssistantView(.visual)
                } else {
                    selectAssistantView(model.isAssistantExpanded && model.assistantView == .visual ? .answer : .visual)
                }
                setAssistantExpanded(true)
                return nil
            case "r":
                guard !panels.values.contains(where: { $0.isDraggingCard || $0.inLiveResize }) else { return event }
                if !event.isARepeat { realign() }
                return nil
            default: break
            }
        }
        if chars == " " {
            // Let focused buttons/controls handle Space naturally.
            if window.firstResponder is NSControl {
                return event
            }
            if !event.isARepeat { toggleNarration() }
            return nil
        }
        return event
    }

    private func focusAssistantInput() {
        guard let model, let dock = panels[.dock] else { return }
        dock.makeKey()
        model.inputFocusRequest &+= 1
    }

    @discardableResult
    private func copyPrimaryContent(for role: PrismStagePanelRole, model: PrismStageModel) -> Bool {
        switch role {
        case .signal:
            guard let plan = model.plan else { return false }
            copyToClipboard(plan.formattedMarkdown, label: "Brief copied")
            return true
        case .insights:
            guard let plan = model.plan else { return false }
            let cards = plan.insightCards.isEmpty ? plan.cards : plan.insightCards
            let markdown = cards.map { card -> String in
                var line = "- **\(card.kind.label(portuguese: plan.isPortuguese)) · \(card.title)**"
                if !card.body.isEmpty { line += " — \(card.body)" }
                if let badge = card.badge, !badge.isEmpty { line += " `\(badge)`" }
                return line
            }.joined(separator: "\n")
            guard !markdown.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
            copyToClipboard(markdown, label: "Insights copied")
            return true
        case .context:
            let text = model.session.ingested.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return false }
            copyToClipboard(text, label: "Context copied")
            return true
        case .dock:
            if let turn = model.activeAssistantTurn {
                let reply = (turn.deSlopReport?.formattedMarkdown ?? turn.markdown)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if !reply.isEmpty {
                    copyToClipboard(reply, label: "Answer copied")
                    return true
                }
            }
            guard let plan = model.plan else { return false }
            copyToClipboard(plan.formattedMarkdown, label: "Brief copied")
            return true
        }
    }

    private func notifyHiddenStageReady(headlinePreview: String) {
        guard isHidden else { return }
        let preview = headlinePreview.trimmingCharacters(in: .whitespacesAndNewlines)
        ToastHUD.shared.show(
            title: "Spatial Stage pronto",
            subtitle: String(preview.prefix(56)),
            symbolName: "cube.transparent",
            accent: PrismStageModel.accent,
            actionTitle: "Mostrar (⌥⌘E)"
        ) { [weak self] in
            self?.showStage()
        }
    }

    // MARK: Screen changes

    private func observeScreenChanges() {
        removeScreenObserver()
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.isPresented else { return }
                for (role, panel) in self.panels {
                    if !Self.hasVisibleHeader(PrismStageMetrics.cardFrame(forWindowFrame: panel.frame)) {
                        self.overrides.origins[role] = nil
                    }
                }
                self.applyLayout(animated: true, respectUserMoves: true)
            }
        }
    }

    private func removeScreenObserver() {
        if let screenObserver {
            NotificationCenter.default.removeObserver(screenObserver)
            self.screenObserver = nil
        }
    }

    // MARK: Structured plan

    private func generatePlan() {
        guard let model else { return }
        planTask?.cancel()
        model.wasLoadedFromCache = false
        model.selectedCardIDs.removeAll()
        model.phase = .composing
        model.composeStatus = "Composing spatial brief…"
        model.composeCharacters = 0

        let session = model.session
        let sourceText = session.hasOriginalSourceText ? session.ingested.text : session.latestMarkdown
        let imagePNGData = session.ingested.imagePNGData
        guard !sourceText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || session.ingested.hasImage else {
            model.phase = .failed("Nothing to brief yet — select text, copy a YouTube link, or capture a screenshot.")
            return
        }
        let preferredLanguageMode = audioConfig.languageMode
        let cacheKey = PrismContentFingerprint.make(
            sourceText: sourceText,
            imagePNGData: imagePNGData,
            systemContextID: session.systemContext?.id,
            extraKey: preferredLanguageMode.rawValue
        )
        let instruction = PrismStagePromptBuilder.instruction(
            hasImage: session.ingested.hasImage,
            languageMode: preferredLanguageMode
        )
        let memoryBlock = session.memory.promptBlock()
        let systemInstructions = session.systemContext?.instructions
        let profile = PrismConfigStore.shared.routing.summary

        planTask = Task { @MainActor [weak self, weak model] in
            do {
                let result = try await PrismHarnessRunner.shared.run(
                    tier: .quickSummary,
                    profile: profile,
                    selectedText: sourceText,
                    instruction: instruction,
                    priorTurns: [],
                    imagePNGData: imagePNGData,
                    itemMemoryBlock: memoryBlock,
                    customSystemContext: systemInstructions,
                    calmMode: false,
                    onStatus: { [weak model] status in
                        Task { @MainActor in model?.composeStatus = status }
                    },
                    onPartial: { [weak model] partial in
                        let count = partial.count
                        Task { @MainActor in model?.composeCharacters = count }
                    }
                )
                guard !Task.isCancelled, let self, let model else { return }
                let plan = PrismStageParser.parse(
                    from: result.cleanedMarkdown,
                    fallbackSource: sourceText,
                    preferredLanguageMode: preferredLanguageMode
                )
                self.storeCachedPlan(plan, forKey: cacheKey)
                let fallbackPrefix = result.usedFallback ? "Fallback → " : ""
                let metrics = "\(fallbackPrefix)\(result.profile.badgeLabel) · TTFT \(result.ttftMs)ms · \(result.totalMs)ms"
                withAnimation(.easeOut(duration: 0.28)) {
                    model.plan = plan
                    model.phase = .ready
                }
                model.composeMetrics = metrics
                // Smoothly size every container to fit the composed brief without touching manually moved/resized panels.
                self.applyLayout(animated: true, respectUserMoves: true)

                // Persist into Prism history with a stable brief slot (inserted first if follow-ups already ran).
                let turn = PrismConversationTurn(
                    prompt: nil,
                    displayPrompt: PrismStagePromptBuilder.displayPrompt,
                    markdown: plan.formattedMarkdown,
                    status: "",
                    metrics: metrics,
                    isRunning: false,
                    tier: .quickSummary
                )
                if let existingIdx = model.session.turns.firstIndex(where: { $0.displayPrompt == PrismStagePromptBuilder.displayPrompt }) {
                    model.session.turns[existingIdx] = turn
                } else {
                    model.session.turns.insert(turn, at: 0)
                }
                model.session.persistToStore()

                self.sound.play(.assistantReady)
                self.notifyHiddenStageReady(headlinePreview: plan.headline)
                if model.autoNarrate {
                    self.speak(text: plan.narrationScript, target: .brief)
                }
            } catch {
                guard !Task.isCancelled, let model else { return }
                model.phase = .failed(error.localizedDescription)
            }
        }
    }

    // MARK: Turn watching

    private func watchTurn(_ id: UUID) {
        turnWatchTask?.cancel()
        turnWatchTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(160))
                guard !Task.isCancelled, let self, let model = self.model else { return }
                guard let turn = model.session.turns.first(where: { $0.id == id }) else { return }
                if !turn.isRunning {
                    if turn.error == nil {
                        if model.activeAssistantTurn?.id == id {
                            self.selectAssistantView(.preferred(for: turn))
                        }
                        self.sound.play(.assistantReady, pan: self.pan(for: .dock))
                        let preview = [turn.displayPrompt, turn.prompt, model.plan?.headline]
                            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
                            .first(where: { !$0.isEmpty }) ?? ""
                        self.notifyHiddenStageReady(headlinePreview: preview)
                    }
                    return
                }
            }
        }
    }

    // MARK: Speech

    func speak(text: String, target: PrismStageModel.NarrationTarget) {
        guard let model else { return }
        voicePreparationTask?.cancel()
        voicePreparationTask = nil

        let cleaned = AudioBriefSanitizer.cleanForSpeech(text).trimmingCharacters(in: .whitespacesAndNewlines)
        let spoken = cleaned.isEmpty ? text.trimmingCharacters(in: .whitespacesAndNewlines) : cleaned
        guard !spoken.isEmpty else { return }

        let mode = audioConfig.languageMode
        let language = mode.resolveLanguageCode(for: spoken)
        let ownerID = model.speechOwnerID
        let sessionID = model.session.sessionID
        model.narration = target
        model.narrationSourceText = spoken
        model.narrationText = spoken
        switch target {
        case .brief:
            narratedRole = .signal
        case .card:
            narratedRole = .insights
        case .reply:
            narratedRole = .dock
        }

        // Only adapt the spoken script when the user explicitly forced a different output language
        // than the text itself — never touching or reloading any Stage cards.
        let needsVoiceTranslation: Bool
        switch mode {
        case .auto:
            needsVoiceTranslation = false
        case .portugueseBR:
            needsVoiceTranslation = !PrismStageLanguageHeuristic.isPortuguese(spoken)
        case .englishUS:
            needsVoiceTranslation = PrismStageLanguageHeuristic.isPortuguese(spoken)
        }

        let cacheKey = "\(language)|\(spoken.hashValue)"
        if !needsVoiceTranslation {
            model.isPreparingVoice = false
            startSpeechEngine(text: spoken, language: language, target: target, ownerID: ownerID, sessionID: sessionID, session: model.session)
            return
        }
        if let cached = spokenTranslationCache[cacheKey] {
            model.isPreparingVoice = false
            model.narrationText = cached
            startSpeechEngine(text: cached, language: language, target: target, ownerID: ownerID, sessionID: sessionID, session: model.session)
            return
        }

        // Stop any prior audio cleanly while only preparing the translated spoken script.
        if model.isStageSpeechActive {
            speechEngine.stop()
        }
        model.isPreparingVoice = true
        let session = model.session
        let targetLanguageName = language.hasPrefix("pt") ? "natural spoken Brazilian Portuguese (PT-BR)" : "natural spoken English (EN-US)"
        let translatePrompt = "Translate ONLY the following short spoken briefing into \(targetLanguageName). Output ONLY the plain spoken sentences — no markdown, no bullets, no quotes, no commentary."
        let profile = PrismConfigStore.shared.routing.summary

        voicePreparationTask = Task { @MainActor [weak self, weak model] in
            var finalText = spoken
            do {
                let result = try await PrismHarnessRunner.shared.run(
                    tier: .quickSummary,
                    profile: profile,
                    selectedText: spoken,
                    instruction: translatePrompt,
                    priorTurns: [],
                    calmMode: false
                )
                guard !Task.isCancelled else { return }
                let translated = AudioBriefSanitizer.cleanForSpeech(result.cleanedMarkdown)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if !translated.isEmpty {
                    finalText = translated
                    self?.spokenTranslationCache[cacheKey] = translated
                }
            } catch {
                // Fall back gracefully to speaking the original text without disrupting any cards.
            }
            guard !Task.isCancelled, let self, let model, model.narration == target else { return }
            model.isPreparingVoice = false
            model.narrationText = finalText
            self.startSpeechEngine(text: finalText, language: language, target: target, ownerID: ownerID, sessionID: sessionID, session: session)
        }
    }

    private func startSpeechEngine(
        text: String,
        language: String,
        target: PrismStageModel.NarrationTarget,
        ownerID: String,
        sessionID: UUID,
        session: PrismCardSession
    ) {
        speechEngine.speak(
            text: text,
            language: language,
            config: audioConfig,
            ownerID: ownerID,
            onSaved: { [weak session] savedURL in
                // Route Stage brief MP3 strictly to this Stage's own live session & store record
                // (never an unrelated AudioBrief record, and kept in sync so subsequent saves never revert it).
                if case .brief = target {
                    session?.audioFilePath = savedURL.path
                    PrismSessionStore.shared.attachAudioFile(savedURL, toSessionID: sessionID)
                }
            }
        )
    }

    private func pan(for role: PrismStagePanelRole?) -> Float {
        guard let role, let frame = currentLayout?.frame(for: role), let screen = stageScreen else { return 0 }
        let half = max(1, screen.frame.width / 2)
        return Float(max(-0.6, min(0.6, (frame.midX - screen.frame.midX) / half * 0.6)))
    }
}

// MARK: - Actions

extension PrismStageController: PrismStageActions {
    func selectMode(_ mode: PrismStageLayoutMode) {
        guard let model, mode != model.layoutMode else { return }
        withAnimation(.spring(response: 0.3, dampingFraction: 0.82)) {
            model.selectedCardIDs.removeAll()
            model.layoutMode = mode
        }
        PrismStagePreferences.setLayoutMode(mode, defaults: defaults)
        sound.play(.modeSwitch)
        applyLayout(animated: true, respectUserMoves: false, loadSavedFrames: true)
    }

    func ask(prompt: String, displayPrompt: String?, tier: PrismTier, origin: PrismStagePanelRole?) {
        guard let model, !model.session.isRunning else { return }
        let trimmed = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        sound.play(.cardSelect, pan: pan(for: origin))
        let session = model.session
        session.run(tier: tier, instruction: trimmed, displayPrompt: displayPrompt)
        if let turn = session.turns.last {
            model.assistantTurnIDs.append(turn.id)
            model.assistantCursor = model.assistantTurnIDs.count - 1
            selectAssistantView(.preferred(for: turn))
            watchTurn(turn.id)
        }
        if !model.isAssistantExpanded {
            setAssistantExpanded(true)
        }
    }

    func submitInput() {
        guard let model, !model.session.isRunning else { return }
        let text = model.inputText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        model.inputText = ""
        ask(prompt: text, displayPrompt: nil, tier: model.inputTier, origin: .dock)
    }

    func toggleSound() {
        guard let model else { return }
        model.soundEnabled.toggle()
        defaults.set(model.soundEnabled, forKey: PrismStagePreferences.soundEnabledKey)
        sound.isEnabled = model.soundEnabled
        if model.soundEnabled {
            sound.prewarm()
            sound.play(.cardSelect)
        }
    }

    func toggleConnectors() {
        guard let model else { return }
        model.showConnectors.toggle()
        defaults.set(model.showConnectors, forKey: PrismStagePreferences.showConnectorsKey)
        sound.play(.cardSelect)
        if model.showConnectors {
            syncConnectorScreens(frames: currentFramesFromWindows(), animated: true)
        } else {
            overlays.values.forEach { $0.hide(animated: true) }
        }
    }

    func toggleZenDimmer() {
        guard let model else { return }
        model.zenDimmerEnabled.toggle()
        defaults.set(model.zenDimmerEnabled, forKey: PrismStagePreferences.zenDimmerKey)
        sound.play(.cardSelect)
        syncZenDimmer(animated: true)
    }

    func toggleLock() {
        guard let model else { return }
        model.isLocked.toggle()
        defaults.set(model.isLocked, forKey: PrismStagePreferences.lockedKey)
        sound.play(.cardSelect)
    }

    func toggleAutoNarrate() {
        guard let model else { return }
        model.autoNarrate.toggle()
        defaults.set(model.autoNarrate, forKey: PrismStagePreferences.autoNarrateKey)
        sound.play(.cardSelect)
    }

    /// Updates the user's persisted default language (`Auto` / `PT-BR` / `EN`) WITHOUT reloading Stage cards.
    /// If voice narration is currently active, smoothly reloads ONLY the voice in the chosen language.
    func selectLanguageMode(_ mode: AudioBriefLanguageMode) {
        guard let model else { return }
        let changed = audioConfig.languageMode != mode || model.languageMode != mode
        audioConfig.languageMode = mode
        model.languageMode = mode
        guard changed else { return }
        sound.play(.cardSelect)
        model.showCopied("Default · \(mode.shortLabel)")
        if (model.isStageSpeechActive || model.isPreparingVoice),
           let target = model.narration,
           !model.narrationSourceText.isEmpty {
            speak(text: model.narrationSourceText, target: target)
        }
    }

    /// Explicit opt-in action from the language menu to regenerate the Stage cards in the active language.
    func rebriefInCurrentLanguage() {
        guard let model else { return }
        let key = planCacheKey(for: model.session)
        planCache.removeValue(forKey: key)
        PrismStagePlanCache.shared.remove(forKey: key)
        model.wasLoadedFromCache = false
        sound.play(.cardSelect)
        generatePlan()
    }

    func realign() {
        if let model, let screen = activeScreen() {
            PrismStagePreferences.clearSavedFrames(
                for: model.layoutMode,
                displayKey: displayKey(for: screen),
                defaults: defaults
            )
        }
        sound.play(.cardSelect)
        applyLayout(animated: true, spring: true, respectUserMoves: false, loadSavedFrames: false)
        model?.showCopied("Cartões realinhados")
    }

    func broadcastToTicker() {
        guard let model, let plan = model.plan else { return }
        let entity = MiniBoxEntity.text(
            plan.coreTakeaway,
            title: plan.headline,
            details: plan.tickerDetails,
            sourceAppID: "prism",
            sourceName: "Prism Stage · \(model.session.ingested.sourceAppName)"
        )
        broadcast(entity)
    }

    func broadcastAnswerToTicker(_ turn: PrismConversationTurn) {
        guard let model, !turn.isRunning, turn.error == nil else { return }
        var text = turn.deSlopReport?.tldr ?? turn.markdown
        if let source = turn.visualArtifact?.rawSource {
            text = text.replacingOccurrences(of: source, with: "")
        }
        let clean = AudioBriefSanitizer.cleanForSpeech(text)
        guard !clean.isEmpty else {
            ToastHUD.shared.show(title: "Sem texto para enviar", symbolName: "text.bubble")
            return
        }
        let summary = PrismTickerDistiller.fallback(from: clean)
        broadcast(.text(summary.details, title: summary.headline, sourceAppID: "prism",
                        sourceName: "Prism Orbit · \(model.session.ingested.sourceAppName)",
                        channel: summary.channel, ttlMinutes: PrismMiniApp.configuredTickerTTLMinutes()))
    }

    private func broadcast(_ entity: MiniBoxEntity) {
        guard MiniBoxHandoff.shared.canBroadcastToTicker else {
            ToastHUD.shared.show(
                title: "Ticker Is Not Enabled",
                subtitle: "Enable Ticker in MiniBox Settings to broadcast headlines",
                symbolName: "dot.radiowaves.left.and.right",
                accent: MiniBoxTheme.signalAmber
            )
            return
        }
        if MiniBoxHandoff.shared.broadcastToTicker(entity) {
            sound.play(.cardSelect)
            ToastHUD.shared.show(
                title: "Broadcasted to Ticker",
                subtitle: entity.title.map { String($0.prefix(56)) },
                symbolName: "dot.radiowaves.left.and.right",
                accent: PrismStageModel.accent
            )
        }
    }

    func expandToFullCard(showVisual: Bool, turnID: UUID?) {
        guard let model else { return }
        let session = model.session
        if showVisual {
            if let turnID,
               let matchingArtifact = session.turns.first(where: { $0.id == turnID })?.visualArtifact {
                session.activeVisualArtifact = matchingArtifact
                session.activeVisualTurnID = turnID
                session.showVisualTab = true
            } else if session.activeVisualArtifact != nil {
                session.showVisualTab = true
            }
        }
        guard let handler = onExpandToFullCard else { return }
        sound.play(.modeSwitch)
        // Stop Stage-owned narration cleanly on handoff (Full Card does not own Stage narration controls)
        // while preserving any live assistant turn on `session`.
        tearDown(animated: true, stopSpeech: true, cancelSessionRun: false)
        handler(session, showVisual, turnID)
    }

    func healMermaid(turnID: UUID, brokenSource: String, errorMessage: String) {
        model?.session.healMermaidIfNeeded(turnID: turnID, brokenSource: brokenSource, errorMessage: errorMessage)
    }

    func hideStageWindow() {
        sound.play(.cardSelect)
        hideStage()
    }

    func closeStage() {
        dismiss(animated: true)
    }

    func retryPlan() {
        guard let model else { return }
        let key = planCacheKey(for: model.session)
        planCache.removeValue(forKey: key)
        PrismStagePlanCache.shared.remove(forKey: key)
        model.wasLoadedFromCache = false
        sound.play(.cardSelect)
        generatePlan()
    }

    func speakBrief() {
        guard let model else { return }
        if model.narration == .brief, model.isPreparingVoice {
            voicePreparationTask?.cancel()
            voicePreparationTask = nil
            model.isPreparingVoice = false
            model.narration = nil
            narratedRole = nil
            return
        }
        if model.narration == .brief, model.isStageSpeechActive {
            speechEngine.togglePlayPause()
            return
        }
        guard let plan = model.plan else { return }
        sound.play(.cardSelect, pan: pan(for: .signal))
        speak(text: plan.narrationScript, target: .brief)
    }

    func toggleNarration() {
        guard let model else { return }
        if model.isPreparingVoice {
            voicePreparationTask?.cancel()
            voicePreparationTask = nil
            model.isPreparingVoice = false
            model.narration = nil
            narratedRole = nil
            return
        }
        if model.isStageSpeechActive {
            speechEngine.togglePlayPause()
            return
        }
        if model.layoutMode == .orbit, let plan = model.plan {
            let focusedID = model.hoveredCardID ?? (model.selectedCardIDs.count == 1 ? model.selectedCardIDs.first : nil)
            if let card = plan.cards.first(where: { $0.id == focusedID }) {
                speakCard(card, role: .insights)
                return
            }
        }
        // Drawer open with a finished reply → read the reply; otherwise the spoken brief.
        if model.isAssistantExpanded, let turn = model.activeAssistantTurn, !turn.isRunning, !turn.markdown.isEmpty {
            speakReply(turn)
            return
        }
        guard let plan = model.plan else { return }
        speak(text: plan.narrationScript, target: .brief)
    }

    func speakCard(_ card: PrismStageInsightCard, role: PrismStagePanelRole) {
        guard let model else { return }
        if model.narration == .card(card.id), model.isPreparingVoice {
            voicePreparationTask?.cancel()
            voicePreparationTask = nil
            model.isPreparingVoice = false
            model.narration = nil
            narratedRole = nil
            return
        }
        if model.narration == .card(card.id), model.isStageSpeechActive {
            speechEngine.togglePlayPause()
            return
        }
        sound.play(.cardSelect, pan: pan(for: role))
        speak(text: card.spokenText, target: .card(card.id))
    }

    func speakReply(_ turn: PrismConversationTurn) {
        guard let model else { return }
        if model.narration == .reply(turn.id), model.isPreparingVoice {
            voicePreparationTask?.cancel()
            voicePreparationTask = nil
            model.isPreparingVoice = false
            model.narration = nil
            narratedRole = nil
            return
        }
        if model.narration == .reply(turn.id), model.isStageSpeechActive {
            speechEngine.togglePlayPause()
            return
        }
        let text = turn.deSlopReport?.formattedMarkdown ?? turn.markdown
        speak(text: text, target: .reply(turn.id))
    }

    func selectAssistantView(_ view: PrismStageModel.AssistantView) {
        guard let model, model.assistantView != view else { return }
        model.assistantView = view
        model.theaterCanvas = false
        if model.isAssistantExpanded { applyLayout(animated: true, respectUserMoves: true) }
    }

    func toggleCanvas() {
        guard let model, model.assistantView == .visual else { return }
        model.theaterCanvas.toggle()
        applyLayout(animated: true, respectUserMoves: true)
    }

    func setAssistantExpanded(_ expanded: Bool) {
        guard let model, model.isAssistantExpanded != expanded else { return }
        model.isAssistantExpanded = expanded
        applyLayout(animated: true, respectUserMoves: true)
    }

    func stepAssistant(by delta: Int) {
        guard let model, !model.assistantTurnIDs.isEmpty else { return }
        let next = max(0, min(model.assistantTurnIDs.count - 1, model.assistantCursor + delta))
        guard next != model.assistantCursor else { return }
        model.assistantCursor = next
        if let turn = model.activeAssistantTurn { selectAssistantView(.preferred(for: turn)) }
        sound.play(.cardSelect, pan: pan(for: .dock))
    }

    func retryTurn(_ turn: PrismConversationTurn) {
        guard let model, !model.session.isRunning else { return }
        model.assistantTurnIDs.removeAll(where: { $0 == turn.id })
        ask(prompt: turn.prompt ?? "", displayPrompt: turn.displayPrompt, tier: turn.tier, origin: .dock)
    }

    func copyToClipboard(_ text: String, label: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(trimmed, forType: .string)
        sound.play(.cardSelect)
        model?.showCopied(label)
    }

    private func currentFramesFromWindows() -> [PrismStagePanelRole: CGRect] {
        var frames: [PrismStagePanelRole: CGRect] = [:]
        for (role, panel) in panels {
            frames[role] = PrismStageMetrics.cardFrame(forWindowFrame: panel.frame)
        }
        return frames
    }
}

import AppKit
import SwiftUI

/// The dot that stays at the edge of the screen, and the actions it opens.
/// It never activates MiniBox, so the app in front keeps its selection and its cursor.
@MainActor
public final class MiniBoxCenterController: NSObject {
    public static let openActionID = "minibox.center"
    /// ⌥⇧Space
    public static let defaultHotkey = HotkeyDescriptor(keyCode: 49, carbonModifiers: 2560)

    private enum Key {
        static let hidden = "minibox.center.hidden"
        static let x = "minibox.center.x"
        static let y = "minibox.center.y"
        static let removed = "minibox.center.removedActions"
    }

    let model = MiniBoxCenterModel()
    /// Reads the screen and proposes actions. Nil when nothing private can read it.
    public var ideas: (() -> AsyncStream<MiniBoxCenterAction>?)?
    private static let ideaCount = 3
    /// Tests give a pointer of their own.
    var pointer: () -> CGPoint = { NSEvent.mouseLocation }
    private var thinking: Task<Void, Never>?
    private let defaults: UserDefaults
    private let actions: () -> [MiniBoxCenterAction]
    private var dotPanel: NSPanel?
    private var dotScale: CGFloat = 0
    private var bloomPanel: CenterPanel?
    private var intent: Task<Void, Never>?
    private var isDragging = false
    private var motion = MiniBoxCenterMotion()
    private var link: CADisplayLink?
    private var lastFrame = 0.0
    private var origin = CGPoint.zero
    private var pointerCounts = false
    private var outside = 0.0

    public init(defaults: UserDefaults = .standard, actions: @escaping () -> [MiniBoxCenterAction]) {
        self.defaults = defaults
        self.actions = actions
        super.init()
        model.onPress = { [weak self] in self?.pressed() }
        model.onPick = { [weak self] in self?.pick($0) }
    }

    /// Each AI request has its own lifetime, even across overlapping conversations.
    public enum Signal: Sendable { case started(UUID), finished(UUID), cancelled(UUID) }
    private static weak var active: MiniBoxCenterController?
    public static func signal(_ event: Signal) { active?.model.signal(event) }

    /// How many items wait for the user. The dot shows it.
    public var badge: Int {
        get { model.badge }
        set { if model.badge != newValue { model.badge = newValue } }
    }

    public var warning: String? {
        get { model.warning }
        set { if model.warning != newValue { model.warning = newValue } }
    }

    public var isDotVisible: Bool {
        get { !defaults.bool(forKey: Key.hidden) }
        set {
            defaults.set(!newValue, forKey: Key.hidden)
            newValue ? placeDot() : dotPanel?.orderOut(nil)
        }
    }

    private var scale: CGFloat { MiniBoxDisplayScale.shared.metrics.text }
    private var removed: Set<String> { Set(defaults.stringArray(forKey: Key.removed) ?? []) }
    var shownActions: [MiniBoxCenterAction] { actions().filter { !removed.contains($0.id) } }

    public func start() {
        Self.active = self
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(self, selector: #selector(follow), name: NSWorkspace.didActivateApplicationNotification, object: nil)
        workspace.addObserver(self, selector: #selector(follow), name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(follow),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)
        follow()
    }

    /// The dot goes to the screen where the pointer is, at the same place of it.
    @objc private func follow() {
        guard isDotVisible, !isDragging, bloomPanel == nil else { return }
        placeDot()
    }

    private var visible: CGRect {
        let mouse = pointer()
        return (NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main)?.visibleFrame
            ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
    }

    /// The place is kept as a share of the free area, so it means the same on every screen. The first one is the right side.
    private func dotCenter(in visible: CGRect) -> CGPoint {
        let room = visible.insetBy(dx: MiniBoxCenterLayout.inset(scale), dy: MiniBoxCenterLayout.inset(scale))
        func share(_ key: String, _ usual: Double) -> CGFloat { min(1, max(0, defaults.object(forKey: key) as? Double ?? usual)) }
        return CGPoint(x: room.minX + room.width * share(Key.x, 1), y: room.minY + room.height * share(Key.y, 0.6))
    }

    private func placeDot() {
        let side = MiniBoxCenterLayout.dotSide(scale)
        if dotScale != scale { dotPanel?.orderOut(nil) }
        let panel = dotScale == scale ? dotPanel ?? makeDot() : makeDot()
        dotScale = scale
        dotPanel = panel
        let center = dotCenter(in: visible)
        panel.setFrame(CGRect(x: center.x - side / 2, y: center.y - side / 2, width: side, height: side), display: true)
        panel.orderFrontRegardless()
    }

    private func makeDot() -> NSPanel {
        let panel = CenterPanel()
        let host = CenterDotHost(rootView: MiniBoxCenterDot(model: model, scale: scale))
        host.sizingOptions = []
        host.pointer = pointer
        host.onEnter = { [weak self] in self?.hover(true) }
        host.onExit = { [weak self] in self?.hover(false) }
        host.onClick = { [weak self] in self?.pressed() }
        host.onDrag = { [weak self] in self?.drag(to: $0, ended: $1) }
        host.onMenu = { [weak self] in self?.showMenu($0) }
        panel.contentView = host
        panel.title = "Central do Veto"
        return panel
    }

    // MARK: Open and close

    private func hover(_ inside: Bool) {
        intent?.cancel()
        guard inside, !isDragging, !model.isOpen else { return }
        // A pointer that only passes by must not open it.
        intent = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(90))
            guard !Task.isCancelled else { return }
            self?.open()
        }
    }

    private func pressed() {
        guard model.isOpen else { return open(atClick: true) }
        // The pointer opened it already. A click on the dot itself takes the first need: an empty chat.
        if let index = model.canPick(model.hot) ?? model.actions.firstIndex(where: { $0.id == "prism" }) { pick(index) } else { close() }
    }

    /// Opened by a shortcut, the actions appear around the pointer and take the keyboard: one letter starts an action.
    /// The fixed actions are there at once. The private AI fills the kept places when it has read the screen.
    public func toggleAtPointer() {
        if model.isOpen { return close() }
        // Ask first: the app in front still owns the keyboard and its selection.
        let front = NSWorkspace.shared.frontmostApplication.flatMap { $0.processIdentifier == ProcessInfo.processInfo.processIdentifier ? nil : $0.localizedName }
        open(atPointer: front ?? "", ideas: ideas?())
    }

    func open(atPointer subject: String? = nil, ideas: AsyncStream<MiniBoxCenterAction>? = nil, atClick: Bool = false) {
        let keyboard = subject != nil
        let lead = ideas == nil ? 0 : Self.ideaCount
        let list = (0..<lead).map(MiniBoxCenterAction.waiting) + shownActions
        guard list.count > lead else { return }
        intent?.cancel()
        stop()

        let area = keyboard ? visible : dotPanel.flatMap { $0.isVisible ? $0.screen?.visibleFrame : nil } ?? visible
        let mouse = pointer()
        let room = area.insetBy(dx: MiniBoxCenterLayout.inset(scale), dy: MiniBoxCenterLayout.inset(scale))
        let dot: CGPoint
        if keyboard || atClick {
            dot = CGPoint(x: min(room.maxX, max(room.minX, mouse.x)), y: min(room.maxY, max(room.minY, mouse.y)))
        } else if isDragging, let frame = dotPanel?.frame {
            dot = CGPoint(x: frame.midX, y: frame.midY)
        } else {
            dot = dotCenter(in: area)
        }
        model.hot = nil
        model.subject = subject
        model.gone = []
        model.actions = list
        model.layout = MiniBoxCenterLayout(count: list.count, lead: lead, dot: dot, area: area, scale: scale)
        motion.start(list.count, at: dot)
        model.drops = motion.drops
        model.isOpen = true
        origin = mouse
        pointerCounts = !keyboard
        outside = 0

        let panel = CenterPanel()
        panel.takesKeys = keyboard
        panel.onKey = { [weak self] in self?.handle($0) ?? false }
        panel.onResign = { [weak self] in self?.close() }
        // It covers the screen, and only an action under the pointer receives a click. All other clicks go to the app behind.
        panel.ignoresMouseEvents = true
        let host = CenterBloomHost(rootView: MiniBoxCenterBloom(model: model))
        host.onClick = { [weak self] in
            guard let self, let hot = model.canPick(model.hot) else { return }
            pick(hot)
        }
        host.sizingOptions = []
        panel.contentView = host
        panel.title = "Ações do Veto"
        panel.setFrame(area, display: true)
        bloomPanel = panel
        panel.orderFrontRegardless()
        if keyboard { panel.makeKey() }
        dotPanel?.orderFrontRegardless()
        lastFrame = 0
        link = host.displayLink(target: self, selector: #selector(frame))
        link?.add(to: .main, forMode: .common)
        guard let ideas else { return }
        thinking = Task { [weak self] in
            guard let model = self?.model, !Task.isCancelled else { return }
            let id = UUID()
            model.signal(.started(id))
            var next = 0
            defer { model.signal(next > 0 && !Task.isCancelled ? .finished(id) : .cancelled(id)) }
            for await idea in ideas {
                guard model.isOpen, !Task.isCancelled, next < Self.ideaCount else { return }
                model.actions[next] = idea
                next += 1
            }
            guard !Task.isCancelled, next < Self.ideaCount else { return }
            model.gone = Set(next..<Self.ideaCount)
        }
    }

    /// One picture of the screen: read the pointer, then move every icon a little.
    @objc private func frame(_ link: CADisplayLink) {
        guard let layout = model.layout, let panel = bloomPanel else { return stop() }
        let time = lastFrame == 0 ? 1.0 / 60 : link.timestamp - lastFrame
        lastFrame = link.timestamp
        let mouse = pointer()
        if hypot(mouse.x - origin.x, mouse.y - origin.y) > 4 { pointerCounts = true }
        let reads = model.isOpen && pointerCounts && !isDragging
        if reads {
            let hot = layout.action(at: mouse, now: model.hot).flatMap { model.gone.contains($0) ? nil : $0 }
            if hot != model.hot { model.hot = hot }
            outside = layout.isNear(mouse) ? 0 : outside + time
            if outside > 0.3 { close() }
        }
        let ignores = !(reads && model.canPick(model.hot) != nil && model.isOpen)
        if panel.ignoresMouseEvents != ignores { panel.ignoresMouseEvents = ignores }
        let isMoving = motion.step(time, layout, hot: model.hot, pointer: reads ? mouse : nil, isOpen: model.isOpen,
                                   showsNames: !isDragging, gone: model.gone, waiting: model.waiting, isCalm: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        if motion.drops != model.drops { model.drops = motion.drops }
        if !isMoving, !model.isOpen {
            stop()
        } else if !isMoving, model.isOpen {
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 10, maximum: 15, preferred: 15)
        } else {
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
        }
    }

    private func stop() {
        thinking?.cancel()
        link?.invalidate()
        link = nil
        bloomPanel?.onResign = nil
        bloomPanel?.orderOut(nil)
        bloomPanel = nil
    }

    func close() {
        guard model.isOpen else { return }
        thinking?.cancel()
        model.isOpen = false
        model.hot = nil
        bloomPanel?.onResign = nil
        bloomPanel?.ignoresMouseEvents = true
    }

    func pick(_ index: Int) {
        guard model.isOpen, model.canPick(index) != nil else { return }
        let action = model.actions[index]
        close()
        // The app in front must own the keyboard again before an action reads its selection.
        if bloomPanel?.takesKeys == true { stop() }
        Task {
            try? await Task.sleep(for: .milliseconds(60))
            action.perform()
        }
    }

    func handle(_ event: NSEvent) -> Bool {
        let count = model.actions.count
        switch event.keyCode {
        case 53: close()
        case 36, 49, 76: pick(model.canPick(model.hot) ?? model.actions.firstIndex { $0.id == "prism" } ?? count - 1)
        case 125, 124, 48: model.hot = ((model.hot ?? -1) + 1) % count
        case 126, 123: model.hot = ((model.hot ?? 0) + count - 1) % count
        default:
            guard let letter = event.charactersIgnoringModifiers?.lowercased().first,
                  let index = model.actions.firstIndex(where: { $0.key == letter }) else { return false }
            pick(index)
        }
        return true
    }

    // MARK: Place and choices

    /// While the dot moves, the icons follow it and change form with the place. A drop near an edge sticks to it.
    private func drag(to point: CGPoint, ended: Bool) {
        guard let panel = dotPanel else { return }
        isDragging = !ended
        intent?.cancel()
        if !model.isOpen, !ended { open() }
        model.hot = nil
        outside = 0
        let area = visible
        let room = area.insetBy(dx: MiniBoxCenterLayout.inset(scale), dy: MiniBoxCenterLayout.inset(scale))
        var center = CGPoint(x: min(room.maxX, max(room.minX, point.x)), y: min(room.maxY, max(room.minY, point.y)))
        if ended {
            let pull = 44 * scale
            if center.x - room.minX < pull { center.x = room.minX } else if room.maxX - center.x < pull { center.x = room.maxX }
            if center.y - room.minY < pull { center.y = room.minY } else if room.maxY - center.y < pull { center.y = room.maxY }
            defaults.set(Double((center.x - room.minX) / room.width), forKey: Key.x)
            defaults.set(Double((center.y - room.minY) / room.height), forKey: Key.y)
        }
        if model.isOpen {
            model.layout = MiniBoxCenterLayout(count: model.actions.count, dot: center, area: area, scale: scale)
            if let bloomPanel, bloomPanel.frame != area { bloomPanel.setFrame(area, display: true) }
        }
        let place = CGPoint(x: center.x - panel.frame.width / 2, y: center.y - panel.frame.height / 2)
        guard ended else { return panel.setFrameOrigin(place) }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 0.18
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().setFrameOrigin(place)
        }
    }

    private func showMenu(_ event: NSEvent) {
        guard let view = dotPanel?.contentView else { return }
        close()
        let menu = NSMenu()
        menu.addItem(.sectionHeader(title: "O que aparece aqui"))
        for action in actions() {
            let item = NSMenuItem(title: action.title, action: #selector(toggleAction), keyEquivalent: "")
            item.representedObject = action.id
            item.state = removed.contains(action.id) ? .off : .on
            item.target = self
            menu.addItem(item)
        }
        menu.addItem(.separator())
        let hide = NSMenuItem(title: "Esconder o ponto", action: #selector(hideDot), keyEquivalent: "")
        hide.target = self
        menu.addItem(hide)
        NSMenu.popUpContextMenu(menu, with: event, for: view)
    }

    @objc private func toggleAction(_ item: NSMenuItem) {
        guard let id = item.representedObject as? String else { return }
        setShown(removed.contains(id), id)
    }

    func setShown(_ shown: Bool, _ id: String) {
        var ids = removed
        if shown { ids.remove(id) } else { ids.insert(id) }
        defaults.set(ids.sorted(), forKey: Key.removed)
    }

    @objc private func hideDot() {
        isDotVisible = false
        ToastHUD.shared.show(title: "Ponto escondido", subtitle: "Volta no menu do Veto, na barra do Mac", symbolName: "eye.slash")
    }
}

/// A clear panel over every app and every space. It takes the keyboard only when a shortcut opened it.
// minibox-audit:ignore APPKIT-004 -- The dot moves by its own drag gesture and the options close by themselves
private final class CenterPanel: NSPanel {
    var takesKeys = false
    var onKey: (NSEvent) -> Bool = { _ in false }
    var onResign: (() -> Void)?

    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = .statusBar
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        appearance = NSAppearance(named: .darkAqua)
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
    }

    override var canBecomeKey: Bool { takesKeys }
    override var canBecomeMain: Bool { false }

    override func keyDown(with event: NSEvent) {
        if !onKey(event) { super.keyDown(with: event) }
    }

    override func resignKey() {
        super.resignKey()
        onResign?()
    }
}

/// A click anywhere on an action, its name or the way to it starts it. `Button` stays for VoiceOver.
private final class CenterBloomHost: NSHostingView<MiniBoxCenterBloom> {
    var onClick: () -> Void = {}
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { self }
    override func mouseDown(with event: NSEvent) { onClick() }
}

/// Tells a click from a drag, and sees the pointer while another app is in front.
private final class CenterDotHost: NSHostingView<MiniBoxCenterDot> {
    var onEnter: () -> Void = {}
    var onExit: () -> Void = {}
    var onClick: () -> Void = {}
    var onDrag: (CGPoint, Bool) -> Void = { _, _ in }
    var onMenu: (NSEvent) -> Void = { _ in }
    var pointer: () -> CGPoint = { NSEvent.mouseLocation }
    private var start: CGPoint?
    private var offset = CGVector.zero
    private var isMoving = false

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) == nil ? nil : self }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas where area.owner === self && area.options.contains(.activeAlways) { removeTrackingArea(area) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }

    override func mouseEntered(with event: NSEvent) { onEnter() }
    override func mouseExited(with event: NSEvent) { onExit() }
    override func rightMouseDown(with event: NSEvent) { onMenu(event) }

    override func mouseDown(with event: NSEvent) {
        guard let frame = window?.frame else { return }
        let point = pointer()
        start = point
        offset = CGVector(dx: frame.midX - point.x, dy: frame.midY - point.y)
        isMoving = false
    }

    private func move(_ point: CGPoint, ended: Bool) {
        onDrag(CGPoint(x: point.x + offset.dx, y: point.y + offset.dy), ended)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start else { return }
        let now = pointer()
        if !isMoving, hypot(now.x - start.x, now.y - start.y) < 5 { return }
        isMoving = true
        move(now, ended: false)
    }

    override func mouseUp(with event: NSEvent) {
        if isMoving { move(pointer(), ended: true) } else if start != nil { onClick() }
        start = nil
        isMoving = false
    }
}

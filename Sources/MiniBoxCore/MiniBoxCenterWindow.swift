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
        static let onLeft = "minibox.center.onLeft"
        static let height = "minibox.center.height"
        static let removed = "minibox.center.removedActions"
    }

    let model = MiniBoxCenterModel()
    private let defaults: UserDefaults
    private let actions: () -> [MiniBoxCenterAction]
    private var dotPanel: NSPanel?
    private var dotScale: CGFloat = 0
    private var bloomPanel: CenterPanel?
    private var watch: Task<Void, Never>?
    private var intent: Task<Void, Never>?
    private var isDragging = false

    public init(defaults: UserDefaults = .standard, actions: @escaping () -> [MiniBoxCenterAction]) {
        self.defaults = defaults
        self.actions = actions
        super.init()
        model.onPress = { [weak self] in self?.pressed() }
        model.onPick = { [weak self] in self?.pick($0) }
    }

    /// How many items wait for the user. The dot shows it.
    public var badge: Int {
        get { model.badge }
        set { if model.badge != newValue { model.badge = newValue } }
    }

    public var isDotVisible: Bool {
        get { !defaults.bool(forKey: Key.hidden) }
        set {
            defaults.set(!newValue, forKey: Key.hidden)
            newValue ? placeDot() : dotPanel?.orderOut(nil)
        }
    }

    private var onLeft: Bool { defaults.bool(forKey: Key.onLeft) }
    private var height: CGFloat { min(0.97, max(0.03, defaults.object(forKey: Key.height) as? Double ?? 0.6)) }
    private var scale: CGFloat { MiniBoxDisplayScale.shared.metrics.text }
    private var removed: Set<String> { Set(defaults.stringArray(forKey: Key.removed) ?? []) }
    var shownActions: [MiniBoxCenterAction] { actions().filter { !removed.contains($0.id) } }

    public func start() {
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(self, selector: #selector(follow), name: NSWorkspace.didActivateApplicationNotification, object: nil)
        workspace.addObserver(self, selector: #selector(follow), name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(follow),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)
        follow()
    }

    /// The dot goes to the screen where the pointer is, at the same edge and height.
    @objc private func follow() {
        guard isDotVisible, !isDragging, bloomPanel == nil else { return }
        placeDot()
    }

    private var visible: CGRect {
        let mouse = NSEvent.mouseLocation
        return (NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main)?.visibleFrame
            ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
    }

    private func dotCenter(in visible: CGRect) -> CGPoint {
        let inset = MiniBoxCenterLayout.inset(scale)
        return CGPoint(x: onLeft ? visible.minX + inset : visible.maxX - inset,
                       y: min(visible.maxY - inset, max(visible.minY + inset, visible.minY + visible.height * height)))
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
        host.onEnter = { [weak self] in self?.hover(true) }
        host.onExit = { [weak self] in self?.hover(false) }
        host.onClick = { [weak self] in self?.pressed() }
        host.onDrag = { [weak self] in self?.drag(to: $0, ended: $1) }
        host.onMenu = { [weak self] in self?.showMenu($0) }
        panel.contentView = host
        panel.title = "Central do MiniBox"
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
        guard model.isOpen else { return open() }
        // The pointer opened it already. A click on the dot itself takes the first need: an empty chat.
        if let index = model.hot ?? model.actions.firstIndex(where: { $0.id == "prism" }) { pick(index) } else { close() }
    }

    /// Opened by a shortcut, the center takes the keyboard: one letter starts an action.
    public func toggleWithKeyboard() {
        if model.isOpen { return close() }
        if isDotVisible { placeDot() }
        open(keyboard: true)
    }

    func open(keyboard: Bool = false) {
        let list = shownActions
        guard !list.isEmpty else { return }
        intent?.cancel()
        watch?.cancel()
        bloomPanel?.orderOut(nil)

        let area = dotPanel.flatMap { $0.isVisible ? $0.screen?.visibleFrame : nil } ?? visible
        let layout = MiniBoxCenterLayout(count: list.count, dot: dotCenter(in: area), visible: area, onLeft: onLeft, scale: scale)
        model.actions = list
        model.layout = layout
        model.hot = keyboard ? list.firstIndex { $0.id == "prism" } ?? 0 : nil
        model.startedAt = Date()
        model.isMoving = true
        model.isOpen = true

        let panel = CenterPanel()
        panel.takesKeys = keyboard
        panel.onKey = { [weak self] in self?.handle($0) ?? false }
        panel.onResign = { [weak self] in self?.close() }
        let host = NSHostingView(rootView: MiniBoxCenterBloom(model: model))
        host.sizingOptions = []
        panel.contentView = host
        panel.title = "Ações do MiniBox"
        panel.setFrame(layout.frame, display: true)
        bloomPanel = panel
        panel.orderFrontRegardless()
        if keyboard { panel.makeKey() }
        dotPanel?.orderFrontRegardless()
        watchPointer(over: layout, keyboard: keyboard)
    }

    /// Reads the pointer while the center is open. Each action answers on its whole band, so a small move is enough.
    private func watchPointer(over layout: MiniBoxCenterLayout, keyboard: Bool) {
        let origin = NSEvent.mouseLocation
        watch = Task { [weak self] in
            var outside = 0.0
            var pointerCounts = !keyboard
            let step = 1.0 / 60
            while !Task.isCancelled {
                guard let self, self.model.isOpen else { return }
                let mouse = NSEvent.mouseLocation
                if hypot(mouse.x - origin.x, mouse.y - origin.y) > 4, layout.frame.contains(mouse) { pointerCounts = true }
                if pointerCounts {
                    let point = CGPoint(x: mouse.x - layout.frame.minX, y: layout.frame.maxY - mouse.y)
                    let hot = layout.action(at: point)
                    if hot != self.model.hot { self.model.hot = hot }
                    outside = layout.frame.insetBy(dx: -18, dy: -18).contains(mouse) ? 0 : outside + step
                    if outside > 0.25 { return self.close() }
                }
                if self.model.isMoving, Date().timeIntervalSince(self.model.startedAt) > MiniBoxCenterMotion.settle {
                    self.model.isMoving = false
                }
                try? await Task.sleep(for: .seconds(step))
            }
        }
    }

    func close() {
        guard model.isOpen else { return }
        watch?.cancel()
        model.startedAt = Date()
        model.isMoving = true
        model.isOpen = false
        model.hot = nil
        let closing = bloomPanel
        closing?.onResign = nil
        closing?.ignoresMouseEvents = true
        watch = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(230))
            closing?.orderOut(nil)
            guard let self, self.bloomPanel === closing else { return }
            self.bloomPanel = nil
            self.model.isMoving = false
        }
    }

    private func pick(_ index: Int) {
        guard model.isOpen, model.actions.indices.contains(index) else { return }
        let action = model.actions[index]
        close()
        // The app in front must own the keyboard again before an action reads its selection.
        if bloomPanel?.takesKeys == true { bloomPanel?.orderOut(nil) }
        Task {
            try? await Task.sleep(for: .milliseconds(60))
            action.perform()
        }
    }

    func handle(_ event: NSEvent) -> Bool {
        let count = model.actions.count
        switch event.keyCode {
        case 53: close()
        case 36, 49, 76: pick(model.hot ?? 0)
        case 125, 48: model.hot = ((model.hot ?? -1) + 1) % count
        case 126: model.hot = ((model.hot ?? 0) + count - 1) % count
        default:
            guard let letter = event.charactersIgnoringModifiers?.lowercased().first,
                  let index = model.actions.firstIndex(where: { $0.key == letter }) else { return false }
            pick(index)
        }
        return true
    }

    // MARK: Place and choices

    private func drag(to point: CGPoint, ended: Bool) {
        guard let panel = dotPanel else { return }
        isDragging = !ended
        intent?.cancel()
        if model.isOpen { close() }
        guard ended else {
            return panel.setFrameOrigin(CGPoint(x: point.x - panel.frame.width / 2, y: point.y - panel.frame.height / 2))
        }
        let area = visible
        defaults.set(point.x < area.midX, forKey: Key.onLeft)
        defaults.set(Double((point.y - area.minY) / area.height), forKey: Key.height)
        let center = dotCenter(in: area)
        let origin = CGPoint(x: center.x - panel.frame.width / 2, y: center.y - panel.frame.height / 2)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 0.32
            context.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 1.4, 0.4, 1)
            panel.animator().setFrameOrigin(origin)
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
        ToastHUD.shared.show(title: "Ponto escondido", subtitle: "Volta no menu do MiniBox, na barra do Mac", symbolName: "eye.slash")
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

/// Tells a click from a drag, and sees the pointer while another app is in front.
private final class CenterDotHost: NSHostingView<MiniBoxCenterDot> {
    var onEnter: () -> Void = {}
    var onExit: () -> Void = {}
    var onClick: () -> Void = {}
    var onDrag: (CGPoint, Bool) -> Void = { _, _ in }
    var onMenu: (NSEvent) -> Void = { _ in }
    private var start: CGPoint?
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
        start = NSEvent.mouseLocation
        isMoving = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start else { return }
        let now = NSEvent.mouseLocation
        if !isMoving, hypot(now.x - start.x, now.y - start.y) < 5 { return }
        isMoving = true
        onDrag(now, false)
    }

    override func mouseUp(with event: NSEvent) {
        if isMoving { onDrag(NSEvent.mouseLocation, true) } else if start != nil { onClick() }
        start = nil
        isMoving = false
    }
}

import AppKit
import SwiftUI

/// The large viewer of a visual in a Radar card or in the Chat: a borderless panel over the whole visible area of the
/// screen the card's window is on. The one viewer of every visual (W16F for the Radar, W16J for the Chat). A panel, and not an overlay inside the card's window, because the detached Radar is 520 pt wide:
/// an overlay there would stay as small as the card. The card's window stays where it is, untouched, under the panel.
/// The viewer shows the same option and the same pins as the card: both read and write the card's own bindings.
@MainActor
public final class MiniBoxVisualViewer {
    public static let shared = MiniBoxVisualViewer()

    public private(set) var model = MiniBoxVisualZoomModel()
    private var panel: MiniBoxVisualViewerPanel?
    private weak var source: NSWindow?
    private var monitor: Any?
    private var variantIDs: [String] = []
    private var selection: Binding<String>?
    /// The Chat's visuals, when the viewer shows them (nil for a Radar option).
    private(set) var session: MiniBoxViewerSession?

    public var isOpen: Bool { panel?.isVisible == true }
    /// The id of the Chat visual on screen, nil for a Radar option or a closed viewer.
    public var currentItemID: String? { isOpen ? session?.item?.id : nil }
    /// What the zoom keys drive now: the Chat visual's zoom, or the Radar option's model.
    var activeZoom: any MiniBoxViewerZoomControl { session?.zoom ?? model }

    /// The visible frame of the screen that shows most of `source`, else the screen under the pointer, else the first one.
    public static func frame(for source: CGRect?, screens: [CGRect], pointer: CGPoint) -> CGRect? {
        let preferred = screens.first { $0.contains(pointer) }
        if let source, let home = MiniBoxWindowPlacement.home(for: source, screens: screens, preferred: preferred) { return home }
        return preferred ?? screens.first
    }

    public func present(mock: MiniBoxVisualMock, selectedVariantID: Binding<String>, pins: Binding<[MiniBoxVisualPin]>,
                        scale: MiniBoxScaleMetrics, from window: NSWindow?) {
        close(restoreFocus: false)
        guard let frame = Self.frame(for: window?.frame, screens: NSScreen.screens.map(\.visibleFrame),
                                     pointer: NSEvent.mouseLocation) else { return }
        let model = MiniBoxVisualZoomModel()
        self.model = model
        session = nil
        source = window
        variantIDs = mock.variants.map(\.id)
        selection = selectedVariantID
        let root = MiniBoxVisualMockReviewView(viewerMock: mock, selectedVariantID: selectedVariantID, pins: pins, zoom: model) { [weak self] in
            self?.close()
        }
        show(root, title: mock.title ?? "Visual", frame: frame, scale: scale, over: window)
    }

    /// Opens Chat visuals large, on `index`. ← → step through them; each opens at its own fit. `ask` is the
    /// conversation's: with it every item that has a question shows "Perguntar sobre isto" (W16N).
    public func present(items: [MiniBoxViewerItem], index: Int, accent: Color, scale: MiniBoxScaleMetrics, from window: NSWindow?,
                        ask: (@MainActor (String) -> Void)? = nil) {
        close(restoreFocus: false)
        guard !items.isEmpty, let frame = Self.frame(for: window?.frame, screens: NSScreen.screens.map(\.visibleFrame),
                                                     pointer: NSEvent.mouseLocation) else { return }
        let session = MiniBoxViewerSession(items: items, index: index, ask: ask)
        self.session = session
        source = window
        variantIDs = []
        selection = nil
        let root = MiniBoxViewerPage(session: session, accent: accent, onAsk: { [weak self] in self?.ask($0) }) { [weak self] in
            self?.close()
        }
        show(root, title: session.item?.title ?? "Visual", frame: frame, scale: scale, over: window)
    }

    /// The same session without a panel: tests drive the keys of a Chat viewer with it.
    func load(items: [MiniBoxViewerItem], index: Int, ask: (@MainActor (String) -> Void)? = nil) {
        session = MiniBoxViewerSession(items: items, index: index, ask: ask)
    }

    /// Sends a question about the visual to the conversation that opened the viewer. The viewer closes first, so the
    /// answer is in sight and the conversation's window has the keyboard back; the conversation then focuses its field.
    /// Every kind asks the same way: the bar's "Perguntar sobre isto" and a diagram's "Explicar este ponto".
    public func ask(_ question: String) {
        guard let ask = session?.ask else { return }
        close()
        ask(question)
    }

    private func show(_ content: some View, title: String, frame: CGRect, scale: MiniBoxScaleMetrics, over window: NSWindow?) {
        let panel = MiniBoxVisualViewerPanel(contentRect: frame, styleMask: [.borderless, .resizable], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.isFloatingPanel = true
        panel.level = NSWindow.Level(rawValue: max(window?.level.rawValue ?? 0, NSWindow.Level.floating.rawValue) + 1)
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        panel.title = title
        let root = content
            .environment(\.miniboxIsGlassShell, false)
            .padding(MiniBoxTheme.Space.s3)
            .miniBoxWindowShell()
            .environment(\.miniboxScale, scale)
        panel.contentView = NSHostingView(rootView: root)
        MiniBoxWindowShellHost.prepare(panel)
        MiniBoxWindowDragInstaller.install(on: panel)
        panel.setFrame(frame, display: true)
        self.panel = panel
        // The one way to the front: on the desktop in use, then MiniBox becomes active (MiniBoxWindowFront).
        panel.showHere()
        installMonitor()
    }

    /// Esc, the close button or a new viewer. The card's window gets the keyboard back.
    public func close(restoreFocus: Bool = true) {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        panel?.orderOut(nil)
        panel = nil
        selection = nil
        session = nil
        if restoreFocus, let source, source.isVisible { source.makeKeyAndOrderFront(nil) }
    }

    public func perform(_ command: MiniBoxVisualViewerCommand) {
        switch command {
        case .close: close()
        case .zoomIn: activeZoom.stepIn()
        case .zoomOut: activeZoom.stepOut()
        case .fit: activeZoom.fitToScreen()
        case .previousVariant, .nextVariant, .variant:
            if let session {
                switch command {
                case .previousVariant: session.step(-1)
                case .nextVariant: session.step(1)
                default: break
                }
                return
            }
            guard let selection, let next = Self.variant(after: command, current: selection.wrappedValue, in: variantIDs) else { return }
            selection.wrappedValue = next
        }
    }

    /// Chat visuals have no lettered options: A–D stay with the content, and ← → step only when there is more than one
    /// visual (otherwise a diagram walks its steps with them).
    static func sessionTakes(_ command: MiniBoxVisualViewerCommand, itemCount: Int) -> Bool {
        switch command {
        case .variant: return false
        case .previousVariant, .nextVariant: return itemCount > 1
        default: return true
        }
    }

    /// The option a key picks. ← and → stop at the ends.
    public static func variant(after command: MiniBoxVisualViewerCommand, current: String, in ids: [String]) -> String? {
        guard !ids.isEmpty else { return nil }
        let index = ids.firstIndex(of: current) ?? 0
        switch command {
        case .previousVariant: return ids[max(0, index - 1)]
        case .nextVariant: return ids[min(ids.count - 1, index + 1)]
        case .variant(let i): return ids.indices.contains(i) ? ids[i] : nil
        default: return nil
        }
    }

    private func installMonitor() {
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .scrollWheel, .magnify]) { [weak self] event in
            MainActor.assumeIsolated { self?.handle(event) ?? false } ? nil : event
        }
    }

    /// Returns true when the viewer used the event.
    private func handle(_ event: NSEvent) -> Bool {
        guard let panel, event.window === panel else { return false }
        switch event.type {
        case .keyDown:
            // Typing a pin's note keeps every key, Esc included (it closes the note first).
            if panel.firstResponder is NSText { return false }
            guard let command = MiniBoxVisualViewerKeys.command(keyCode: event.keyCode, characters: event.charactersIgnoringModifiers,
                                                                modifiers: event.modifierFlags) else { return false }
            if let session, !Self.sessionTakes(command, itemCount: session.items.count) { return false }
            perform(command)
            return true
        case .scrollWheel, .magnify:
            if let session {
                return handleItemPointer(event, pointer: session.item?.pointer ?? .content, zoom: session.zoom, in: panel)
            }
            guard let point = workspacePoint(event, in: panel, frame: model.workspaceFrame) else { return false }
            if event.type == .magnify {
                model.magnify(by: event.magnification, anchor: point)
            } else if event.modifierFlags.contains(.command) {
                model.magnify(by: MiniBoxVisualZoomMath.scrollMagnification(deltaY: event.scrollingDeltaY,
                                                                            precise: event.hasPreciseScrollingDeltas), anchor: point)
            } else {
                let step: CGFloat = event.hasPreciseScrollingDeltas ? 1 : 12
                model.scroll(dx: event.scrollingDeltaX * step, dy: event.scrollingDeltaY * step)
            }
            return true
        default:
            return false
        }
    }

    /// A pinch or a scroll over a Chat visual: what the item's `pointer` lets the viewer take. A web page keeps both: an
    /// HTML page gives its pinch and ⌘-scroll to the same zoom itself, with the point under the pointer (W16T).
    private func handleItemPointer(_ event: NSEvent, pointer: MiniBoxViewerItem.Pointer, zoom: any MiniBoxViewerZoomControl,
                                   in panel: NSWindow) -> Bool {
        let picture = zoom as? MiniBoxVisualZoomModel
        let point = picture.flatMap { workspacePoint(event, in: panel, frame: $0.workspaceFrame) }
        switch (pointer, event.type) {
        case (.content, _):
            return false
        case (_, .magnify):
            zoom.pinch(by: event.magnification, at: point)
            return true
        case (_, _) where event.modifierFlags.contains(.command):
            zoom.pinch(by: MiniBoxVisualZoomMath.scrollMagnification(deltaY: event.scrollingDeltaY,
                                                                     precise: event.hasPreciseScrollingDeltas), at: point)
            return true
        case (.zoomAndPan, _):
            guard let picture, point != nil else { return false }
            let step: CGFloat = event.hasPreciseScrollingDeltas ? 1 : 12
            picture.scroll(dx: event.scrollingDeltaX * step, dy: event.scrollingDeltaY * step)
            return true
        default:
            // A diagram scrolls itself when it is larger than the screen.
            return false
        }
    }

    /// The event's place inside the workspace, top-left, or nil when it is over the toolbar or the comments.
    private func workspacePoint(_ event: NSEvent, in panel: NSWindow, frame: CGRect) -> CGPoint? {
        guard let content = panel.contentView else { return nil }
        let p = event.locationInWindow
        let point = CGPoint(x: p.x, y: content.bounds.height - p.y)
        guard frame.contains(point) else { return nil }
        return CGPoint(x: point.x - frame.minX, y: point.y - frame.minY)
    }
}

/// A borderless panel that takes the keyboard, so Esc, ⌘+ and the arrows reach the viewer.
final class MiniBoxVisualViewerPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    /// A moved or resized viewer stays on a real screen (R11).
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        MiniBoxWindowPlacement.constrain(frameRect, in: self) { super.constrainFrameRect(frameRect, to: screen) }
    }
}

/// The window a SwiftUI view lives in, read when it is needed.
@MainActor final class MiniBoxHostWindowBox { weak var view: NSView?; var window: NSWindow? { view?.window } }

struct MiniBoxHostWindowReader: NSViewRepresentable {
    let box: MiniBoxHostWindowBox
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        box.view = view
        return view
    }
    func updateNSView(_ view: NSView, context: Context) { box.view = view }
}

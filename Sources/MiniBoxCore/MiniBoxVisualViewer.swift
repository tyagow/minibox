import AppKit
import SwiftUI

/// The large viewer of a visual in a Radar card: a borderless panel over the whole visible area of the screen the
/// card's window is on. A panel, and not an overlay inside the card's window, because the detached Radar is 520 pt wide:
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

    public var isOpen: Bool { panel?.isVisible == true }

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
        source = window
        variantIDs = mock.variants.map(\.id)
        selection = selectedVariantID

        let panel = MiniBoxVisualViewerPanel(contentRect: frame, styleMask: [.borderless, .resizable], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.isFloatingPanel = true
        panel.level = NSWindow.Level(rawValue: max(window?.level.rawValue ?? 0, NSWindow.Level.floating.rawValue) + 1)
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        panel.title = mock.title ?? "Visual"
        let root = MiniBoxVisualMockReviewView(viewerMock: mock, selectedVariantID: selectedVariantID, pins: pins, zoom: model) { [weak self] in
            self?.close()
        }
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
        if restoreFocus, let source, source.isVisible { source.makeKeyAndOrderFront(nil) }
    }

    public func perform(_ command: MiniBoxVisualViewerCommand) {
        switch command {
        case .close: close()
        case .zoomIn: model.zoomIn()
        case .zoomOut: model.zoomOut()
        case .fit: model.fit()
        case .previousVariant, .nextVariant, .variant:
            guard let selection, let next = Self.variant(after: command, current: selection.wrappedValue, in: variantIDs) else { return }
            selection.wrappedValue = next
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
            perform(command)
            return true
        case .scrollWheel, .magnify:
            guard let point = workspacePoint(event, in: panel) else { return false }
            if event.type == .magnify {
                model.magnify(by: event.magnification, anchor: point)
            } else if event.modifierFlags.contains(.command) {
                model.magnify(by: event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 0.01 : 0.1), anchor: point)
            } else {
                let step: CGFloat = event.hasPreciseScrollingDeltas ? 1 : 12
                model.scroll(dx: event.scrollingDeltaX * step, dy: event.scrollingDeltaY * step)
            }
            return true
        default:
            return false
        }
    }

    /// The event's place inside the workspace, top-left, or nil when it is over the toolbar or the comments.
    private func workspacePoint(_ event: NSEvent, in panel: NSWindow) -> CGPoint? {
        guard let content = panel.contentView else { return nil }
        let p = event.locationInWindow
        let point = CGPoint(x: p.x, y: content.bounds.height - p.y)
        let frame = model.workspaceFrame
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

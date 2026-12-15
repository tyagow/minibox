import AppKit
import SwiftUI

public extension View {
    /// Applies the shared text size and spacing, and handles ⌘+ / ⌘− / ⌘0 and ⌘-scroll in this window.
    /// A view docked inside another scaled window passes `showsToast: false`, so one change shows one toast.
    func miniBoxDisplay(store: MiniBoxDisplayScale = .shared, editing: Bool = false,
                        showsToast: Bool = true) -> some View {
        modifier(ScaleSurface(store: store, editing: editing, showsToast: showsToast))
    }

    func miniBoxPinch(store: MiniBoxDisplayScale = .shared) -> some View {
        modifier(ScalePinch(store: store))
    }
}

/// The root of a view hosted in its own panel or overlay (a toast, a HUD, the SnapShot toolbar), which has no scaled
/// window above it. It gives the view Tiago's text size from `store` and follows his changes live, without the
/// ⌘+ / ⌘− keys and toast of `miniBoxDisplay`. `content` stays readable so a host can swap or inspect its view.
public struct MiniBoxScaledRoot<Content: View>: View {
    public let content: Content
    private let store: MiniBoxDisplayScale

    public init(_ content: Content, store: MiniBoxDisplayScale = .shared) {
        self.content = content
        self.store = store
    }

    public var body: some View {
        content.environment(\.miniboxScale, store.metrics)
    }
}

private struct ScalePinch: ViewModifier {
    let store: MiniBoxDisplayScale
    @State private var initial: Double?
    @GestureState private var pinching = false

    func body(content: Content) -> some View {
        content
            .simultaneousGesture(MagnifyGesture(minimumScaleDelta: 0.005)
                .updating($pinching) { _, active, _ in active = true }
                .onChanged { value in
                    let start = initial ?? store.metrics.text
                    initial = start
                    store.set(readingScale: start * value.magnification, persist: false)
                })
            .onChange(of: pinching) { _, active in
                if !active, initial != nil {
                    initial = nil
                    store.save()
                }
            }
    }
}

private struct ScaleSurface: ViewModifier {
    let store: MiniBoxDisplayScale
    let editing: Bool
    let showsToast: Bool
    @State private var boost = 1.0
    @State private var toast: String?
    @State private var fade: Task<Void, Never>?
    @State private var scrollCommit: Task<Void, Never>?

    func body(content: Content) -> some View {
        let base = store.metrics
        let metrics = store.metrics(boost: boost)
        content
            .font(metrics.font(.body))
            .environment(\.miniboxScale, metrics)
            .background {
                GeometryReader { proxy in
                    ScaleEvents(zoom: zoom)
                        .onChange(of: editing ? nil : proxy.size, initial: true) { _, size in
                            guard let size else { return }
                            // Prism focuses its empty composer on launch. Only freeze a real draft.
                            if let editor = NSApp?.keyWindow?.firstResponder as? NSTextView,
                               editor.isEditable, !editor.string.isEmpty || editor.hasMarkedText() { return }
                            boost = MiniBoxScaleMetrics.opticalBoost(size)
                        }
                }
            }
            .overlay(alignment: .bottom) {
                if let toast {
                    Text(toast).font(metrics.font(12, weight: .semibold)).monospacedDigit()
                        .padding(.horizontal, 15).padding(.vertical, 7)
                        .background(.regularMaterial, in: Capsule())
                        .overlay(Capsule().strokeBorder(.primary.opacity(0.14)))
                        .shadow(radius: 5).padding(.bottom, 10).allowsHitTesting(false)
                }
            }
            .onChange(of: base) { _, value in
                guard showsToast else { return }
                fade?.cancel()
                toast = "\(Int((value.text * 100).rounded()))% · \(value.density.label) · ⌘0"
                fade = Task {
                    try? await Task.sleep(for: .milliseconds(1400))
                    guard !Task.isCancelled else { return }
                    withAnimation(.easeOut(duration: 0.18)) { toast = nil }
                }
            }
    }

    private func zoom(delta: Double?, scrolling: Bool) {
        let text = delta.map { store.metrics.text + $0 } ?? 1
        store.set(readingScale: text, persist: !scrolling)
        scrollCommit?.cancel()
        if scrolling {
            scrollCommit = Task {
                try? await Task.sleep(for: .milliseconds(180))
                if !Task.isCancelled { store.save() }
            }
        }
    }
}

// A docked Ticker shares its window with Prism, so only the first region in a window handles an event.
private struct ScaleEvents: NSViewRepresentable {
    let zoom: (Double?, Bool) -> Void

    final class Region: NSView {
        static let regions = NSHashTable<Region>.weakObjects()
        var monitor: Any?
        var zoom: ((Double?, Bool) -> Void)?

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        func handle(_ event: NSEvent) -> NSEvent? {
            guard let window, event.window === window, !isHiddenOrHasHiddenAncestor else { return event }
            let key = event.type == .keyDown
            let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
            guard flags == .command || (key && flags == [.command, .shift]),
                  Self.regions.allObjects.first(where: {
                      $0.window === window && !$0.isHiddenOrHasHiddenAncestor
                  }) === self else { return event }
            if !key {
                guard event.momentumPhase.isEmpty else { return event }
                let dy = event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 0.003 : 0.05)
                if dy != 0 { zoom?(min(0.12, max(-0.12, dy)), true) }
                return nil
            }
            guard window.isKeyWindow, !HotkeyManager.shared.isSuspended else { return event }
            switch event.charactersIgnoringModifiers {
            case "+", "=": zoom?(0.1, false)
            case "-" where flags == .command: zoom?(-0.1, false)
            case "0" where flags == .command: zoom?(nil, false)
            default: return event
            }
            return nil
        }
    }

    func makeNSView(context: Context) -> Region {
        let region = Region()
        Region.regions.add(region)
        region.monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .scrollWheel]) { [weak region] event in
            guard let region else { return event }
            return region.handle(event)
        }
        return region
    }

    func updateNSView(_ view: Region, context: Context) { view.zoom = zoom }
    static func dismantleNSView(_ view: Region, coordinator: ()) {
        if let monitor = view.monitor { NSEvent.removeMonitor(monitor) }
        Region.regions.remove(view)
    }
}

public struct MiniBoxScaleButton: View {
    private let store: MiniBoxDisplayScale
    @Environment(\.miniboxScale) private var metrics
    @State private var open = false

    public init(store: MiniBoxDisplayScale = .shared) {
        self.store = store
    }

    public var body: some View {
        Button("Aa") { open.toggle() }
            .font(metrics.font(.callout).weight(.semibold)).buttonStyle(.plain)
            .padding(.horizontal, metrics.space(6)).frame(minHeight: metrics.controlHeight(24))
            .background(.primary.opacity(0.08), in: Capsule())
            .miniBoxIconLabel(name: "Ajustar tamanho", shortcut: "⌘+ / ⌘− / ⌘0", side: .bottom)
            .popover(isPresented: $open) { controls }
    }

    private static let presets = [("Compacto", 90), ("Padrão", 100), ("Leitura", 125), ("Foco", 150), ("Cinema", 180)]
    private func setText(_ value: Double) { store.set(readingScale: value) }

    private var controls: some View {
        let value = store.metrics
        let percentage = Int((value.text * 100).rounded())
        let accent = Color.indigo
        return MiniBoxPopoverShell(size: .standard) {
            MiniBoxPopoverHeader(icon: "textformat.size", accent: accent, title: "Aparência",
                                 subtitle: "Vale para todo o Veto", badge: "\(percentage)%")
            MiniBoxPopoverSection(title: "Tamanho do texto", trailing: {
                Text("⌘−   ⌘0   ⌘+").font(value.font(.caption)).foregroundStyle(.secondary)
            }) {
                let columns = value.text > 1.4 ? 3 : 5
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: value.space(6)), count: columns)) {
                    ForEach(Self.presets, id: \.1) { preset in
                        Button { setText(Double(preset.1) / 100) } label: {
                            MiniBoxPopoverCard(isSelected: percentage == preset.1, accent: accent) {
                                VStack(spacing: value.space(3)) {
                                    Text("\(preset.1)%").monospacedDigit().fontWeight(.semibold)
                                    Text(preset.0).font(value.font(.caption)).foregroundStyle(.secondary)
                                }
                                .frame(maxWidth: .infinity).padding(.vertical, value.space(9))
                            }
                        }.buttonStyle(.plain)
                    }
                }
                HStack {
                    Button { setText(value.text - 0.05) } label: { Image(systemName: "minus").font(value.iconFont(11)) }
                        .buttonStyle(.miniBoxSecondary)
                        .miniBoxIconLabel(name: "Diminuir o texto", shortcut: "⌘−", side: .bottom)
                    Slider(value: Binding(get: { store.metrics.text }, set: { setText($0) }),
                           in: MiniBoxDisplayScale.range).accessibilityLabel("Tamanho do texto")
                    Button { setText(value.text + 0.05) } label: { Image(systemName: "plus").font(value.iconFont(11)) }
                        .buttonStyle(.miniBoxSecondary)
                        .miniBoxIconLabel(name: "Aumentar o texto", shortcut: "⌘+", side: .bottom)
                }
            }
            MiniBoxPopoverSection(title: "Espaçamento") {
                HStack(spacing: value.space(6)) {
                    ForEach(MiniBoxVisualDensity.allCases, id: \.self) { density in
                        MiniBoxPopoverSegment(density.label, selected: value.density == density, accent: accent) {
                            store.set(density: density)
                        }
                    }
                }
                MiniBoxPopoverCard {
                    HStack(spacing: value.space(10)) {
                        VStack(alignment: .leading, spacing: value.space(3)) {
                            Text("Veto").font(value.font(.headline))
                            Text("Texto e controles").font(value.font(.callout)).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text("Abrir").font(value.font(.callout)).padding(.horizontal, value.space(10))
                            .frame(minHeight: value.controlHeight(26)).background(accent.opacity(0.25), in: Capsule())
                    }.padding(value.space(14))
                }
            }
            HStack {
                Text("Auto-ajustar à janela")
                Spacer()
                Toggle("Auto-ajustar à janela", isOn: Binding(get: { store.preference.autoScaleWithWindow },
                    set: { store.set(autoScaleWithWindow: $0) })).toggleStyle(.miniBoxSwitch)
            }
            MiniBoxPopoverFooter {
                Button("Restaurar padrão") { store.replace(with: .init()) }
                Spacer(minLength: 0)
            }.buttonStyle(.plain)
        }
        .tint(accent)
        .environment(\.miniboxScale, value)
    }
}

public struct MiniBoxSplitDivider: View {
    let state: MiniBoxSurfaceState
    let available: CGFloat
    let minimum: CGFloat
    let otherMinimum: CGFloat
    @State private var start: CGFloat?
    @State private var hovering = false

    public init(state: MiniBoxSurfaceState, available: CGFloat, minimum: CGFloat, otherMinimum: CGFloat) {
        self.state = state
        self.available = available
        self.minimum = minimum
        self.otherMinimum = otherMinimum
    }

    public var body: some View {
        Rectangle().fill(.primary.opacity(0.15)).frame(width: 1)
            .overlay { Capsule().fill(hovering || start != nil ? Color.accentColor : .secondary).frame(width: 3, height: 32) }
            .frame(width: 10).contentShape(Rectangle())
            .onHover { inside in
                guard hovering != inside else { return }
                hovering = inside
                if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() }
            }
            .onDisappear {
                if hovering { NSCursor.pop(); hovering = false }
            }
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { drag in
                    guard available > 0 else { return }
                    let initial = start ?? state.listWidth(available: available, minimum: minimum, otherMinimum: otherMinimum)
                    start = initial
                    let next = initial + drag.translation.width
                    state.setListRatio(min(available - otherMinimum, max(minimum, next)) / available, persist: false)
                }
                .onEnded { _ in
                    start = nil
                    state.setListRatio(state.listRatio)
                })
            .help("Arraste para ajustar a largura")
    }
}

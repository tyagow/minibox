import AppKit
import SwiftUI

public extension View {
    func miniBoxDisplay(_ scope: MiniBoxScaleScope, store: MiniBoxDisplayScale = .shared,
                        editing: Bool = false) -> some View {
        modifier(ScaleSurface(scope: scope, store: store, editing: editing))
    }

    func miniBoxPinch(_ scope: MiniBoxScaleScope, store: MiniBoxDisplayScale = .shared) -> some View {
        modifier(ScalePinch(scope: scope, store: store))
    }
}

private extension MiniBoxDisplayScale {
    func edit(_ scope: MiniBoxScaleScope, _ change: () -> Void) {
        let before = local(scope)
        change()
        let after = local(scope)
        guard scope == .ticker, self === MiniBoxDisplayScale.shared,
              before.readingScale != after.readingScale || before.density != after.density else { return }
        let apps = MiniBoxAppContextStore.shared
        var original = MiniBoxSurfaceRule(readingScale: before.readingScale, density: before.density)
        if let previous = apps.suggestion, previous.savedID == nil, previous.after == original {
            original = previous.before
        }
        apps.suggestSurface(before: original, after: .init(readingScale: after.readingScale, density: after.density))
    }
}

private struct ScalePinch: ViewModifier {
    let scope: MiniBoxScaleScope
    let store: MiniBoxDisplayScale
    @State private var initial: Double?
    @GestureState private var pinching = false

    func body(content: Content) -> some View {
        content
            .simultaneousGesture(MagnifyGesture(minimumScaleDelta: 0.005)
                .updating($pinching) { _, active, _ in active = true }
                .onChanged { value in
                    let start = initial ?? store.metrics(scope).text
                    initial = start
                    store.edit(scope) { store.set(scope, readingScale: start * value.magnification, persist: false) }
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
    let scope: MiniBoxScaleScope
    let store: MiniBoxDisplayScale
    let editing: Bool
    @State private var boost = 1.0
    @State private var toast: String?
    @State private var fade: Task<Void, Never>?
    @State private var scrollCommit: Task<Void, Never>?

    func body(content: Content) -> some View {
        let base = store.metrics(scope)
        let metrics = store.metrics(scope, boost: boost)
        content
            .font(metrics.font(.body))
            .environment(\.miniboxScale, metrics)
            .background {
                GeometryReader { proxy in
                    ScaleEvents(scope: scope, zoom: zoom)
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
                    Text(toast).font(.system(size: 12, weight: .semibold)).monospacedDigit()
                        .padding(.horizontal, 15).padding(.vertical, 7)
                        .background(.regularMaterial, in: Capsule())
                        .overlay(Capsule().strokeBorder(.primary.opacity(0.14)))
                        .shadow(radius: 5).padding(.bottom, 10).allowsHitTesting(false)
                }
            }
            .onChange(of: base) { _, value in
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
        let text = delta.map { store.metrics(scope).text + $0 } ?? 1
        store.edit(scope) { store.set(scope, readingScale: text, persist: !scrolling) }
        scrollCommit?.cancel()
        if scrolling {
            scrollCommit = Task {
                try? await Task.sleep(for: .milliseconds(180))
                if !Task.isCancelled { store.save() }
            }
        }
    }
}

// Scope events to the owning panel. A docked rail shares its window with Prism,
// so route keyboard zoom to the last clicked pane and wheel zoom to the pointer.
private struct ScaleEvents: NSViewRepresentable {
    let scope: MiniBoxScaleScope
    let zoom: (Double?, Bool) -> Void

    final class Region: NSView {
        static weak var active: Region?
        static let regions = NSHashTable<Region>.weakObjects()
        var monitor: Any?
        var scope: MiniBoxScaleScope = .global
        var zoom: ((Double?, Bool) -> Void)?

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        func handle(_ event: NSEvent) -> NSEvent? {
            guard let window, event.window === window, !isHiddenOrHasHiddenAncestor else { return event }
            let key = event.type == .keyDown
            let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
            if event.type != .leftMouseDown && flags != .command && !(key && flags == [.command, .shift]) {
                return event
            }
            let point = key ? window.mouseLocationOutsideOfEventStream : event.locationInWindow
            let underPointer = Self.regions.allObjects.filter {
                $0.window === window && !$0.isHiddenOrHasHiddenAncestor && $0.bounds.contains($0.convert(point, from: nil))
            }.first { $0.scope == .ticker }
            let owner = key && Self.active?.window === window ? Self.active : underPointer
            guard owner === self || (owner == nil && (scope != .ticker || !Self.regions.allObjects.contains {
                $0.window === window && $0.scope == .prism
            })) else { return event }
            if event.type == .leftMouseDown {
                if bounds.contains(convert(point, from: nil)) { Self.active = self }
                return event
            }
            if !key {
                guard flags == .command, event.momentumPhase.isEmpty else { return event }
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
        region.scope = scope
        Region.regions.add(region)
        region.monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .scrollWheel, .leftMouseDown]) { [weak region] event in
            guard let region else { return event }
            return region.handle(event)
        }
        return region
    }

    func updateNSView(_ view: Region, context: Context) { view.zoom = zoom }
    static func dismantleNSView(_ view: Region, coordinator: ()) {
        if let monitor = view.monitor { NSEvent.removeMonitor(monitor) }
        Region.regions.remove(view)
        if Region.active === view { Region.active = nil }
    }
}

public struct MiniBoxScaleButton: View {
    private let scope: MiniBoxScaleScope
    private let store: MiniBoxDisplayScale
    @Environment(\.miniboxScale) private var metrics
    @State private var open = false
    @State private var everywhere = false

    public init(_ scope: MiniBoxScaleScope, store: MiniBoxDisplayScale = .shared) {
        self.scope = scope
        self.store = store
    }

    public var body: some View {
        Button("Aa") { open.toggle() }
            .font(metrics.font(.callout).weight(.semibold)).buttonStyle(.plain)
            .padding(.horizontal, metrics.space(6)).frame(minHeight: metrics.controlHeight(24))
            .background(.primary.opacity(0.08), in: Capsule())
            .help("Tamanho do texto e dos controles (⌘+ / ⌘− / ⌘0)")
            .popover(isPresented: $open) { controls }
    }

    private static let presets = [("Compacto", 90), ("Padrão", 100), ("Leitura", 125), ("Foco", 150), ("Cinema", 180)]
    private var target: MiniBoxScaleScope { everywhere ? .global : scope }
    private func setText(_ value: Double) {
        store.edit(target) { store.set(target, readingScale: value) }
    }

    private var controls: some View {
        let value = store.metrics(target)
        let percentage = Int((value.text * 100).rounded())
        let accent = Color.indigo
        return MiniBoxPopoverShell(size: .standard) {
            MiniBoxPopoverHeader(icon: "textformat.size", accent: accent, title: "Aparência",
                                 subtitle: "Tamanho do texto e dos controles", badge: "\(percentage)%")
            MiniBoxPopoverSection(title: "Aplicar em") {
                HStack(spacing: value.space(6)) {
                    MiniBoxPopoverSegment("Só aqui", selected: !everywhere, accent: accent) { everywhere = false }
                    MiniBoxPopoverSegment("Tudo", selected: everywhere, accent: accent) {
                        if !everywhere { store.applyEverywhere(from: scope) }
                        everywhere = true
                    }
                }
            }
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
                    Button("−") { setText(value.text - 0.05) }
                    Slider(value: Binding(get: { store.metrics(target).text }, set: setText),
                           in: MiniBoxDisplayScale.range).accessibilityLabel("Tamanho do texto")
                    Button("+") { setText(value.text + 0.05) }
                }
            }
            MiniBoxPopoverSection(title: "Espaçamento") {
                HStack(spacing: value.space(6)) {
                    ForEach(MiniBoxVisualDensity.allCases, id: \.self) { density in
                        MiniBoxPopoverSegment(density.label, selected: value.density == density, accent: accent) {
                            store.edit(target) { store.set(target, density: density) }
                        }
                    }
                }
                MiniBoxPopoverCard {
                    HStack(spacing: value.space(10)) {
                        VStack(alignment: .leading, spacing: value.space(3)) {
                            Text("MiniBox").font(value.font(.headline))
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
                Toggle("Auto-ajustar à janela", isOn: Binding(get: { store.autoScale(target) },
                    set: { store.set(target, autoScaleWithWindow: $0) })).toggleStyle(.switch).labelsHidden()
            }
            MiniBoxPopoverFooter {
                Button("Restaurar padrão") {
                    store.edit(target) {
                        store.replace(target, with: .init(readingScale: 1, density: .balanced, autoScaleWithWindow: false))
                    }
                }
                Spacer(minLength: 0)
                if !everywhere {
                    Button("Usar padrão global") { store.replace(scope, with: .init()) }
                }
            }.buttonStyle(.plain)
        }
        .tint(accent)
        .environment(\.miniboxScale, value)
    }
}

public struct MiniBoxSplitDivider: View {
    let state: MiniBoxSurfaceState
    let split: MiniBoxSurfaceState.Split
    let available: CGFloat
    let minimum: CGFloat
    let otherMinimum: CGFloat
    @State private var start: CGFloat?
    @State private var hovering = false

    public init(state: MiniBoxSurfaceState, split: MiniBoxSurfaceState.Split, available: CGFloat,
                minimum: CGFloat, otherMinimum: CGFloat) {
        self.state = state
        self.split = split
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
                    let initial = start ?? state.paneWidth(split, available: available, minimum: minimum, otherMinimum: otherMinimum)
                    start = initial
                    let next = initial + drag.translation.width * (split == .rail ? -1 : 1)
                    state.setRatio(min(available - otherMinimum, max(minimum, next)) / available, for: split, persist: false)
                }
                .onEnded { _ in
                    start = nil
                    state.setRatio(state.ratio(split), for: split)
                })
            .help("Arraste para ajustar a largura")
    }
}

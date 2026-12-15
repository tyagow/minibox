import AppKit
import MiniBoxCore
import SwiftUI

/// Layout can add hundreds of points below the viewport in one pass. Only a reader's
/// movement away from the end should pause following, even inside the 48pt return zone.
struct PrismScrollFollow {
    private(set) var userScrolledUp = false
    private(set) var isNearBottom = true

    mutating func observe(distance: CGFloat, movementTowardEnd: CGFloat = 0) {
        isNearBottom = distance <= 48
        if movementTowardEnd < 0 && distance > 0 {
            userScrolledUp = true
        } else if distance <= 0 || (movementTowardEnd > 0 && isNearBottom) {
            userScrolledUp = false
        }
    }

    mutating func resume() { userScrolledUp = false }
    func shouldFollow(enabled: Bool) -> Bool { enabled && !userScrolledUp }
}

struct PrismStickyScroll<Content: View>: View {
    let anchor: String
    let turn: PrismConversationTurn?
    var count = 1
    /// A turn to bring to the top, after a search opened it.
    var focus: ChatTurnFocus?
    /// The width of the page under the turns. The jump pill sits on the page's trailing edge, not on the window's.
    var pageWidth: CGFloat = .infinity
    @ViewBuilder let content: Content
    @Environment(\.miniboxScale) private var metrics
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(PrismCardSession.autoScrollDefaultsKey) private var autoScrollOnFinish = true
    @State private var away = false
    @State private var jump = 0

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 0) {
                    content
                    Color.clear.frame(height: 1).id(anchor)
                }
                .background {
                    PrismScrollBottomTracker(turn: turn, count: count, enabled: autoScrollOnFinish, jump: jump,
                                             away: $away) { proxy.scrollTo(anchor, anchor: .bottom) }
                }
            }
            // The turns fade under the top and bottom edges instead of being cut by a straight line.
            .mask { ChatScrollEdgeMask(height: metrics.space(16)) }
            .task(id: focus?.token) {
                // Wait for the new conversation's first layout, then go to the turn the search found.
                guard let focus else { return }
                for delay in [120, 260] {
                    try? await Task.sleep(for: .milliseconds(delay))
                    guard !Task.isCancelled else { return }
                    proxy.scrollTo(focus.turn, anchor: .top)
                }
            }
            .overlay(alignment: .bottom) {
                if away || !autoScrollOnFinish {
                    HStack(spacing: metrics.space(6)) {
                        if away {
                            Button { jump += 1 } label: {
                                HStack(spacing: metrics.space(5)) {
                                    Image(systemName: "arrow.down")
                                    if turn?.isRunning == true {
                                        Text("Nova resposta")
                                        Image(systemName: "circle.fill")
                                            .font(metrics.iconFont(6))
                                            .foregroundStyle(prismAccent)
                                            .symbolEffect(.pulse, options: .repeating)
                                    } else {
                                        Text("Ir para o final")
                                    }
                                }
                            }
                            Capsule().fill(MiniBoxTheme.Obsidian.lineStrong).frame(width: 1, height: metrics.space(12))
                        }
                        Button {
                            autoScrollOnFinish.toggle()
                        } label: {
                            Image(systemName: autoScrollOnFinish ? "lock.fill" : "lock.open")
                                .foregroundStyle(MiniBoxTheme.Obsidian.muted)
                                .frame(width: metrics.controlHeight(24), height: metrics.controlHeight(24)).contentShape(Circle())
                        }
                        .miniBoxIconLabel(name: autoScrollOnFinish ? "Pausar rolagem automática" : "Seguir novas respostas")
                    }
                    .buttonStyle(.plain)
                    .font(metrics.font(.caption).weight(.medium))
                    .foregroundStyle(MiniBoxTheme.Obsidian.ink)
                    .padding(.leading, metrics.space(away ? 12 : 4))
                    .padding(.trailing, metrics.space(4))
                    .padding(.vertical, metrics.space(4))
                    .background { MiniBoxGlassBackdrop(.popover, blurs: false).clipShape(Capsule()) }
                    .overlay(Capsule().strokeBorder(MiniBoxTheme.GlassShell.cardRim, lineWidth: 0.75))
                    .shadow(color: .black.opacity(0.32), radius: 8, y: 3)
                    .padding(metrics.space(12))
                    // On the page, like the source card and the composer: at a wide window the scroll view is much
                    // wider than the reading column, and its right edge left the pill floating outside the page.
                    .frame(maxWidth: pageWidth, alignment: .trailing)
                    .padding(.horizontal, metrics.space(ChatStyle.Thread.pageMargin))
                    .frame(maxWidth: .infinity)
                    .transition(.opacity)
                }
            }
            // The pill fades in and out where it stands, never a hard cut.
            .animation(reduceMotion ? nil : MiniBoxTheme.Motion.fade, value: away || !autoScrollOnFinish)
        }
    }
}

struct PrismScrollBottomTracker: NSViewRepresentable {
    let turn: PrismConversationTurn?
    let count: Int
    let enabled: Bool
    let jump: Int
    @Binding var away: Bool
    let fallback: () -> Void

    func makeNSView(context: Context) -> Probe { Probe() }

    func updateNSView(_ probe: Probe, context: Context) {
        let old = probe.settings
        probe.settings = self
        let submitted = old?.turn?.id != turn?.id && (turn?.isRunning == true || count > (old?.count ?? count))
        if submitted || (old != nil && (old?.jump != jump || (enabled && old?.enabled == false))) {
            probe.resume()
        } else if old?.turn != turn || old?.count != count || old?.enabled != enabled {
            probe.schedule()
        }
    }

    final class Probe: NSView {
        var settings: PrismScrollBottomTracker?
        private var follow = PrismScrollFollow()
        private var pending = false
        private var force = false
        private var previousVisible = CGRect.null
        private var previousHeight: CGFloat = 0
        private weak var scroll: NSScrollView?

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            let center = NotificationCenter.default
            center.removeObserver(self)
            scroll = nil
            guard window != nil else { return }
            if let host = enclosingScrollView, let document = host.documentView {
                scroll = host
                host.contentView.postsBoundsChangedNotifications = true
                document.postsFrameChangedNotifications = true
                center.addObserver(self, selector: #selector(boundsChanged), name: NSView.boundsDidChangeNotification, object: host.contentView)
                center.addObserver(self, selector: #selector(boundsChanged), name: NSScrollView.didLiveScrollNotification, object: host)
                center.addObserver(self, selector: #selector(schedule), name: NSView.frameDidChangeNotification, object: document)
            }
            schedule()
        }

        private func measure(readerMovement: Bool) {
            guard let scroll, let document = scroll.documentView else { return }
            let visible = scroll.documentVisibleRect
            let height = document.bounds.height
            let flipped = document.isFlipped
            let distance = flipped ? document.bounds.maxY - visible.maxY : visible.minY - document.bounds.minY
            let stable = previousVisible.size == visible.size && previousHeight == height
            let delta = (visible.minY - previousVisible.minY) * (flipped ? 1 : -1)
            follow.observe(distance: distance, movementTowardEnd: readerMovement && stable ? delta : 0)
            previousVisible = visible
            previousHeight = height
        }

        @objc private func boundsChanged() {
            // Wheel, trackpad, keyboard and scrollbar changes all move the clip view.
            measure(readerMovement: true)
            if follow.userScrolledUp { force = false }
            schedule()
        }

        func resume() {
            follow.resume()
            force = true
            schedule()
        }

        @objc func schedule() {
            guard !pending else { return }
            pending = true
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(16)) { [weak self] in
                guard let self else { return }
                pending = false
                guard window != nil, let settings else { return }
                measure(readerMovement: false)
                if force || follow.shouldFollow(enabled: settings.enabled) {
                    force = false
                    scrollEnclosingScrollViewToBottom()
                    measure(readerMovement: false)
                }
                let away = follow.userScrolledUp || !follow.isNearBottom
                if settings.away != away { settings.away = away }
            }
        }

        private func scrollEnclosingScrollViewToBottom() {
            guard let scroll, let document = scroll.documentView else {
                settings?.fallback()
                return
            }
            let clip = scroll.contentView
            var target = clip.bounds
            target.origin.y = document.isFlipped ? max(0, document.frame.maxY - target.height) : document.frame.minY
            target = clip.constrainBoundsRect(target)
            guard abs(target.minY - clip.bounds.minY) > 0.5 else { return }
            clip.scroll(to: target.origin)
            scroll.reflectScrolledClipView(clip)
        }
    }
}

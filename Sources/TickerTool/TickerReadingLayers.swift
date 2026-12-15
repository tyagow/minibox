import AppKit
import MiniBoxCore
import SwiftUI

struct TickerReadingLayers: View {
    @Environment(\.miniboxScale) private var metrics
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let item: TickerItem
    let controller: TickerHUDController
    let proxy: ScrollViewProxy?
    let desktop: Bool
    @State private var roomy = false
    @State private var cursor: Int?
    @State private var expanded: Int?
    @State private var full = false
    @State private var proof: Int?
    @State private var hover: Int?
    @State private var hoveringMode: TickerReadingMode?
    @State private var host = TickerHostWindowBox()
    @State private var monitor: Any?

    private var reader: TickerReader { controller.reader }
    private var index: TickerReadingIndex { reader.index(item) }
    private var key: String { TickerReader.key(item) }
    private var guide: TickerReader.Guide { reader.guide(item) }
    private var progress: TickerReader.Progress { reader.progress(item) }
    private var mode: TickerReadingMode { reader.mode(item) }
    private var position: Int { min(cursor ?? progress.cursor, index.chapters.count - 1) }
    private var motion: Animation? { reduceMotion ? nil : MiniBoxTheme.Motion.settle }

    var body: some View {
        VStack(alignment: .leading, spacing: metrics.space(roomy ? 16 : 8)) {
            ViewThatFits(in: .horizontal) {
                modes(labels: true)
                modes(labels: false)
                modes(labels: false, compact: true)
            }
            .id("reader-modes")
            if !progress.changed.isEmpty {
                Button {
                    if let next = index.chapters.first(where: { progress.changed.contains($0.fingerprint) }) {
                        select(.summary)
                        toggle(next.id)
                    }
                } label: {
                    Label("Novo desde a última versão · \(progress.changed.count)", systemImage: "sparkle")
                        .font(metrics.font(13, weight: .semibold)).foregroundStyle(RadarGlass.amber)
                        .frame(minHeight: 30)
                }
            }
            switch mode {
            case .summary:
                if !item.reportBody.isEmpty { summary }
            case .guided: guided
            case .decision: decision
            case .ask: question
            case .original: EmptyView()
            }
            if mode != .summary, let proof, let chapter = index.chapter(at: proof) {
                passage(proof, chapter: chapter)
                    .id("proof-\(proof)")
                    .onAppear { withAnimation(motion) { proxy?.scrollTo("proof-\(proof)") } }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .buttonStyle(.plain)
        .onGeometryChange(for: Bool.self) { geometry in
            (geometry.bounds(of: .scrollView)?.height ?? 0) >= 680
        } action: { tall in roomy = tall }
        .background(TickerHostWindowBinder(box: host).frame(width: 0, height: 0))
        .onAppear {
            reader.visit(item, chapter: mode == .guided ? position : nil)
            // AppKit's panel handles j/k and digits before SwiftUI's onKeyPress.
            // Intercept only in this reading's window, never in the composer.
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
                guard let window = host.window, window === event.window, window.isKeyWindow,
                      !(window.firstResponder is NSTextView), !(window.firstResponder is NSTextField),
                      event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty,
                      let key = event.charactersIgnoringModifiers, handle(key) else { return event }
                return nil
            }
        }
        .onDisappear {
            if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
        }
        .task(id: hover) {
            guard let hover else { return }
            do { try await Task.sleep(for: .milliseconds(360)) } catch { return }
            reveal(hover)
        }
        .onChange(of: mode) { _, value in
            proof = nil
            full = false
            expanded = nil
            if value == .guided { reader.visit(item, chapter: position) }
        }
    }

    private func modes(labels: Bool, compact: Bool = false) -> some View {
        HStack(spacing: 2) {
            ForEach(TickerReadingMode.allCases.filter { $0.available(for: item) }, id: \.self) { choice in
                let selected = choice == mode
                Button { select(choice) } label: {
                    HStack(spacing: 6) {
                        Image(systemName: choice.icon).font(metrics.font(14, weight: .medium))
                        if labels || (selected && !compact) {
                            Text(choice.title).font(metrics.font(item.hasPendingInteraction ? 12 : 13, weight: .semibold))
                        }
                    }
                    .foregroundStyle(selected ? RadarGlass.metric : RadarGlass.secondary)
                    .padding(.horizontal, compact ? 6 : 10)
                    .frame(minWidth: 30, minHeight: max(32, metrics.controlHeight(32)))
                    .background(.white.opacity(selected ? 0.14 : hoveringMode == choice ? 0.08 : 0), in: Capsule())
                    .contentShape(Capsule())
                }
                .onHover { hoveringMode = $0 ? choice : nil }
                .miniBoxIconLabel(name: choice.title, shortcut: String(choice.rawValue), side: .bottom)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .fixedSize()
        .padding(3)
        .background(RadarGlass.smoke, in: Capsule())
        .overlay(Capsule().strokeBorder(RadarGlass.hairline, lineWidth: 0.5))
        .animation(motion, value: hoveringMode)
    }

    private func select(_ choice: TickerReadingMode) {
        guard choice.available(for: item) else { return }
        withAnimation(motion) {
            reader.select(choice, for: item)
            proxy?.scrollTo("reader-modes")
        }
    }

    private func handle(_ key: String) -> Bool {
        if let digit = Int(key), let choice = TickerReadingMode(rawValue: digit) { select(choice); return true }
        if mode == .guided, ["\u{f702}", "\u{f703}", " "].contains(key) {
            move(key == "\u{f702}" ? -1 : 1)
            return true
        }
        if key == "j" || key == "k" {
            if mode != .guided && mode != .original { select(.summary) }
            move(key == "j" ? 1 : -1)
            return true
        }
        if key == "\r", mode == .summary || mode == .guided { toggle(position); return true }
        return false
    }

    private func move(_ delta: Int) {
        let next = min(max(0, position + delta), index.chapters.count - 1)
        withAnimation(motion) {
            cursor = next
            proof = nil
            full = false
            expanded = nil
            if mode == .guided { reader.visit(item, chapter: next) }
            else { proxy?.scrollTo("chapter-\(next)") }
        }
    }

    private func toggle(_ id: Int) {
        withAnimation(motion) {
            cursor = id
            proof = nil
            full = false
            expanded = expanded == id ? nil : id
            if expanded != nil { reader.visit(item, chapter: id) }
        }
    }

    private func reveal(_ line: Int) {
        guard let chapter = index.chapter(at: line) else { return }
        reader.visit(item, chapter: chapter.id)
        withAnimation(motion) {
            proof = line
            if mode == .summary { expanded = nil; cursor = chapter.id }
            proxy?.scrollTo("proof-\(line)")
        }
    }

    private func section(_ title: String, note: String = "") -> some View {
        HStack {
            Text(title).font(metrics.font(17, weight: .semibold))
            Spacer(minLength: 4)
            Text(note).font(metrics.font(12, weight: .medium)).foregroundStyle(RadarGlass.tertiary)
        }
    }

    private var summary: some View {
        let points = index.points(guide.points)
        let status = reader.preparing.contains(key) ? "Lendo em privado…" : guide.points.isEmpty ? "Da mensagem" : "Sua IA · com fontes"
        return VStack(alignment: .leading, spacing: 0) {
            let facts = index.extract.metrics
            if !facts.isEmpty {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 18) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("O essencial").font(metrics.font(17, weight: .semibold))
                            Text(status).font(metrics.font(12)).foregroundStyle(RadarGlass.tertiary)
                                .frame(minWidth: 98 * metrics.text, alignment: .leading)
                        }.fixedSize()
                        Rectangle().fill(RadarGlass.hairline).frame(width: 1, height: 28)
                        TickerMetricHighlights(facts: facts, compact: true).fixedSize()
                    }
                    VStack(alignment: .leading, spacing: 5) {
                        section("O essencial", note: status)
                        TickerMetricHighlights(facts: facts, compact: true)
                    }
                }.padding(.bottom, 4)
            } else { section("O essencial", note: status) }
            ForEach(points, id: \.line) { point in
                let line = point.line
                let text = point.text
                Button { reveal(line) } label: {
                    HStack(alignment: .center, spacing: 10) {
                        Image(systemName: line == index.risk ? "exclamationmark.triangle" : "text.quote")
                            .foregroundStyle(line == index.risk ? RadarGlass.amber : RadarGlass.metric)
                            .frame(width: 18)
                        Text(TickerReadingIndex.plain(text))
                            .lineLimit(2).minimumScaleFactor(0.94)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentTransition(.opacity).animation(motion, value: text)
                        Image(systemName: "arrow.down.right").font(metrics.font(11)).foregroundStyle(RadarGlass.tertiary)
                    }
                    .font(metrics.font(15, weight: .medium))
                    .frame(minHeight: max(roomy ? 42 : 31, 30 * metrics.text))
                    .padding(.horizontal, 8)
                    .background(.white.opacity(proof == line || hover == line ? 0.09 : 0), in: RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.card)))
                    .contentShape(Rectangle())
                }
                .onHover { hover = $0 ? line : nil }
                .accessibilityHint("Ver origem, linha \(line + 1)")
                if let chapter = index.chapter(at: line), chapter.technical, expanded != chapter.id, proof == nil {
                    if index.chapters.count == 1 {
                        impact(index.explanation(chapter, ai: guide.summaries[chapter.id]).why)
                            .padding(.vertical, 8)
                    }
                    TickerReadingPassage(markdown: index.sample(chapter, focus: line, limit: roomy ? 5 : 3))
                        .padding(.vertical, 6)
                }
            }
            section("Capítulos", note: "\(progress.seen.count) de \(index.chapters.count) vistos")
                .padding(.vertical, roomy ? 12 : 4)
            let table = index.chapters.first { $0.kind == "tabela" }
            ForEach(index.chapters) { chapter in
                chapterRow(chapter, summary: index.preview(chapter, ai: guide.summaries[chapter.id], excluding: points)).id("chapter-\(chapter.id)")
                if let proof, chapter.lines.contains(proof) {
                    passage(proof, chapter: chapter)
                        .id("proof-\(proof)")
                        .onAppear { withAnimation(motion) { proxy?.scrollTo("proof-\(proof)") } }
                } else if expanded == chapter.id { contents(chapter) }
                else if roomy, metrics.text <= 1.1, chapter.id == table?.id, expanded == nil, proof == nil {
                    TickerReadingPassage(markdown: index.sample(chapter, focus: guide.summaries[chapter.id]?.line, limit: 1))
                        .padding(.vertical, 4)
                }
            }
        }
    }

    private func explanation(_ chapter: TickerReadingIndex.Chapter) -> String {
        index.preview(chapter, ai: guide.summaries[chapter.id])
    }

    private func chapterRow(_ chapter: TickerReadingIndex.Chapter, summary: String) -> some View {
        let seen = progress.seen.contains(chapter.fingerprint)
        let selected = position == chapter.id
        return Button { toggle(chapter.id) } label: {
            HStack(spacing: 10) {
                Group {
                    if seen { Image(systemName: "checkmark") }
                    else { Text(String(format: "%02d", chapter.id + 1)) }
                }
                .font(metrics.font(12, weight: .semibold, design: .monospaced))
                .frame(width: 24)
                .foregroundStyle(seen ? RadarGlass.metric : selected ? RadarGlass.amber : RadarGlass.tertiary)
                Text(chapter.title).font(metrics.font(14, weight: .semibold))
                    .lineLimit(1).layoutPriority(1)
                if progress.changed.contains(chapter.fingerprint) {
                    Text("Novo").foregroundStyle(RadarGlass.amber)
                }
                Text(summary).font(metrics.font(14)).foregroundStyle(RadarGlass.secondary)
                    .lineLimit(roomy && metrics.text <= 1.1 ? 2 : 1).contentTransition(.opacity).animation(motion, value: summary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(chapter.hint).foregroundStyle(RadarGlass.tertiary).fixedSize()
                Image(systemName: "chevron.right").rotationEffect(.degrees(expanded == chapter.id ? 90 : 0))
            }
            .font(metrics.font(12, weight: .medium))
            .frame(minHeight: max(roomy && metrics.text <= 1.1 ? 38 : 30, metrics.controlHeight(27)))
            .padding(.horizontal, 8)
            .background(.white.opacity(selected ? 0.08 : 0), in: RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.card)))
            .contentShape(Rectangle())
        }
        .miniBoxTooltip("\(summary.isEmpty ? chapter.title : summary)  ·  Enter para abrir  ·  J e K para navegar", side: .bottom)
    }

    @ViewBuilder private func contents(_ chapter: TickerReadingIndex.Chapter) -> some View {
        TickerReadingPassage(markdown: index.markdown(chapter, full: full))
            .padding(.horizontal, 8)
        if chapter.compactCode != nil {
            Button(full ? "Só destaques" : "Ver tudo") { withAnimation(motion) { full.toggle() } }
                .font(metrics.font(14, weight: .semibold)).foregroundStyle(RadarGlass.metric).frame(minHeight: 32)
        }
    }

    private func impact(_ reason: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Por que importa", systemImage: "lightbulb")
                .font(metrics.font(15, weight: .semibold)).foregroundStyle(RadarGlass.amber)
            Text(reason).font(metrics.font(15)).lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(roomy ? 16 : 12).background(RadarGlass.amber.opacity(0.09), in: RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.card)))
    }

    private var guided: some View {
        let chapter = index.chapters[position]
        let count = index.chapters.count
        let point = guide.summaries[position]
        let summary = index.explanation(chapter, ai: point)
        let sample = index.sample(chapter, focus: point?.line, limit: roomy ? 3 : 2)
        return VStack(alignment: .leading, spacing: metrics.space(roomy ? 20 : 12)) {
            HStack(spacing: 12) {
                stepButton(-1)
                Text("\(position + 1) de \(count)").monospacedDigit().font(metrics.font(14, weight: .semibold))
                HStack(spacing: 4) {
                    ForEach(max(0, position - 5)..<min(count, position + 6), id: \.self) { i in
                        Capsule().fill(i == position ? RadarGlass.metric : RadarGlass.hairline)
                            .frame(width: i == position ? 18 : 6, height: 6)
                    }
                }
                stepButton(1)
            }
            VStack(alignment: .leading, spacing: 10) {
                Text(chapter.title).font(metrics.font(22, weight: .semibold))
                Text(summary.body).font(metrics.font(15)).lineSpacing(4)
                    .fixedSize(horizontal: false, vertical: true)
                    .contentTransition(.opacity).animation(motion, value: summary.body)
            }
            impact(summary.why)
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Na mensagem").font(metrics.font(15, weight: .semibold))
                    Spacer()
                    Button { toggle(chapter.id) } label: {
                        Label(expanded == position ? "Recolher" : "Ver capítulo", systemImage: "text.quote")
                            .font(metrics.font(14, weight: .medium)).foregroundStyle(RadarGlass.metric).frame(minHeight: 32)
                    }
                }
                if expanded == position { contents(chapter) }
                else if !sample.isEmpty { TickerReadingPassage(markdown: sample) }
                else if let line = point?.line ?? chapter.highlights.first {
                    Text(index.excerpt(line)).font(metrics.font(15)).foregroundStyle(RadarGlass.secondary)
                        .lineLimit(3).textSelection(.enabled)
                }
            }
            if position + 1 < count {
                let next = index.chapters[position + 1]
                Button { move(1) } label: {
                    HStack(spacing: 14) {
                        VStack(alignment: .leading, spacing: 5) {
                            Text("A seguir · \(next.title)").font(metrics.font(15, weight: .semibold)).foregroundStyle(RadarGlass.metric)
                            Text(explanation(next)).font(metrics.font(15)).lineLimit(2).foregroundStyle(RadarGlass.secondary)
                        }
                        Spacer()
                        Image(systemName: "arrow.right")
                    }
                    .padding(roomy ? 16 : 12).background(RadarGlass.smoke, in: RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.card)))
                }
                .miniBoxTooltip("Avançar · → ou espaço", side: .bottom)
            }
        }
    }

    private func stepButton(_ direction: Int) -> some View {
        Button { move(direction) } label: {
            Image(systemName: direction == 1 ? "arrow.right" : "arrow.left")
                .frame(width: 36, height: 36).background(RadarGlass.smoke, in: Circle())
        }
        .disabled(!index.chapters.indices.contains(position + direction))
        .miniBoxIconLabel(name: direction == 1 ? "Avançar" : "Voltar", shortcut: direction == 1 ? "→ ou Espaço" : "←", side: .bottom)
    }

    @ViewBuilder private var decision: some View {
        let paths = TickerPathReader.shared
        let path = paths.path(for: item)
        section("O que cada opção muda", note: path.isFromSender ? "Da mensagem" : "Sua IA")
        if let risk = index.risk {
            Button { reveal(risk) } label: {
                Label(index.sentence(risk), systemImage: "exclamationmark.triangle")
                    .foregroundStyle(RadarGlass.amber).font(metrics.font(14)).frame(minHeight: 32)
            }
        }
        if path.isFromSender, TickerPathReader.ownDiagram(item) != nil {
            TickerDiagram(source: path.source, accent: RadarGlass.amber)
        } else {
            let diagram = MiniBoxDiagram(mermaid: path.source)
            VStack(alignment: .leading, spacing: roomy ? 16 : 10) {
                ForEach(item.interaction?.actions ?? []) { action in
                    let effect = consequence(action.label, diagram: diagram)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(action.label).font(metrics.font(17, weight: .semibold)).foregroundStyle(RadarGlass.metric)
                        Text(effect).font(metrics.font(15)).foregroundStyle(RadarGlass.secondary)
                            .lineLimit(2, reservesSpace: true)
                            .contentTransition(.opacity).animation(motion, value: effect)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16).padding(.vertical, roomy ? 16 : 9)
                    .background(RadarGlass.smoke, in: RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.card)))
                }
            }
            .task(id: key) { await paths.draw(item) }
        }
    }

    private func consequence(_ label: String, diagram: MiniBoxDiagram?) -> String {
        if let diagram, let edge = diagram.edges.first(where: { $0.label.localizedCaseInsensitiveCompare(label) == .orderedSame }) {
            var id = edge.to, steps = [String]()
            while let node = diagram.nodes.first(where: { $0.id == id }), steps.count < 3 {
                steps.append(node.label)
                guard let next = diagram.edges.first(where: { $0.from == id }) else { break }
                id = next.to
            }
            if !steps.isEmpty { return steps.joined(separator: " → ") }
        }
        let prefix = label.lowercased()
        if let line = index.lines.indices.first(where: { line in
            let text = index.lines[line].trimmingCharacters(in: CharacterSet(charactersIn: " -*\t")).lowercased()
            return text.hasPrefix(prefix + " ") || text.hasPrefix(prefix + ":")
        }) { return index.excerpt(line) }
        return "A mensagem não explica o efeito dessa opção."
    }

    @ViewBuilder private var question: some View {
        section("Pergunte à sua IA", note: "Só nesta mensagem")
        if desktop { TickerPrivateQuestion(controller: controller, item: item) }
        if let words = guide.lastQuestion {
            Text(words).font(metrics.font(18, weight: .semibold))
            if let answer = guide.answers[words], let source = index.chapter(at: answer.line) {
                Text(TickerReadingIndex.plain(answer.text)).font(metrics.font(17)).lineSpacing(4).textSelection(.enabled)
                Button { reveal(answer.line) } label: {
                    Label("\(source.title) · linha \(answer.line + 1)", systemImage: "text.quote")
                        .font(metrics.font(13, weight: .semibold)).foregroundStyle(RadarGlass.metric).frame(minHeight: 32)
                }
                if proof == nil {
                    TickerReadingPassage(markdown: index.passage(answer.line, in: source))
                        .padding(12).background(RadarGlass.smoke, in: RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.card)))
                }
            } else if reader.asking.contains(key) {
                Text("Procurando o trecho…").foregroundStyle(RadarGlass.tertiary)
            } else {
                Text("Sem resposta com fonte.").foregroundStyle(RadarGlass.tertiary)
            }
        }
        TickerCardActionFlowLayout(spacing: 8, lineSpacing: 6) {
            ForEach(["O que mudou?", "Qual é o risco?", "Qual o próximo passo?"], id: \.self) { question in
                Button { reader.ask(question, about: item) } label: {
                    Text(question).font(metrics.font(13, weight: .medium))
                        .padding(.horizontal, 12).frame(minHeight: 34).background(RadarGlass.smoke, in: Capsule())
                }
            }
        }
        .disabled(reader.asking.contains(key))
        if roomy, index.chapters.count > 1, proof == nil {
            let answer = guide.lastQuestion.flatMap { guide.answers[$0] }
            let related = index.points(guide.points).filter { $0.line != answer?.line }
            if !related.isEmpty {
                section("Na mesma mensagem")
                ForEach(related, id: \.line) { point in
                    Button { reveal(point.line) } label: {
                        HStack {
                            Text(point.text).font(metrics.font(15)).multilineTextAlignment(.leading).lineLimit(2)
                            Spacer()
                            Image(systemName: "text.quote").foregroundStyle(RadarGlass.metric)
                        }
                        .padding(12).background(RadarGlass.smoke, in: RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.card)))
                    }
                }
            }
        }
    }

    private func passage(_ line: Int, chapter: TickerReadingIndex.Chapter) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("\(chapter.title) · linha \(line + 1)").font(metrics.font(13, weight: .semibold))
                Spacer()
                Button { withAnimation(motion) { proof = nil; proxy?.scrollTo("reader-modes", anchor: .top) } } label: {
                    Image(systemName: "xmark").frame(width: 30, height: 30)
                }.miniBoxIconLabel(name: "Fechar trecho")
            }
            TickerReadingPassage(markdown: index.passage(line, in: chapter))
        }
        .padding(12).background(RadarGlass.amber.opacity(0.12), in: RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.card)))
        .overlay(RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.card)).strokeBorder(RadarGlass.amber.opacity(0.48)))
    }
}

/// This field replaces the dock's composer. Its contents are never a decision
/// note, never routed to a sender, and never use the general chat model picker.
struct TickerPrivateQuestion: View {
    @Environment(\.miniboxScale) private var metrics
    let controller: TickerHUDController
    let item: TickerItem
    @State private var words = ""
    @FocusState private var focused: Bool

    var body: some View {
        let reader = controller.reader
        let voice = controller.decisionVoice
        let busy = reader.asking.contains(TickerReader.key(item))
        let listening = voice.state.isListening
        HStack(spacing: 8) {
            Image(systemName: "lock.fill").foregroundStyle(RadarGlass.metric)
            TextField("", text: listening ? .constant(voice.liveTranscript) : $words, axis: .vertical)
                .textFieldStyle(.plain).lineLimit(1...4)
                .overlay(alignment: .leading) {
                    if words.isEmpty && !listening {
                        Text("Pergunte em privado…").foregroundStyle(RadarGlass.tertiary).allowsHitTesting(false)
                    }
                }
                .focused($focused).onSubmit(submit)
                .accessibilityLabel("Pergunte em privado")
            Button {
                voice.onTranscript = { [item] text, final in
                    if final { reader.ask(text, about: item) }
                }
                voice.toggleListening()
            } label: {
                Image(systemName: listening ? "stop.fill" : "mic.fill").frame(width: 34, height: 34)
            }.miniBoxIconLabel(name: listening ? "Parar de ditar" : "Falar em privado")
            Button(action: submit) {
                Image(systemName: "arrow.up").frame(width: 34, height: 34)
                    .foregroundStyle(MiniBoxTheme.Obsidian.darkInk).background(RadarGlass.metric, in: Circle())
            }.miniBoxIconLabel(name: "Perguntar", shortcut: "Enter").disabled(listening || words.isEmpty)
        }
        .disabled(busy)
        .buttonStyle(.plain).font(metrics.font(14))
        .padding(6).padding(.leading, 8)
        .background(RadarGlass.smoke, in: Capsule(style: .continuous))
        .overlay(Capsule(style: .continuous).strokeBorder(RadarGlass.hairline))
        .onAppear { focused = true }
        .onDisappear { if voice.state.isListening { voice.stopListening(commitFinal: false) } }
    }

    private func submit() {
        if controller.reader.ask(words, about: item) != nil { words = "" }
    }
}

/// Long standalone logs wrap inside the reading column. The shared Markdown
/// renderer still handles mixed documents, including horizontally scrolling tables.
struct TickerReadingPassage: View {
    @Environment(\.miniboxScale) private var metrics
    let markdown: String
    var body: some View {
        let blocks = MiniBoxMarkdownParser.parse(markdown)
        if blocks.count == 1, case let .code(_, code) = blocks.first {
            Text(verbatim: code)
                .font(metrics.font(13, design: .monospaced)).foregroundStyle(RadarGlass.secondary)
                .lineSpacing(3).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled).padding(12)
                .background(.white.opacity(0.055), in: RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.card)))
        } else {
            MiniBoxMarkdownView(markdown: markdown, accent: RadarGlass.amber, isGlass: true)
        }
    }
}

import AppKit
import Foundation
import MiniBoxCore
import SwiftUI

// MARK: - Declarative Dynamic Widget Card View

/// The evidence of one message: facts, code, diagrams and the fields the user fills in. The dock below sends the answer.
@MainActor
struct TickerDynamicCardView: View {
    enum Section { case all, evidenceOnly, inputsOnly }

    @Environment(\.miniboxScale) private var metrics
    let item: TickerItem
    let style: TickerVisualStyle
    let store: TickerStore
    var section: Section = .all
    var suppressDetachedLens: FluidLensKind? = nil
    /// Blocks found in the original text. They are read-only.
    var inferredBlocks: [TickerAILayerEngine.Block]?
    private let accent = Color.mint
    @Bindable private var draft: TickerDecisionSession.Draft
    @State private var copiedBlockIDs: Set<String> = []
    @FocusState private var focused: TickerDecisionSession.Draft.Field?

    init(
        item: TickerItem,
        style: TickerVisualStyle,
        store: TickerStore,
        section: Section = .all,
        suppressDetachedLens: FluidLensKind? = nil,
        inferredBlocks: [TickerAILayerEngine.Block]? = nil
    ) {
        draft = store.decisions.draft(for: item)
        self.item = item
        self.style = style
        self.store = store
        self.section = section
        self.suppressDetachedLens = suppressDetachedLens
        self.inferredBlocks = inferredBlocks
    }

    var body: some View {
        if let inferredBlocks {
            ForEach(inferredBlocks.indices, id: \.self) { index in
                switch inferredBlocks[index] {
                case .code(let language, let text):
                    codeDiffBlock(id: "code-\(index)", title: language == "diff" ? "Alterações" : "Código", language: language, snippet: text)
                case .flowchart(let source):
                    TickerVisualEvidence(visual: .init(diagramMermaid: source), style: style, accent: accent)
                case .table(let rows):
                    markdownTable(rows)
                }
            }
        } else {
            let blocks = item.interaction?.blocks ?? []
            let isOpen = item.hasPendingInteraction && item.streamID == nil
            let showVisual = section != .inputsOnly && item.visual != nil
            let visibleBlocks: [TickerWidgetBlock] = {
                let raw: [TickerWidgetBlock] = switch section {
                case .all: blocks.filter { !$0.isInput } + blocks.filter(\.isInput)
                case .evidenceOnly: blocks.filter { !$0.isInput }
                case .inputsOnly: blocks.filter(\.isInput)
                }
                guard suppressDetachedLens == .codeDiff else { return raw }
                return raw.filter { block in
                    if case .codeDiff = block { return false }
                    return true
                }
            }()
            if showVisual || !visibleBlocks.isEmpty {
                VStack(alignment: .leading, spacing: metrics.space(12)) {
                    if showVisual, let visual = item.visual {
                        TickerVisualEvidence(visual: visual, style: style, accent: accent, suppressKind: suppressDetachedLens)
                    }
                    ForEach(visibleBlocks) { block in
                        widgetBlockView(block, isInteractive: isOpen, accent: accent)
                    }
                }
                .disabled(draft.isSuperseded && isOpen)
                .modifier(TickerDraftFocus(draft: draft, focused: $focused, owns: { $0 != .note }))
            }
        }
    }

    // MARK: - 7 Declarative Widget Blocks

    @ViewBuilder
    private func widgetBlockView(_ block: TickerWidgetBlock, isInteractive: Bool, accent: Color) -> some View {
        switch block {
        case .callout(_, let tone, let title, let body):
            calloutBlock(tone: tone, title: title, body: body)

        case .keyValue(_, let title, let rows):
            keyValueBlock(title: title, rows: rows, accent: accent)

        case .codeDiff(let id, let title, let language, let snippet):
            codeDiffBlock(id: id, title: title, language: language, snippet: snippet)

        case .progress(_, let label, let value, let detail):
            progressBlock(label: label, value: value, detail: detail)

        case .checklist(let id, let title, let items):
            checklistBlock(id: id, title: title, items: items, isInteractive: isInteractive)

        case .choiceGroup(let id, let title, let options, let multiSelect):
            choiceGroupBlock(
                id: id,
                title: title,
                options: options,
                multiSelect: multiSelect,
                isInteractive: isInteractive,
                accent: accent
            )

        case .textInput(let id, let label, let placeholder, let multiline, _):
            textInputBlock(
                id: id,
                label: label,
                placeholder: placeholder,
                multiline: multiline,
                isInteractive: isInteractive
            )
        }
    }

    private func calloutBlock(tone: TickerCalloutTone, title: String?, body: String) -> some View {
        let shape = RoundedRectangle(cornerRadius: metrics.corner(10), style: .continuous)
        return HStack(alignment: .top, spacing: metrics.space(10)) {
            RoundedRectangle(cornerRadius: metrics.corner(2), style: .continuous)
                .fill(tone.color)
                .frame(width: 3.5)

            Image(systemName: tone.symbolName)
                .font(.system(size: metrics.icon(12.5), weight: .semibold))
                .foregroundStyle(tone.color)
                .padding(.top, metrics.space(1.5))

            VStack(alignment: .leading, spacing: metrics.space(3.5)) {
                if let title, !title.isEmpty {
                    Text(title)
                        .font(metrics.font(12.5, weight: .semibold))
                        .foregroundStyle(style.primaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                TickerEditorialText.markdown(body)
                    .font(metrics.font(12.5))
                    .foregroundStyle(style.primaryText.opacity(0.88))
                    .lineSpacing(4)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, metrics.space(12))
        .padding(.vertical, metrics.space(10))
        .background(shape.fill(tone.color.opacity(0.085)))
    }

    private func markdownTable(_ rows: [[String]]) -> some View {
        VStack(alignment: .leading, spacing: metrics.space(8)) {
            HStack {
                Label("Tabela", systemImage: "tablecells").fontWeight(.semibold)
                Spacer()
                Button {
                    let tsv = rows.map { $0.joined(separator: "\t") }.joined(separator: "\n")
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(tsv, forType: .string)
                } label: { Label("Copiar", systemImage: "doc.on.doc") }
            }
            ScrollView(.horizontal) {
                Grid(alignment: .leading, horizontalSpacing: metrics.space(20), verticalSpacing: metrics.space(7)) {
                    ForEach(rows.indices, id: \.self) { row in
                        GridRow {
                            ForEach(rows[row].indices, id: \.self) { column in
                                Text(verbatim: rows[row][column]).fontWeight(row == 0 ? .bold : .regular)
                                    .foregroundStyle(row == 0 ? style.secondaryText : style.primaryText)
                            }
                        }
                    }
                }.textSelection(.enabled)
            }
        }
        .font(metrics.font(.caption)).padding(metrics.space(10))
        .background(style.surface, in: RoundedRectangle(cornerRadius: metrics.corner(9)))
    }

    private func keyValueBlock(title: String?, rows: [TickerKeyValueRow], accent: Color) -> some View {
        let shape = RoundedRectangle(cornerRadius: metrics.corner(9), style: .continuous)
        return VStack(alignment: .leading, spacing: metrics.space(7)) {
            HStack {
                Text(title ?? "Evidências")
                    .font(metrics.font(.caption).weight(.semibold))
                    .foregroundStyle(style.secondaryText)
                Spacer()
                Button {
                    let tsv = rows.map { row in
                        [row.label, row.value, row.badge ?? ""].map {
                            $0.replacingOccurrences(of: #"[\t\r\n]+"#, with: " ", options: .regularExpression)
                        }.joined(separator: "\t")
                    }.joined(separator: "\n")
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(tsv, forType: .string)
                } label: {
                    Label("Copiar", systemImage: "doc.on.doc").font(metrics.font(.caption))
                }.help("Copiar tabela para uma planilha")
            }

            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(rows.enumerated()), id: \.offset) { idx, row in
                    HStack(alignment: .firstTextBaseline, spacing: metrics.space(8)) {
                        keyValueLabel(row.label)
                            .frame(width: min(125, metrics.space(92)), alignment: .leading)
                        keyValueValue(row, accent: accent)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(.vertical, metrics.space(5))

                    if idx < rows.count - 1 {
                        Rectangle()
                            .fill(Color.white.opacity(0.065))
                            .frame(height: 0.65)
                    }
                }
            }
        }
        .padding(.horizontal, metrics.space(11))
        .padding(.vertical, metrics.space(9))
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(shape.fill(style.surface))
    }

    private func keyValueLabel(_ label: String) -> some View {
        Text(label)
            .font(metrics.font(10.5, weight: .medium))
            .foregroundStyle(style.secondaryText)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func keyValueValue(_ row: TickerKeyValueRow, accent: Color) -> some View {
        HStack(spacing: metrics.space(6)) {
            Text(row.value)
                .font(metrics.font(11.5, weight: .semibold, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(style.primaryText)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)

            if let badge = row.badge, !badge.isEmpty {
                Text(badge)
                    .font(metrics.font(9, weight: .bold, design: .monospaced))
                    .foregroundStyle(accent)
                    .padding(.horizontal, metrics.space(6))
                    .padding(.vertical, metrics.space(1.5))
                    .background(Capsule().fill(accent.opacity(0.14)))
            }
        }
    }

    private func codeDiffBlock(id: String, title: String?, language: String?, snippet: String) -> some View {
        let shape = RoundedRectangle(cornerRadius: metrics.corner(9), style: .continuous)
        let lines = snippet.components(separatedBy: "\n")
        let diffCounts = TickerAILayerEngine.diffLineCounts(in: snippet)
        let isCopied = copiedBlockIDs.contains(id)

        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: metrics.space(6)) {
                Image(systemName: "chevron.left.forwardslash.chevron.right")
                    .font(.system(size: metrics.icon(9.5), weight: .semibold))
                    .foregroundStyle(Color(white: 0.62))

                Text(title ?? "Diff / Code")
                    .font(metrics.font(10.5, weight: .semibold))
                    .foregroundStyle(Color(white: 0.90))
                    .fixedSize(horizontal: false, vertical: true)

                if let language, !language.isEmpty {
                    Text(language)
                        .font(metrics.font(9, weight: .medium, design: .monospaced))
                        .foregroundStyle(Color(white: 0.66))
                        .padding(.horizontal, metrics.space(5.5))
                        .padding(.vertical, metrics.space(1.5))
                        .background(Capsule().fill(Color.white.opacity(0.08)))
                }

                if diffCounts.added > 0 || diffCounts.removed > 0 {
                    HStack(spacing: metrics.space(4)) {
                        if diffCounts.added > 0 {
                            Text("+\(diffCounts.added)")
                                .foregroundStyle(Color(red: 0.45, green: 0.92, blue: 0.65))
                        }
                        if diffCounts.removed > 0 {
                            Text("-\(diffCounts.removed)")
                                .foregroundStyle(Color(red: 0.98, green: 0.56, blue: 0.52))
                        }
                    }
                    .font(metrics.font(9.5, weight: .bold, design: .monospaced))
                    .monospacedDigit()
                    .padding(.horizontal, metrics.space(6))
                    .padding(.vertical, metrics.space(1.5))
                    .background(Capsule().fill(Color.white.opacity(0.06)))
                }

                Spacer(minLength: 6)

                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(snippet, forType: .string)
                    copiedBlockIDs.insert(id)
                    ToastHUD.shared.show(
                        title: "Snippet Copiado",
                        subtitle: title ?? "Code Diff",
                        symbolName: "doc.on.clipboard.fill",
                        accent: MiniBoxTheme.signalGreen
                    )
                    Task { @MainActor in
                        try? await Task.sleep(for: .seconds(1.5))
                        copiedBlockIDs.remove(id)
                    }
                } label: {
                    HStack(spacing: metrics.space(4)) {
                        Image(systemName: isCopied ? "checkmark" : "doc.on.doc")
                            .font(.system(size: metrics.icon(9), weight: .semibold))
                        Text(isCopied ? "Copiado" : "Copiar")
                            .font(metrics.font(10, weight: .medium))
                    }
                    .foregroundStyle(isCopied ? MiniBoxTheme.signalGreen : Color(white: 0.78))
                    .padding(.horizontal, metrics.space(7.5))
                    .padding(.vertical, metrics.space(2.5))
                    .background(Capsule().fill(Color.white.opacity(0.08)))
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, metrics.space(10))
            .padding(.vertical, metrics.space(7))
            .background(Color.white.opacity(0.045))

            Rectangle()
                .fill(Color.white.opacity(0.08))
                .frame(height: 0.75)

            ScrollView(.horizontal, showsIndicators: true) {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                        diffLineView(line, lineNumber: index + 1)
                    }
                }
                .padding(.vertical, metrics.space(6))
                .frame(minWidth: 260, alignment: .leading)
            }
            .defaultScrollAnchor(.topLeading)
        }
        .background(shape.fill(Color(red: 0.065, green: 0.072, blue: 0.092)))
        .clipShape(shape)
    }

    private func diffLineView(_ line: String, lineNumber: Int) -> some View {
        let isAdded = line.hasPrefix("+") && !line.hasPrefix("+++")
        let isRemoved = line.hasPrefix("-") && !line.hasPrefix("---")
        let isHunk = line.hasPrefix("@@")

        let fgColor: Color = {
            if isAdded { return Color(red: 0.48, green: 0.94, blue: 0.68) }
            if isRemoved { return Color(red: 0.99, green: 0.58, blue: 0.54) }
            if isHunk { return Color(red: 0.58, green: 0.80, blue: 0.99) }
            return Color(white: 0.85)
        }()

        let bgColor: Color = {
            if isAdded { return Color(red: 0.16, green: 0.78, blue: 0.48).opacity(0.15) }
            if isRemoved { return Color(red: 0.94, green: 0.30, blue: 0.25).opacity(0.16) }
            if isHunk { return Color(red: 0.24, green: 0.62, blue: 0.88).opacity(0.13) }
            return Color.clear
        }()

        let gutterColor: Color = {
            if isAdded { return Color(red: 0.45, green: 0.92, blue: 0.65).opacity(0.65) }
            if isRemoved { return Color(red: 0.98, green: 0.56, blue: 0.52).opacity(0.65) }
            return Color.white.opacity(0.28)
        }()

        return HStack(spacing: metrics.space(8)) {
            Text("\(lineNumber)")
                .font(metrics.font(9.5, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(gutterColor)
                .frame(minWidth: metrics.space(22), alignment: .trailing)

            Text(verbatim: line.isEmpty ? " " : line)
                .font(metrics.font(10.8, weight: (isAdded || isRemoved) ? .medium : .regular, design: .monospaced))
                .foregroundStyle(fgColor)
                .fixedSize(horizontal: true, vertical: false)
                .textSelection(.enabled)
        }
        .padding(.horizontal, metrics.space(9))
        .padding(.vertical, metrics.space(1.5))
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(bgColor)
    }

    private func progressBlock(label: String, value: Double, detail: String?) -> some View {
        let safeValue = value.isFinite ? min(1.0, max(0.0, value)) : 0.0
        let pct = Int((safeValue * 100.0).rounded())
        let shape = RoundedRectangle(cornerRadius: metrics.corner(9), style: .continuous)

        return VStack(alignment: .leading, spacing: metrics.space(6)) {
            HStack(alignment: .firstTextBaseline, spacing: metrics.space(8)) {
                Text(label)
                    .font(metrics.font(11.5, weight: .semibold))
                    .foregroundStyle(style.primaryText)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 6)
                Text("\(pct)%")
                    .font(metrics.font(11.5, weight: .bold, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(safeValue >= 1.0 ? MiniBoxTheme.signalGreen : TickerTheme.accent)
            }

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(style.hairline.opacity(0.9))
                    Capsule()
                        .fill(
                            LinearGradient(
                                colors: safeValue >= 1.0
                                    ? [MiniBoxTheme.signalGreen, MiniBoxTheme.signalGreen.opacity(0.8)]
                                    : [TickerTheme.accent, TickerTheme.accentDeep],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .frame(width: max(4, geo.size.width * safeValue))
                        .animation(.easeInOut(duration: 0.35), value: safeValue)
                }
            }
            .frame(height: 7)

            if let detail, !detail.isEmpty {
                Text(detail)
                    .font(metrics.font(10.5))
                    .foregroundStyle(style.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, metrics.space(11))
        .padding(.vertical, metrics.space(9))
        .background(shape.fill(style.surface))
    }

    private func checklistBlock(
        id: String,
        title: String?,
        items: [TickerChecklistItem],
        isInteractive: Bool
    ) -> some View {
        let shape = RoundedRectangle(cornerRadius: metrics.corner(9), style: .continuous)
        let selectedSet = draft.checkedIDs[id] ?? Set(items.filter(\.checked).map(\.id))
        let allChecked = !items.isEmpty && selectedSet.count == items.count
        let headerTitle = (title?.isEmpty == false ? title! : "Checklist").uppercased()
        let completionLabel = "\(selectedSet.count)/\(items.count) marcados"
        let pillForeground: Color = allChecked ? MiniBoxTheme.signalGreen : style.secondaryText
        let pillFill: Color = allChecked ? MiniBoxTheme.signalGreen.opacity(0.14) : Color.white.opacity(0.06)

        return VStack(alignment: .leading, spacing: metrics.space(8)) {
            HStack(spacing: metrics.space(6)) {
                Text(headerTitle)
                    .font(metrics.font(9, weight: .bold, design: .monospaced))
                    .tracking(0.55)
                    .foregroundStyle(style.tertiaryText)
                Spacer()
                Text(completionLabel)
                    .font(metrics.font(9.5, weight: .semibold, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(pillForeground)
                    .padding(.horizontal, metrics.space(7))
                    .padding(.vertical, metrics.space(2))
                    .background(Capsule().fill(pillFill))
            }

            VStack(alignment: .leading, spacing: metrics.space(5)) {
                ForEach(items) { chk in
                    let isChecked = selectedSet.contains(chk.id)
                    let rowShape = RoundedRectangle(cornerRadius: metrics.corner(7.5), style: .continuous)
                    Button {
                        guard isInteractive else { return }
                        var updated = draft.checkedIDs[id] ?? Set(items.filter(\.checked).map(\.id))
                        if updated.contains(chk.id) {
                            updated.remove(chk.id)
                        } else {
                            updated.insert(chk.id)
                        }
                        draft.checkedIDs[id] = updated
                    } label: {
                        HStack(alignment: .top, spacing: metrics.space(8.5)) {
                            Image(systemName: isChecked ? "checkmark.square.fill" : "square")
                                .font(.system(size: metrics.icon(13.5), weight: .semibold))
                                .foregroundStyle(isChecked ? MiniBoxTheme.signalGreen : style.secondaryText)
                                .padding(.top, metrics.space(0.5))

                            Text(chk.label)
                                .font(metrics.font(12, weight: isChecked ? .medium : .regular))
                                .foregroundStyle(isChecked ? style.secondaryText : style.primaryText)
                                .strikethrough(isChecked, color: style.tertiaryText)
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(.horizontal, metrics.space(8.5))
                        .padding(.vertical, metrics.space(6))
                        .background(rowShape.fill(isChecked ? MiniBoxTheme.signalGreen.opacity(0.065) : .clear))
                        .contentShape(rowShape)
                    }
                    .buttonStyle(.plain)
                    .disabled(!isInteractive)
                }
            }
        }
        .padding(.horizontal, metrics.space(11))
        .padding(.vertical, metrics.space(9))
        .background(shape.fill(style.surface))
    }

    private func choiceGroupBlock(
        id: String,
        title: String?,
        options: [TickerChoiceOption],
        multiSelect: Bool,
        isInteractive: Bool,
        accent: Color
    ) -> some View {
        let shape = RoundedRectangle(cornerRadius: metrics.corner(9), style: .continuous)
        let current = draft.selectedChoices[id] ?? []

        return VStack(alignment: .leading, spacing: metrics.space(8)) {
            HStack(spacing: metrics.space(6)) {
                if let title, !title.isEmpty {
                    Text(title.uppercased())
                        .font(metrics.font(9, weight: .bold, design: .monospaced))
                        .tracking(0.55)
                        .foregroundStyle(style.tertiaryText)
                }
                Spacer()
                if !current.isEmpty {
                    Text(current.count == 1 ? "1 selecionada" : "\(current.count) selecionadas")
                        .font(metrics.font(9, weight: .semibold, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(accent)
                        .padding(.horizontal, metrics.space(6.5))
                        .padding(.vertical, metrics.space(1.5))
                        .background(Capsule().fill(accent.opacity(0.14)))
                }
                Text(multiSelect ? "Múltipla escolha" : "Escolha única")
                    .font(metrics.font(9.5, weight: .medium))
                    .foregroundStyle(style.tertiaryText)
            }

            VStack(alignment: .leading, spacing: metrics.space(6.5)) {
                ForEach(options) { option in
                    let isSelected = current.contains(option.id)
                    let pillShape = RoundedRectangle(cornerRadius: metrics.corner(9), style: .continuous)

                    Button {
                        guard isInteractive else { return }
                        var updated = draft.selectedChoices[id] ?? []
                        if multiSelect {
                            if let idx = updated.firstIndex(of: option.id) {
                                updated.remove(at: idx)
                            } else {
                                updated.append(option.id)
                            }
                        } else {
                            updated = [option.id]
                        }
                        draft.selectedChoices[id] = updated
                    } label: {
                        HStack(alignment: .top, spacing: metrics.space(9)) {
                            Image(systemName: choiceIconName(multiSelect: multiSelect, isSelected: isSelected))
                                .font(.system(size: metrics.icon(13.5), weight: .semibold))
                                .foregroundStyle(isSelected ? accent : style.tertiaryText)
                                .padding(.top, metrics.space(1))

                            VStack(alignment: .leading, spacing: metrics.space(2.5)) {
                                Text(option.label)
                                    .font(metrics.font(12.2, weight: isSelected ? .semibold : .medium))
                                    .foregroundStyle(style.primaryText)
                                    .fixedSize(horizontal: false, vertical: true)
                                if let detail = option.detail, !detail.isEmpty {
                                    Text(detail)
                                        .font(metrics.font(10.8))
                                        .foregroundStyle(style.secondaryText)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(.horizontal, metrics.space(11))
                        .padding(.vertical, metrics.space(8.5))
                        .background(
                            pillShape.fill(
                                isSelected
                                    ? accent.opacity(0.14)
                                    : Color.white.opacity(0.035)
                            )
                        )
                        .overlay(
                            pillShape.strokeBorder(
                                isSelected ? accent.opacity(0.62) : .clear,
                                lineWidth: isSelected ? 1.15 : 0.75
                            )
                        )
                        .contentShape(pillShape)
                    }
                    .buttonStyle(.plain)
                    .disabled(!isInteractive)
                }
            }
        }
        .padding(.horizontal, metrics.space(11))
        .padding(.vertical, metrics.space(9))
        .background(shape.fill(style.surface))
    }

    private func choiceIconName(multiSelect: Bool, isSelected: Bool) -> String {
        isSelected ? "checkmark.circle.fill" : "circle"
    }

    private func textInputBlock(
        id: String,
        label: String?,
        placeholder: String,
        multiline: Bool,
        isInteractive: Bool
    ) -> some View {
        let binding = Binding<String>(
            get: { draft.formValues[id] ?? "" },
            set: { draft.formValues[id] = $0 }
        )
        let shape = RoundedRectangle(cornerRadius: metrics.corner(8), style: .continuous)

        return VStack(alignment: .leading, spacing: metrics.space(5)) {
            if let label, !label.isEmpty {
                Text(label)
                    .font(metrics.font(11, weight: .semibold))
                    .foregroundStyle(style.primaryText)
            }

            if multiline {
                TextField(placeholder, text: binding, axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(metrics.font(13))
                    .foregroundStyle(style.primaryText)
                    .lineLimit(3...6)
                    .disabled(!isInteractive)
                    .focused($focused, equals: .form(id))
                    .padding(.horizontal, metrics.space(11))
                    .padding(.vertical, metrics.space(8.5))
                    .background(shape.fill(style.surface))
                    .overlay(shape.strokeBorder(style.hairline, lineWidth: 0.85))
            } else {
                TextField(placeholder, text: binding)
                    .textFieldStyle(.plain)
                    .font(metrics.font(13))
                    .foregroundStyle(style.primaryText)
                    .disabled(!isInteractive)
                    .focused($focused, equals: .form(id))
                    .padding(.horizontal, metrics.space(11))
                    .padding(.vertical, metrics.space(8))
                    .background(shape.fill(style.surface))
                    .overlay(shape.strokeBorder(style.hairline, lineWidth: 0.85))
            }
        }
    }
}

// MARK: - Wrapping Flow Layout for Spacious Card Action Buttons

struct TickerCardActionFlowLayout: Layout {
    var spacing: CGFloat = 8
    var lineSpacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        layout(width: proposal.width, subviews: subviews, origin: nil)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        _ = layout(width: proposal.width, subviews: subviews, origin: bounds.origin)
    }

    // Use exactly the same line breaks for measurement and placement. Pixel-rounded bounds
    // can otherwise push the last button onto an unmeasured row at fractional zoom.
    private func layout(width: CGFloat?, subviews: Subviews, origin: CGPoint?) -> CGSize {
        let limit = width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, lineHeight: CGFloat = 0, widest: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.init(width: width, height: nil))
            if x > 0, x + size.width > limit {
                y += lineHeight + lineSpacing
                x = 0
                lineHeight = 0
            }
            if let origin {
                subview.place(at: CGPoint(x: origin.x + x, y: origin.y + y), proposal: ProposedViewSize(size))
            }
            x += size.width + spacing
            lineHeight = max(lineHeight, size.height)
            widest = max(widest, x - spacing)
        }
        return CGSize(width: min(widest, limit), height: y + lineHeight)
    }
}

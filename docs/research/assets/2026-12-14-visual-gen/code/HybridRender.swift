// Renders a visual card spec (JSON from a local LLM) as an animated SwiftUI card.
// Usage: CardRender <specs.json> <outDir>   -> outDir/<id>/frame_NNN.png
import SwiftUI
import AppKit

struct Item: Codable { var label: String; var value: String; var tone: String }
struct Spec: Codable {
    var kind: String; var title: String; var big: String
    var items: [Item]; var steps: [String]; var next: String
}
struct Entry: Codable { var spec: Spec }

func tone(_ t: String) -> Color {
    switch t { case "good": return Color(red: 0.30, green: 0.85, blue: 0.55)
               case "bad": return Color(red: 1.0, green: 0.42, blue: 0.38)
               default: return Color(white: 0.75) }
}
func ease(_ x: Double) -> Double { let c = min(max(x, 0), 1); return 1 - pow(1 - c, 3) }
/// progress of a segment that starts at `a` and lasts `d` (in 0...1 timeline units)
func seg(_ t: Double, _ a: Double, _ d: Double) -> Double { ease((t - a) / d) }

nonisolated(unsafe) var bgImage: NSImage? = nil
struct Card: View {
    let s: Spec; let t: Double
    var accent: Color { Color(red: 0.45, green: 0.65, blue: 1.0) }
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Text(s.kind.uppercased()).font(.system(size: 13, weight: .bold, design: .rounded))
                    .foregroundStyle(accent).tracking(2)
                Spacer()
            }.opacity(seg(t, 0, 0.1))
            Text(s.title).font(.system(size: 30, weight: .semibold))
                .foregroundStyle(.white)
                .opacity(seg(t, 0.02, 0.12)).offset(y: 12 * (1 - seg(t, 0.02, 0.12)))
            content
            Spacer(minLength: 0)
            HStack(spacing: 8) {
                Image(systemName: "arrow.right.circle.fill").foregroundStyle(accent)
                Text(s.next).font(.system(size: 17, weight: .medium)).foregroundStyle(Color(white: 0.85))
            }.opacity(seg(t, 0.75, 0.12))
        }
        .padding(32)
        .frame(width: 720, height: 420, alignment: .topLeading)
        .background(ZStack {
            LinearGradient(colors: [Color(red: 0.07, green: 0.08, blue: 0.11), Color(red: 0.11, green: 0.12, blue: 0.17)], startPoint: .top, endPoint: .bottom)
            if let bg = bgImage {
                Image(nsImage: bg).resizable().scaledToFill().frame(width: 720, height: 420)
                    .scaleEffect(1.0 + 0.06 * t, anchor: .bottomTrailing)
                    .offset(y: -10 * t).clipped()
                    .opacity(seg(t, 0, 0.2))
            }
        })
    }

    @ViewBuilder var content: some View {
        switch s.kind {
        case "compare": compare
        case "flow": flow
        default: status
        }
    }

    // STATUS: big number counts up, a ratio bar fills, items slide in
    var status: some View {
        let parts = s.big.split(separator: "/").compactMap { Double($0) }
        let ratio = parts.count == 2 && parts[1] > 0 ? parts[0] / parts[1] : 1
        let p = seg(t, 0.12, 0.35)
        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline, spacing: 16) {
                Text(parts.count == 2 ? "\(Int((parts[0] * p).rounded()))/\(Int(parts[1]))" : s.big)
                    .font(.system(size: 64, weight: .bold, design: .rounded)).monospacedDigit()
                    .foregroundStyle(.white)
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color(white: 0.2))
                        Capsule().fill(tone("good")).frame(width: g.size.width * ratio * p)
                        Capsule().fill(tone("bad")).frame(width: g.size.width * (1 - ratio) * seg(t, 0.45, 0.15))
                            .offset(x: g.size.width * ratio)
                    }
                }.frame(height: 14)
            }.frame(maxWidth: bgImage == nil ? .infinity : 420, alignment: .leading)
            LazyVGrid(columns: bgImage == nil ? Array(repeating: GridItem(.flexible(), spacing: 12), count: 4) : [GridItem(.fixed(200), spacing: 12), GridItem(.fixed(200))], alignment: .leading, spacing: 12) {
                ForEach(Array(s.items.prefix(4).enumerated()), id: \.offset) { i, it in
                    pill(it).opacity(seg(t, 0.35 + Double(i) * 0.07, 0.1))
                        .offset(y: 16 * (1 - seg(t, 0.35 + Double(i) * 0.07, 0.1)))
                }
            }
        }
    }

    func pill(_ it: Item) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(it.value).font(.system(size: 20, weight: .bold, design: .rounded)).foregroundStyle(tone(it.tone))
            Text(it.label).font(.system(size: 13)).foregroundStyle(Color(white: 0.65))
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.white.opacity(0.06)))
    }

    // COMPARE: two options side by side; the recommended one lifts and gets a ring + check
    var compare: some View {
        HStack(spacing: 18) {
            ForEach(Array(s.items.prefix(2).enumerated()), id: \.offset) { i, it in
                let win = it.label.lowercased() == s.big.lowercased()
                let w = win ? seg(t, 0.5, 0.18) : 0
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text(it.label).font(.system(size: 28, weight: .bold)).foregroundStyle(.white)
                        Spacer()
                        Image(systemName: "checkmark.seal.fill").font(.system(size: 26))
                            .foregroundStyle(tone("good")).opacity(w).scaleEffect(0.6 + 0.4 * w)
                    }
                    Text(it.value).font(.system(size: 22, weight: .semibold, design: .rounded)).foregroundStyle(tone(it.tone))
                    Text(win ? "recomendado" : "alternativa").font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Color(white: 0.6))
                }
                .padding(20).frame(maxWidth: .infinity, minHeight: 150, alignment: .topLeading)
                .background(RoundedRectangle(cornerRadius: 16).fill(Color.white.opacity(0.05 + 0.05 * w)))
                .overlay(RoundedRectangle(cornerRadius: 16).stroke(tone("good"), lineWidth: 3 * w))
                .opacity((win ? 1 : 1 - 0.45 * seg(t, 0.5, 0.18)) * seg(t, 0.12 + Double(i) * 0.1, 0.12))
                .offset(y: -8 * w + 20 * (1 - seg(t, 0.12 + Double(i) * 0.1, 0.12)))
            }
        }
    }

    // FLOW: steps appear one by one, connectors draw between them
    var flow: some View {
        let steps = Array(s.steps.prefix(6))
        let span = 0.6 / Double(max(steps.count, 1))
        return HStack(alignment: .top, spacing: 0) {
            ForEach(Array(steps.enumerated()), id: \.offset) { i, st in
                let a = 0.12 + Double(i) * span
                VStack(spacing: 10) {
                    ZStack {
                        Circle().fill(accent.opacity(0.18)).frame(width: 48, height: 48)
                        Text("\(i + 1)").font(.system(size: 20, weight: .bold, design: .rounded)).foregroundStyle(accent)
                    }.scaleEffect(0.5 + 0.5 * seg(t, a, span))
                    Text(st).font(.system(size: 14, weight: .medium)).foregroundStyle(.white)
                        .multilineTextAlignment(.center).frame(width: 100)
                }
                .opacity(seg(t, a, span))
                if i < steps.count - 1 {
                    GeometryReader { g in
                        Capsule().fill(accent.opacity(0.6))
                            .frame(width: g.size.width * seg(t, a + span * 0.6, span * 0.6), height: 3)
                    }.frame(width: 14, height: 3).padding(.top, 23)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 20)
    }
}

@MainActor func run() throws {
    let args = CommandLine.arguments
    let data = try Data(contentsOf: URL(fileURLWithPath: args[1]))
    let entries = try JSONDecoder().decode([String: Entry].self, from: data)
    let out = URL(fileURLWithPath: args[2])
    if args.count > 3 { bgImage = NSImage(contentsOfFile: args[3]) }
    let fps = 30, seconds = 4
    for (id, e) in entries.sorted(by: { $0.key < $1.key }) where bgImage == nil || id == "status" {
        let dir = out.appendingPathComponent(id)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let start = Date()
        let n = fps * seconds
        for f in 0..<n {
            let t = Double(f) / Double(n - fps / 2) // hold the last half second
            let r = ImageRenderer(content: Card(s: e.spec, t: min(t, 1)))
            r.scale = 2
            guard let cg = r.cgImage else { continue }
            let rep = NSBitmapImageRep(cgImage: cg)
            let png = rep.representation(using: .png, properties: [:])!
            try png.write(to: dir.appendingPathComponent(String(format: "frame_%03d.png", f)))
        }
        print(id, n, "frames", String(format: "%.1f s", Date().timeIntervalSince(start)))
    }
}
@main struct Main { @MainActor static func main() throws { try run() } }

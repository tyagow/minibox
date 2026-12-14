// Native text overlay for a generated background video: facts come from the spec, never from the video model.
import SwiftUI
import AppKit
func ease(_ x: Double) -> Double { let c = min(max(x, 0), 1); return 1 - pow(1 - c, 3) }
func seg(_ t: Double, _ a: Double, _ d: Double) -> Double { ease((t - a) / d) }
struct OverlayView: View {
    let t: Double
    var body: some View {
        ZStack(alignment: .leading) {
            LinearGradient(colors: [Color(red: 0.03, green: 0.04, blue: 0.10).opacity(0.92), .clear], startPoint: .leading, endPoint: .trailing)
                .frame(width: 520).opacity(seg(t, 0, 0.15))
            VStack(alignment: .leading, spacing: 10) {
                Text("STATUS").font(.system(size: 12, weight: .bold, design: .rounded)).tracking(2)
                    .foregroundStyle(Color(red: 0.45, green: 0.65, blue: 1)).opacity(seg(t, 0.05, 0.1))
                Text("Build 412 concluído").font(.system(size: 26, weight: .semibold)).foregroundStyle(.white)
                    .opacity(seg(t, 0.08, 0.12)).offset(y: 10 * (1 - seg(t, 0.08, 0.12)))
                Text("\(Int((38 * seg(t, 0.2, 0.4)).rounded()))/40").font(.system(size: 58, weight: .bold, design: .rounded))
                    .monospacedDigit().foregroundStyle(.white).opacity(seg(t, 0.18, 0.08))
                HStack(spacing: 8) {
                    chip("2 timeout · Radar", Color(red: 1, green: 0.42, blue: 0.38)).opacity(seg(t, 0.55, 0.1))
                    chip("rollback: não", Color(red: 0.3, green: 0.85, blue: 0.55)).opacity(seg(t, 0.62, 0.1))
                }
                Text("→ subir timeout para 15 s e rodar amanhã").font(.system(size: 14, weight: .medium))
                    .foregroundStyle(Color(white: 0.85)).opacity(seg(t, 0.72, 0.12))
            }.padding(.leading, 30)
        }
        .frame(width: 832, height: 448, alignment: .leading)
    }
    func chip(_ s: String, _ c: Color) -> some View {
        Text(s).font(.system(size: 13, weight: .semibold)).foregroundStyle(c)
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(Capsule().fill(Color.black.opacity(0.45)))
    }
}
@main struct M { @MainActor static func main() throws {
    let out = URL(fileURLWithPath: CommandLine.arguments[1])
    try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    for f in 0..<121 {
        let r = ImageRenderer(content: OverlayView(t: min(Double(f) / 108.0, 1)))
        r.scale = 2; r.isOpaque = false
        let rep = NSBitmapImageRep(cgImage: r.cgImage!)
        try rep.representation(using: .png, properties: [:])!.write(to: out.appendingPathComponent(String(format: "o_%03d.png", f)))
    }
}}

import AppKit
import Testing
@testable import MiniBoxCore

struct MiniBoxTooltipTests {
    @Test func placementKeepsTheControlClearOnEitherDisplay() {
        let size = CGSize(width: 235, height: 44)
        let main = CGRect(x: 0, y: 64, width: 1440, height: 808)
        let left = CGRect(x: -1920, y: -250, width: 1920, height: 1056)
        func frame(_ anchor: CGRect, in screen: CGRect) -> CGRect {
            let origin = MiniBoxTooltipPlacement.origin(anchor: anchor, size: size, visible: screen)
            let result = CGRect(origin: origin, size: size)
            #expect(screen.contains(result))
            #expect(!anchor.intersects(result))
            return result
        }

        let bottom = CGRect(x: 0, y: main.minY, width: 28, height: 28)
        #expect(frame(bottom, in: main).minY > bottom.maxY)
        let top = CGRect(x: left.maxX - 32, y: left.maxY - 32, width: 32, height: 32)
        #expect(frame(top, in: left).maxY < top.minY)
        let corner = CGRect(origin: left.origin, size: top.size)
        #expect(frame(corner, in: left).minY > corner.maxY)
    }

    // Only direct Image labels are unambiguous here. The composer tests cover its data-driven buttons.
    @Test func iconButtonsHaveHelp() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let files = try #require(FileManager.default.enumerator(at: root.appendingPathComponent("Sources"), includingPropertiesForKeys: nil))
        var checked = 0
        while let file = files.nextObject() as? URL {
            guard file.pathExtension == "swift" else { continue }
            let lines = try String(contentsOf: file, encoding: .utf8).components(separatedBy: "\n")
            for (index, line) in lines.dropLast().enumerated() {
                guard line.contains("Button(action:") || line.contains("} label: {"),
                      line.contains("{ Image(systemName:") || lines[index + 1].trimmingCharacters(in: .whitespaces).hasPrefix("Image(systemName:") else { continue }
                let indent = String(line.prefix { $0 == " " })
                let modifiers = lines[(index + 1)...].prefix {
                    $0.hasPrefix(indent + " ") || $0.hasPrefix(indent + ".") || $0.hasPrefix(indent + "}")
                }
                let button = line + modifiers.joined()
                guard !button.contains("Text(") else { continue }
                checked += 1
                #expect(button.contains(".help(") || button.contains(".miniBoxTooltip("), "\(file.lastPathComponent):\(index + 1)")
            }
        }
        #expect(checked > 0)
    }
}

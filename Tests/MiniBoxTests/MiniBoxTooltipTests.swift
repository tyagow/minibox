import AppKit
import SwiftUI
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

    @Test func railTipsSitBesideTheIconAndFlipAtTheScreenEdge() {
        let size = CGSize(width: 160, height: 30)
        // His portrait BenQ, right of the MacBook, with negative y.
        let benq = CGRect(x: 2036, y: -67, width: 1080, height: 1920)
        let icon = CGRect(x: 2050, y: 900, width: 28, height: 28)
        let beside = CGRect(origin: MiniBoxTooltipPlacement.origin(anchor: icon, size: size, visible: benq, side: .trailing), size: size)
        #expect(beside.minX >= icon.maxX && beside.midY == icon.midY.rounded())
        // Two neighbouring icons get two different tips, each centred on its own icon.
        let next = icon.offsetBy(dx: 0, dy: -36)
        let second = CGRect(origin: MiniBoxTooltipPlacement.origin(anchor: next, size: size, visible: benq, side: .trailing), size: size)
        #expect(second.midY == next.midY.rounded() && second.midY != beside.midY)
        // At the right edge of the screen the tip flips to the left of the icon.
        let edgeIcon = CGRect(x: benq.maxX - 30, y: 500, width: 28, height: 28)
        let flipped = CGRect(origin: MiniBoxTooltipPlacement.origin(anchor: edgeIcon, size: size, visible: benq, side: .trailing), size: size)
        #expect(flipped.maxX <= edgeIcon.minX && benq.contains(flipped))
    }

    /// Logged in the installed app: a 32×32 rail icon reported the whole rail (35×796) or the whole page
    /// (1024×767) as its visible rect, so its tip landed in the middle of the window, far from the icon.
    @Test func tipsAnchorOnTheHoveredControlNeverOnItsContainer() {
        let icon = CGRect(x: 2054, y: 1580, width: 32, height: 32)
        let mouse = CGPoint(x: 2069, y: 1597)
        let rail = CGRect(x: 2052, y: 907, width: 35, height: 796)
        let page = CGRect(x: 2092, y: 996, width: 1024, height: 767)
        #expect(MiniBoxTooltipPlacement.anchor(candidates: [rail, icon], control: icon.size, mouse: mouse) == icon)
        #expect(MiniBoxTooltipPlacement.anchor(candidates: [page], control: icon.size, mouse: mouse).contains(mouse))
        #expect(MiniBoxTooltipPlacement.anchor(candidates: [page], control: icon.size, mouse: mouse).width <= 20)
        // A rect that does not hold the pointer is stale: fall back to the pointer.
        let elsewhere = icon.offsetBy(dx: 0, dy: -300)
        #expect(MiniBoxTooltipPlacement.anchor(candidates: [elsewhere], control: icon.size, mouse: mouse).contains(mouse))
        // Wide rows keep their own frame.
        let row = CGRect(x: 2400, y: 1000, width: 672, height: 30)
        #expect(MiniBoxTooltipPlacement.anchor(candidates: [row], control: row.size, mouse: CGPoint(x: 2600, y: 1012)) == row)
        // The tip then sits right beside the icon, on the requested side.
        let screen = CGRect(x: 2036, y: -67, width: 1080, height: 1920)
        let anchor = MiniBoxTooltipPlacement.anchor(candidates: [rail, icon], control: icon.size, mouse: mouse)
        let origin = MiniBoxTooltipPlacement.origin(anchor: anchor, size: CGSize(width: 195, height: 26), visible: screen, side: .trailing)
        #expect(origin.x == icon.maxX + 8 && abs((origin.y + 13) - icon.midY) < 1)
    }

    @Test func railReadingAndBottomBarTipsClearTheirNeighborsAtScreenEdges() {
        let screen = CGRect(x: -1440, y: 64, width: 1440, height: 810)
        let size = CGSize(width: 184, height: 36)
        func tip(_ icon: CGRect, side: Edge, neighbor: CGRect) -> CGRect {
            let origin = MiniBoxTooltipPlacement.origin(anchor: icon, size: size, visible: screen, side: side)
            let frame = CGRect(origin: origin, size: size)
            #expect(screen.contains(frame))
            #expect(!frame.intersects(icon))
            #expect(!frame.intersects(neighbor))
            return frame
        }

        let rail = CGRect(origin: screen.origin, size: CGSize(width: 32, height: 32))
        #expect(tip(rail, side: .trailing, neighbor: rail.offsetBy(dx: 0, dy: 38)).minX == rail.maxX + 8)
        let reading = CGRect(x: screen.maxX - 30, y: screen.maxY - 30, width: 30, height: 30)
        #expect(tip(reading, side: .bottom, neighbor: reading.offsetBy(dx: -36, dy: 0)).maxY == reading.minY - 8)
        let bottom = CGRect(x: screen.maxX - 30, y: screen.minY, width: 30, height: 30)
        #expect(tip(bottom, side: .top, neighbor: bottom.offsetBy(dx: -36, dy: 0)).minY == bottom.maxY + 8)
        // Clamping below would squeeze the gap to 6 pt. Flip above instead.
        let low = bottom.offsetBy(dx: 0, dy: size.height + 12)
        #expect(tip(low, side: .bottom, neighbor: low.offsetBy(dx: -36, dy: 0)).minY == low.maxY + 8)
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
                #expect(button.contains(".help(") || button.contains(".miniBoxTooltip(") || button.contains(".miniBoxIconLabel("), "\(file.lastPathComponent):\(index + 1)")
            }
        }
        #expect(checked > 0)
    }
}

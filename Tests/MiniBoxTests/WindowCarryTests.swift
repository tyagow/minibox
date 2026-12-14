import CoreGraphics
import Testing
@testable import MiniBoxCore

/// The owner's desk: a MacBook, an ultrawide stacked above it and a portrait monitor on the right.
@Suite("A window opened on another monitor keeps its size and place")
struct WindowCarryTests {
    let macbook = CGRect(x: 0, y: 55, width: 1512, height: 894)
    let ultrawide = CGRect(x: -524, y: 982, width: 2560, height: 1080)
    let portrait = CGRect(x: 2036, y: -67, width: 1080, height: 1920)

    @Test("The chat left on the portrait monitor lands whole on the ultrawide, at the same relative place")
    func carriesWhole() {
        let chat = CGRect(x: 2095, y: 276, width: 904, height: 648)
        let moved = MiniBoxWindowLayout.carried(chat, from: portrait, to: ultrawide)
        #expect(moved.size == chat.size)
        #expect(ultrawide.contains(moved))
        // Same share of the free space: 59 of 176 points from the left on the portrait monitor.
        let share = (moved.minX - ultrawide.minX) / (ultrawide.width - moved.width)
        #expect(abs(share - 59.0 / 176.0) < 0.01)
    }

    @Test("A window larger than the target shrinks to fit and never crosses into the monitor below")
    func neverStraddles() {
        let big = CGRect(x: -524, y: 982, width: 2400, height: 1060)
        let moved = MiniBoxWindowLayout.carried(big, from: ultrawide, to: macbook)
        #expect(macbook.contains(moved))
        #expect(moved.width == 1512 && moved.height == 894)
    }

    @Test("Same monitor: nothing moves")
    func sameScreen() {
        let frame = CGRect(x: 100, y: 200, width: 800, height: 600)
        #expect(MiniBoxWindowLayout.carried(frame, from: macbook, to: macbook) == frame)
    }
}

@Suite("A window is never kept or saved half off the screen")
struct WindowWholeTests {
    let portrait = CGRect(x: 2036, y: -67, width: 1080, height: 1920)
    let macbook = CGRect(x: 0, y: 55, width: 1512, height: 894)

    @Test("The Veto window found 277 points below the portrait monitor is not whole, and recovers whole")
    func recoversTheBrokenPlace() {
        let broken = CGRect(x: 2036, y: -344, width: 1080, height: 784)
        let screens = [macbook, portrait]
        #expect(!MiniBoxWindowPolicy.isWhole(broken, on: screens))
        let fixed = MiniBoxWindowLayout.recovered(broken, screens: screens, minimum: CGSize(width: 640, height: 480))
        #expect(MiniBoxWindowPolicy.isWhole(fixed, on: screens))
        #expect(portrait.contains(fixed) && fixed.size == broken.size)
    }

    @Test("A window exactly at a monitor's edge counts as whole")
    func edgeIsWhole() {
        #expect(MiniBoxWindowPolicy.isWhole(CGRect(x: 2036, y: -67, width: 1080, height: 784), on: [portrait]))
    }
}

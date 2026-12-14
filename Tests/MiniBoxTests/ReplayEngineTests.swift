import Foundation
import Testing
@testable import SnapShotTool

struct ReplayEngineTests {
    @Test func removingDefaultsCannotExposePrivateWindows() {
        for id in ["com.1Password.1Password", "com.agilebits.onepassword7", "com.apple.KeychainAccess",
                   "com.apple.Passwords", "com.bitwarden.desktop.helper", "com.tiago.minibox", "com.tiago.veto", ""] {
            #expect(!ReplayPrivacyGuard.canRecord(id, pid: 42, blocked: []))
        }
        #expect(!ReplayPrivacyGuard.canRecord("app", pid: ProcessInfo.processInfo.processIdentifier, blocked: []))
        #expect(!ReplayPrivacyGuard.canRecord("org.private", pid: 42, blocked: ["ORG.PRIVATE"]))
        #expect(ReplayPrivacyGuard.canRecord("com.apple.finder", pid: 42, blocked: []))
        #expect(ReplayPrivacyGuard.evaluatePauseReason(frontmostBundleID: "com.apple.Passwords", isAsleep: false,
                                                        isSessionActive: true, blockedBundleIDs: []) != nil)
    }
}

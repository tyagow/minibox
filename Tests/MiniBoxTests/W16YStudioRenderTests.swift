import AppKit
import SwiftUI
import Testing
@testable import MiniBoxCore
@testable import PrismTool

/// W16Y (2026-12-15): pictures of the Estúdio in five situations, for the owner's before/after review. Invented pictures
/// only (synthetic gradients and hills from `ImageStudioPreviewTests.scene`), invented chat text. The PNGs are written
/// only when `W16Y_RENDER_DIR` is set, and the test runs only then: five full-window renders beside the suite's real
/// WebKit page made `ChatViewerHTMLZoomTests.realPagePinch` drift 5–23 pt (also on the untouched base), so the suite
/// skips them. The geometry is covered by `W16YStudioLayoutTests` and `ImageStudioChatDockLayoutTests`.
@MainActor @Suite("W16Y · Estúdio renders", .serialized,
                  .enabled(if: !(ProcessInfo.processInfo.environment["W16Y_RENDER_DIR"] ?? "").isEmpty))
struct W16YStudioRenderTests {
    static func studio(_ defaults: UserDefaults) -> ChatImageStudioState {
        let state = ChatImageStudioState(store: MiniBoxImageProviderStore(defaults: defaults, secretStorage: InMemoryMiniBoxImageSecretStorage(),
                                                                           environmentProvider: { [:] }),
                                         defaults: defaults, library: nil)
        state.load(imageData: ImageStudioPreviewTests.scene(width: 1600, height: 1000, seed: 3), sourceLabel: "Captura inventada")
        let original = state.versions[0].id
        let v1 = state.appendLocalVersion(imageData: ImageStudioPreviewTests.scene(width: 1600, height: 1000, seed: 6),
                                          title: "Céu mais quente", parentID: original)
        _ = state.appendLocalVersion(imageData: ImageStudioPreviewTests.scene(width: 1600, height: 1000, seed: 9),
                                     title: "Luz do fim da tarde", parentID: v1.id)
        return state
    }

    static var drawer: AnyView {
        AnyView(VStack(alignment: .leading, spacing: 12) {
            Text("Deixe o céu mais quente e tire o poste da direita.").font(.system(size: 13, weight: .semibold))
                .foregroundStyle(MiniBoxTheme.Obsidian.ink)
            Text("Pronto: v2 tem o céu laranja e o poste saiu. A rampa ficou igual, como você pediu.").font(.system(size: 13))
                .foregroundStyle(MiniBoxTheme.Obsidian.muted)
            Spacer()
        }.padding(16).frame(maxWidth: .infinity, alignment: .leading))
    }

    enum Scene: String, CaseIterable {
        case chat1280 = "a-1280-chat"
        case chat960 = "b-960-chat"
        case zoom250 = "c-zoom-250"
        case brush = "d-pincel"
        case curtain = "e-cortina"

        var size: NSSize {
            self == .chat960 ? NSSize(width: 960, height: 700) : NSSize(width: 1280, height: 800)
        }
    }

    static func prepare(_ scene: Scene, _ state: ChatImageStudioState) {
        switch scene {
        case .chat1280, .chat960:
            state.isChatDrawerOpen = true
        case .zoom250:
            state.zoom = 2.5
            state.pro.pan = CGSize(width: -260, height: -90)
        case .brush:
            // The inspector closed: the picture has the room and the brush's options must show somewhere.
            state.pro.isInspectorOpen = false
            state.selectTool(.brush)
            state.beginMaskStroke(at: CGPoint(x: 0.30, y: 0.42), imageWidth: 900)
            for step in 1...24 {
                let t = CGFloat(step) / 24
                state.continueMaskStroke(to: CGPoint(x: 0.30 + 0.32 * t, y: 0.42 + 0.08 * sin(t * .pi * 2)))
            }
        case .curtain:
            state.isComparingBeforeAfter = true
            state.splitPosition = 0.42
        }
    }

    @Test("Five Estúdio situations draw, and their pictures go to W16Y_RENDER_DIR")
    func renders() async throws {
        let dir = ProcessInfo.processInfo.environment["W16Y_RENDER_DIR"].flatMap { $0.isEmpty ? nil : $0 }
        for scene in Scene.allCases {
            let suite = "minibox.test.w16y.\(UUID().uuidString)"
            let defaults = try #require(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            let state = Self.studio(defaults)
            Self.prepare(scene, state)
            let session = PrismCardSession(ingested: IngestedText(text: "", sourceAppName: "SnapShot", method: "Estúdio de Imagem",
                                                                  imagePNGData: nil), isEphemeral: true)
            let view = ChatImageStudioView(state: state, session: session, drawer: Self.drawer)
            let (rep, _) = try await ImageStudioChatDockLayoutTests.render(view, scene.size)
            #expect(rep.pixelsWide >= Int(scene.size.width), "\(scene.rawValue) drew")
            if let dir {
                let folder = URL(fileURLWithPath: dir, isDirectory: true)
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try rep.representation(using: .png, properties: [:])?.write(to: folder.appendingPathComponent("\(scene.rawValue).png"))
            }
        }
    }
}

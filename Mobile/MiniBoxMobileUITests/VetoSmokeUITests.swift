import XCTest

/// Smoke flows on `-VetoFixtures` (no Mac, no network). The app has no accessibility identifiers yet, so the
/// queries use the Portuguese labels a VoiceOver user hears.
///
/// Tests named `…_vermelhoEsperado` fail on 809e2b2 because of a real defect listed in /tmp/w10x/achados.md.
final class VetoSmokeUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
    }

    /// Section state lives in @AppStorage. It is not pinned with launch arguments: the argument domain would
    /// override every tap and make the sections look broken.
    private func launch(_ extra: [String] = []) {
        app = XCUIApplication()
        app.launchArguments = ["-VetoFixtures"] + extra
        app.launch()
    }

    private func button(_ label: String) -> XCUIElement { app.buttons[label].firstMatch }

    private var topBar: [XCUIElement] {
        [button("Veto, fila e ajustes"), button("Buscar"), button("Lista"), button("Foco")]
    }

    // MARK: Top bar

    func testTopBarButtonsAreHittableAndDoNotOverlap() {
        launch()
        let controls = topBar
        for control in controls {
            XCTAssertTrue(control.waitForExistence(timeout: 5), "\(control) missing")
            XCTAssertTrue(control.isHittable, "\(control.label) is not hittable")
        }
        for (i, a) in controls.enumerated() {
            for b in controls[(i + 1)...] {
                XCTAssertFalse(a.frame.intersects(b.frame), "\(a.label) \(a.frame) overlaps \(b.label) \(b.frame)")
            }
        }
        // Inside the safe area: nothing under the status bar / Dynamic Island.
        let window = app.windows.firstMatch.frame
        for control in controls {
            XCTAssertGreaterThanOrEqual(control.frame.minY, window.minY + 54, "\(control.label) sits under the status bar")
        }
    }

    /// Apple HIG: 44 × 44 pt minimum. Search is 34 pt, Lista/Foco are 31 pt tall, section headers 37 pt.
    func testTopBarHitTargetsAreAtLeast44pt_vermelhoEsperado() {
        launch()
        var small: [String] = []
        for control in topBar + [button("Precisa de você"), button("Vale saber")] {
            XCTAssertTrue(control.waitForExistence(timeout: 5))
            if control.frame.width < 44 || control.frame.height < 44 {
                small.append("\(control.label) \(Int(control.frame.width))×\(Int(control.frame.height))")
            }
        }
        XCTAssertTrue(small.isEmpty, "Below 44 pt: \(small.joined(separator: ", "))")
    }

    /// The Lista/Foco switch jumps from under the title (Lista) to the top-right corner (Foco).
    func testModeSwitchStaysInPlaceBetweenListAndFocus_vermelhoEsperado() {
        launch()
        let foco = button("Foco")
        XCTAssertTrue(foco.waitForExistence(timeout: 5))
        let before = foco.frame
        foco.tap()
        XCTAssertTrue(button("Lista").waitForExistence(timeout: 3))
        sleep(1)
        let after = button("Foco").frame
        XCTAssertLessThan(abs(after.midX - before.midX) + abs(after.midY - before.midY), 8,
                          "Foco moved from \(before) to \(after)")
    }

    // MARK: Decide

    /// Row button → review sheet → one confirm button. Face ID is the third step and is not a tap.
    func testAnswerADecisionInAtMostTwoTaps() {
        launch()
        let publish = button("Publicar")
        XCTAssertTrue(publish.waitForExistence(timeout: 5))
        publish.tap()                                                   // tap 1
        XCTAssertTrue(app.navigationBars["Decidir"].waitForExistence(timeout: 3), "Review sheet did not open")
        // The list stays in the tree under the sheet, so count only what a finger can reach.
        let reachable = { (label: String) in
            self.app.buttons.matching(NSPredicate(format: "label CONTAINS %@", label)).allElementsBoundByIndex
                .filter { $0.isHittable }
        }
        XCTAssertEqual(reachable("Publicar").count, 1, "Expected one reachable confirm button")  // tap 2 target
        XCTAssertEqual(reachable("Esperar").count, 0, "The sheet must show only the chosen action")
    }

    func testOpenCardShowsTheDecisionAtTheBottom() {
        launch()
        let title = app.staticTexts["Publicar a versão 2.4 agora?"].firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        title.tap()
        XCTAssertTrue(button("Veto").waitForExistence(timeout: 3), "Back button missing")
        let publish = button("Publicar")
        XCTAssertTrue(publish.waitForExistence(timeout: 3))
        XCTAssertTrue(publish.isHittable)
        // One-hand reach: the decision sits in the lower half of the screen.
        XCTAssertGreaterThan(publish.frame.midY, app.windows.firstMatch.frame.height / 2)
    }

    /// The full agent text must be one visible tap away. Today it hides behind "Mais opções" → "Prova".
    func testLerTudoOpensTheFullText_vermelhoEsperado() {
        launch(["-VetoScreen", "card"])
        let readAll = button("Ler tudo")
        XCTAssertTrue(readAll.waitForExistence(timeout: 5), "No visible \"Ler tudo\" on the open card")
        readAll.tap()
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS 'monitorar erros'"))
            .firstMatch.waitForExistence(timeout: 3), "Full text did not open")
    }

    // MARK: Radar sections

    func testFiltradasExpandsAndCollapses() {
        launch()
        // The badge joins the label ("Filtradas, 2").
        let header = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Filtradas'")).firstMatch
        XCTAssertTrue(header.waitForExistence(timeout: 5), "Filtradas header missing")
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS 'legendas em português'")).firstMatch
        if (header.value as? String) == "Expandida" {
            header.tap()
            XCTAssertFalse(row.waitForExistence(timeout: 1), "Filtradas did not collapse")
        }
        XCTAssertEqual(header.value as? String, "Recolhida")
        XCTAssertFalse(row.exists)
        header.tap()
        XCTAssertTrue(row.waitForExistence(timeout: 3), "Filtradas did not expand")
        XCTAssertEqual(header.value as? String, "Expandida")
        header.tap()
        sleep(1)
        XCTAssertFalse(row.exists, "Filtradas did not collapse")
    }

    /// The bottom composer: chat and mic buttons are drawn at their glyph size (about 20 × 15 and 12 × 18 pt).
    func testComposerButtonsAreAtLeast44pt_vermelhoEsperado() {
        launch()
        let chat = button("Abrir conversa privada")
        let mic = button("Ditar pergunta")
        XCTAssertTrue(chat.waitForExistence(timeout: 5))
        var small: [String] = []
        for control in [chat, mic] where control.frame.width < 44 || control.frame.height < 44 {
            small.append("\(control.label) \(Int(control.frame.width))×\(Int(control.frame.height))")
        }
        XCTAssertTrue(small.isEmpty, "Below 44 pt: \(small.joined(separator: ", "))")
    }

    /// Row decision buttons are 88 × 26 pt: the most used control on the screen is the smallest.
    func testRowDecisionButtonsAreAtLeast44ptTall_vermelhoEsperado() {
        launch()
        let publish = button("Publicar")
        XCTAssertTrue(publish.waitForExistence(timeout: 5))
        XCTAssertGreaterThanOrEqual(publish.frame.height, 44, "Publicar is \(Int(publish.frame.height)) pt tall")
    }

    // MARK: Pairing

    func testPairingTypedAddressPath() {
        launch(["-VetoScreen", "pair"])
        let typed = button("Digitar endereço Tailscale")
        XCTAssertTrue(typed.waitForExistence(timeout: 5))
        XCTAssertTrue(typed.isHittable)
        typed.tap()
        let origin = app.textFields.element(boundBy: 0)
        let code = app.textFields.element(boundBy: 1)
        XCTAssertTrue(origin.waitForExistence(timeout: 3))
        let proceed = button("Continuar")
        XCTAssertFalse(proceed.isEnabled, "Continuar must wait for both fields")
        origin.tap()
        origin.typeText("https://mac.exemplo.com")
        code.tap()
        code.typeText("abcd efgh ijkl")
        XCTAssertTrue(proceed.isEnabled)
        proceed.tap()
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS '.ts.net'")).firstMatch
            .waitForExistence(timeout: 3), "A non-tailnet address must explain the .ts.net rule")
        XCTAssertTrue(button("Tentar de novo").exists)
    }
}

import XCTest

/// Smoke flows on `-VetoFixtures` (no Mac, no network). The app has no accessibility identifiers yet, so the
/// queries use the Portuguese labels a VoiceOver user hears.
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

    /// The first button with this label that a finger can reach (the list stays in the tree under sheets).
    private func reachable(_ label: String) -> XCUIElement? {
        app.buttons.matching(NSPredicate(format: "label == %@", label)).allElementsBoundByIndex.first { $0.isHittable }
    }

    /// The decision sheet that rises to the thumb (A · Manchete): its "Sua decisão" chip.
    private var decisionSheet: XCUIElement { app.staticTexts["Sua decisão"].firstMatch }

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

    func testTopBarHitTargetsAreAtLeast44pt() {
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

    func testModeSwitchStaysInPlaceBetweenListAndFocus() {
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
        XCTAssertTrue(decisionSheet.waitForExistence(timeout: 3), "Review sheet did not open")
        // The hold bar is the one confirm control (tap 2 target), labeled with the chosen action.
        let confirm = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Publicar'"))
            .allElementsBoundByIndex.filter { $0.isHittable && $0.frame.height >= 56 }
        XCTAssertEqual(confirm.count, 1, "Expected one reachable confirm control")
        // The other choice only switches the sheet; it sends nothing and the sheet stays open.
        guard let other = reachable("Esperar") else { return XCTFail("The other choice is not reachable") }
        other.tap()
        XCTAssertTrue(app.staticTexts["Esperar"].waitForExistence(timeout: 2), "The other choice did not switch the sheet")
        XCTAssertTrue(decisionSheet.exists)
        XCTAssertNotNil(reachable("Publicar"), "Switching back must stay one tap away")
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

    func testLerTudoOpensTheFullText() {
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

    func testComposerButtonsAreAtLeast44pt() {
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

    func testRowDecisionButtonsAreAtLeast44ptTall() {
        launch()
        let publish = button("Publicar")
        XCTAssertTrue(publish.waitForExistence(timeout: 5))
        XCTAssertGreaterThanOrEqual(publish.frame.height, 44, "Publicar is \(Int(publish.frame.height)) pt tall")
    }

    func testSearchShowsOnlyMatchingSectionsAndOneField() {
        launch()
        app.textFields.firstMatch.tap()
        app.typeText("Rascunho")
        button("Buscar").tap()
        let field = app.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 3))
        XCTAssertEqual(app.textFields.count, 1)
        XCTAssertEqual(field.label, "Buscar no Radar")
        field.tap()
        field.typeText("legendas")
        XCTAssertTrue(app.staticTexts["Filtradas"].waitForExistence(timeout: 3))
        XCTAssertFalse(button("Precisa de você").exists)
        XCTAssertFalse(button("Abrir conversa privada").exists)
        button("Fechar busca").tap()
        XCTAssertTrue(button("Abrir conversa privada").waitForExistence(timeout: 3))
        XCTAssertEqual(app.textFields.firstMatch.value as? String, "Rascunho")
    }

    func testFourOptionsOpenOnlyTheChosenReview() {
        launch(["-VetoScreen", "fourActions"])
        let choice = button("Outra capa")
        XCTAssertTrue(choice.waitForExistence(timeout: 4))
        XCTAssertGreaterThanOrEqual(choice.frame.height, 44)
        choice.tap()
        XCTAssertTrue(decisionSheet.waitForExistence(timeout: 3))
        XCTAssertFalse(button("Serra").exists && button("Serra").isHittable)
    }

    func testExpandConversationInPlace() {
        launch(["-VetoScreen", "thread"])
        button("Ver conversa completa (6)").tap()
        XCTAssertTrue(app.staticTexts["Já posso revisar?"].waitForExistence(timeout: 3))
        button("Mostrar só as últimas").tap()
        XCTAssertFalse(app.staticTexts["Já posso revisar?"].exists)
    }

    func testReplyKeyboardDismissesWithoutSendingOrLosingText() {
        launch(["-VetoScreen", "reply"])
        // The reply sheet: the text field is focused at once and Ocultar teclado sits in its bar.
        let hide = button("Ocultar teclado")
        XCTAssertTrue(hide.waitForExistence(timeout: 5), "The reply sheet did not open with the keyboard")
        app.typeText("Revisar o arquivo")
        hide.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 3))
        XCTAssertTrue(button("Cancelar").exists, "Hiding the keyboard must keep the reply sheet open")
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "value == %@", "Revisar o arquivo")).firstMatch.exists)
    }

    // MARK: Swipes, archive and undo

    private func row(_ text: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }

    func testSwipeLeftArchivesAndUndoBringsTheRowBack() {
        launch()
        let update = row("A galeria abre")
        XCTAssertTrue(update.waitForExistence(timeout: 5))
        update.swipeLeft(velocity: .fast)
        XCTAssertFalse(button("Prova").exists, "A swipe must not open the card")
        let archive = app.buttons["Arquivar"].firstMatch
        if archive.waitForExistence(timeout: 1), archive.isHittable { archive.tap() }   // partial swipe: tap the revealed action
        XCTAssertFalse(button("Prova").exists, "Arquivar came from the open card, not from the row swipe")
        let undo = button("Desfazer arquivar")
        XCTAssertTrue(undo.waitForExistence(timeout: 3), "No undo after archiving")
        XCTAssertTrue(row("A galeria abre").waitForNonExistence(timeout: 2), "The archived row must leave the list")
        XCTAssertGreaterThanOrEqual(undo.frame.height, 44)
        undo.tap()
        XCTAssertTrue(row("A galeria abre").waitForExistence(timeout: 3), "Desfazer did not bring the row back")
        XCTAssertTrue(undo.waitForNonExistence(timeout: 3))
    }

    func testSwipeRightOnADecisionOpensItsReviewOnly() {
        launch()
        let title = app.staticTexts["Publicar a versão 2.4 agora?"].firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        title.swipeRight(velocity: .fast)
        XCTAssertFalse(button("Prova").exists, "A swipe must not open the card")
        let choice = app.buttons.matching(NSPredicate(format: "label == 'Publicar'")).allElementsBoundByIndex
            .first { $0.frame.minX < 120 && $0.isHittable }
        if !decisionSheet.exists {
            XCTAssertNotNil(choice, "Swipe right must reveal the main choice at the leading edge")
            choice?.tap()
        }
        XCTAssertTrue(decisionSheet.waitForExistence(timeout: 3), "Swipe right must open the review")
    }

    func testOpenCardKeepsArquivarUnderTheThumbAndPagesSideways() {
        launch()
        let update = row("A galeria abre")
        XCTAssertTrue(update.waitForExistence(timeout: 5))
        update.tap()
        let archive = button("Arquivar")
        XCTAssertTrue(archive.waitForExistence(timeout: 3), "Arquivar must be in the open card's bar")
        XCTAssertTrue(archive.isHittable)
        let height = app.windows.firstMatch.frame.height
        XCTAssertGreaterThan(archive.frame.minY, height * 0.8, "Arquivar must sit in the bottom fifth")
        XCTAssertGreaterThanOrEqual(archive.frame.height, 44)
        let position = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Item '")).firstMatch
        let before = position.label
        app.swipeLeft()
        sleep(1)
        XCTAssertNotEqual(position.label, before, "Swiping sideways must move to the next item")
        archive.tap()
        XCTAssertTrue(button("Desfazer arquivar").waitForExistence(timeout: 3))
        XCTAssertTrue(button("Arquivar").exists, "The reader stays open on the neighbor after archiving")
    }

    /// An open decision asks once before archiving, and is never impossible to archive.
    func testOpenDecisionArquivarAsksFirstAndNeverBlocks() {
        launch(["-VetoScreen", "card"])
        let archive = button("Arquivar")
        XCTAssertTrue(archive.waitForExistence(timeout: 5))
        archive.tap()
        let back = button("Voltar e decidir")
        XCTAssertTrue(back.waitForExistence(timeout: 3), "Arquivar on an open decision must ask first")
        back.tap()
        XCTAssertTrue(button("Publicar").waitForExistence(timeout: 2), "Voltar e decidir keeps the open decision")
        archive.tap()
        let anyway = button("Arquivar mesmo assim")
        XCTAssertTrue(anyway.waitForExistence(timeout: 3))
        anyway.tap()
        XCTAssertTrue(button("Desfazer arquivar").waitForExistence(timeout: 3), "Confirmed archive must go through")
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
        button("Tentar de novo").tap()
        XCTAssertTrue(origin.waitForExistence(timeout: 3))
        XCTAssertEqual(origin.value as? String, "https://mac.exemplo.com")
    }
}

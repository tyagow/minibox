import XCTest

// A · Manchete on the iPhone: the open card, its swipe-up questions, the fixed bottom band and the composer's
// context. Fixtures only (-VetoFixtures), invented content.
final class VetoHeadlineUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
    }

    private func launch(_ extra: [String] = []) {
        app = XCUIApplication()
        app.launchArguments = ["-VetoFixtures"] + extra
        app.launch()
    }

    private func any(beginningWith prefix: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH[c] %@", prefix)).firstMatch
    }

    private func reachable(_ label: String) -> XCUIElement? {
        app.buttons.matching(NSPredicate(format: "label == %@", label)).allElementsBoundByIndex.first { $0.isHittable }
    }

    private var height: CGFloat { app.windows.firstMatch.frame.height }

    /// A thumb flick on an element: 100 pt, fast. XCUI's swipeUp() is too abrupt to count as one.
    private func flick(_ element: XCUIElement, up: Bool) {
        let middle = element.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let start = middle.withOffset(CGVector(dx: 0, dy: up ? 50 : -50))
        start.press(forDuration: 0.02, thenDragTo: start.withOffset(CGVector(dx: 0, dy: up ? -100 : 100)),
                    withVelocity: .fast, thenHoldForDuration: 0)
    }

    func testOpenDecisionReadsAsAHeadlineAndPagesItsQuestionsUp() {
        launch(["-VetoScreen", "card"])
        let first = any(beginningWith: "Pergunta 1 de 3")
        XCTAssertTrue(first.waitForExistence(timeout: 5), "No question pager on the open decision")
        XCTAssertTrue(any(beginningWith: "Testes: 212 de 212").exists, "The ratio ring is missing")
        flick(first, up: true)
        XCTAssertTrue(any(beginningWith: "Pergunta 2 de 3").waitForExistence(timeout: 3), "A flick up did not move to question 2")
        flick(any(beginningWith: "Pergunta 2 de 3"), up: true)
        XCTAssertTrue(any(beginningWith: "Pergunta 3 de 3").waitForExistence(timeout: 3), "A flick up did not move to question 3")
        flick(any(beginningWith: "Pergunta 3 de 3"), up: false)
        XCTAssertTrue(any(beginningWith: "Pergunta 2 de 3").waitForExistence(timeout: 3), "A flick down did not go back")
        let item = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Item '")).firstMatch
        XCTAssertEqual(item.label, "Item 1 de 7", "Flicking questions must not leave the card")
        // A sideways swipe that starts on the question card still moves to the next card.
        any(beginningWith: "Pergunta 2 de 3").swipeLeft()
        XCTAssertTrue(app.staticTexts["Item 2 de 7"].waitForExistence(timeout: 3), "Sideways swipe on the questions must page cards")
    }

    func testDecisionButtonsSitAboveTheToolsAtTheBottom() {
        launch(["-VetoScreen", "card"])
        XCTAssertTrue(app.buttons["Prova"].waitForExistence(timeout: 5))
        guard let publish = reachable("Publicar"), let wait = reachable("Esperar"),
              let proof = reachable("Prova"), let archive = reachable("Arquivar") else {
            return XCTFail("The bottom band is incomplete")
        }
        XCTAssertGreaterThan(publish.frame.minY, height * 0.6, "Decision buttons must sit under the thumb")
        // One full-width primary, the other choices in the row below it.
        XCTAssertLessThanOrEqual(publish.frame.maxY, wait.frame.minY, "Esperar goes under the primary choice")
        XCTAssertLessThan(wait.frame.maxY, proof.frame.minY, "Decision buttons go above Prova · Ouvir · Perguntar · Arquivar")
        XCTAssertEqual(archive.frame.midY, proof.frame.midY, accuracy: 2, "On a decision Arquivar stays in the tools row")
        XCTAssertGreaterThanOrEqual(publish.frame.height, 52)
    }

    func testPlainUpdateMakesArquivarTheMainButton() {
        launch(["-VetoScreen", "update"])
        XCTAssertTrue(app.buttons["Prova"].waitForExistence(timeout: 5))
        guard let archive = reachable("Arquivar"), let proof = reachable("Prova") else { return XCTFail("No Arquivar") }
        XCTAssertGreaterThan(archive.frame.width, app.windows.firstMatch.frame.width * 0.6, "Arquivar must be the wide main button")
        XCTAssertLessThan(archive.frame.maxY, proof.frame.minY, "The main button sits above the tools")
        XCTAssertGreaterThan(archive.frame.minY, height * 0.7)
        XCTAssertNil(reachable("Publicar"), "A plain update has no decision buttons")
        XCTAssertTrue(any(beginningWith: "Pergunta 1 de 3").exists, "The update keeps the same question pager")
    }

    func testDecisionRisesAsAShortSheetOverTheCard() {
        launch(["-VetoScreen", "card"])
        guard app.buttons["Publicar"].waitForExistence(timeout: 5), let publish = reachable("Publicar") else {
            return XCTFail("No Publicar")
        }
        publish.tap()
        let chip = app.staticTexts["Sua decisão"].firstMatch
        XCTAssertTrue(chip.waitForExistence(timeout: 3))
        XCTAssertGreaterThan(chip.frame.minY, height * 0.25, "The decision rises from the bottom, it is not a full screen")
        XCTAssertTrue(any(beginningWith: "Acontece").exists && any(beginningWith: "Se der errado").exists)
        reachable("Fechar")?.tap()
        XCTAssertTrue(chip.waitForNonExistence(timeout: 3))
        XCTAssertNotNil(reachable("Prova"), "Closing the sheet returns to the open card")
    }

    /// f13: a question typed about one card must not stay in the composer once the user acts on another.
    func testComposerDraftDoesNotTravelToAnotherCard() {
        launch()
        let field = app.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        app.typeText("Qual o risco de publicar?")
        XCTAssertTrue(app.staticTexts["Sobre Publicar a versão 2.4 agora?"].waitForExistence(timeout: 2))
        app.staticTexts["Apagar a tabela antiga de pedidos?"].firstMatch.tap()   // act on another row, above the keyboard
        XCTAssertTrue(app.buttons["Prova"].waitForExistence(timeout: 3))
        app.buttons["Veto"].firstMatch.tap()
        XCTAssertTrue(field.waitForExistence(timeout: 3))
        XCTAssertNotEqual(field.value as? String, "Qual o risco de publicar?", "The draft followed the user to another card")
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Sobre '")).firstMatch.exists,
                       "A stale \"Sobre …\" line is still above the composer")
    }
}

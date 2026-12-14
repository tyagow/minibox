import XCTest

/// Review tool, not a check: walks every screen and writes PNGs. Skipped unless the runner sets
/// TEST_RUNNER_W10X_SHOTS=<folder> (and TEST_RUNNER_W10X_TOUR=fixtures|real). `real` expects the simulator
/// seeded by `MobileRealStateSeed` (paired, Mac unreachable, agent-style board).
final class VetoScreenshotTour: XCTestCase {
    private var app: XCUIApplication!
    private var folder = ""
    private var prefix = ""

    private func shot(_ name: String) {
        let data = XCUIScreen.main.screenshot().pngRepresentation
        XCTAssertNoThrow(try data.write(to: URL(fileURLWithPath: "\(folder)/\(prefix)\(name).png")))
    }

    private func pause(_ seconds: UInt32 = 1) { sleep(seconds) }

    override func setUpWithError() throws {
        let env = ProcessInfo.processInfo.environment
        folder = env["W10X_SHOTS"] ?? ""
        prefix = env["W10X_PREFIX"] ?? ""
        try XCTSkipIf(folder.isEmpty, "Set TEST_RUNNER_W10X_SHOTS to take screenshots")
        continueAfterFailure = true
    }

    func testTour() throws {
        let mode = ProcessInfo.processInfo.environment["W10X_TOUR"] ?? "fixtures"
        app = XCUIApplication()
        app.launchArguments = mode == "fixtures" ? ["-VetoFixtures"] : []
        app.launch()
        pause(3)
        mode == "fixtures" ? fixtureTour() : realTour()
    }

    private func fixtureTour() {
        shot("f01-lista")
        app.buttons["Publicar"].firstMatch.tap(); pause(2)
        shot("f02-decidir-sheet")
        app.buttons["Fechar"].firstMatch.tap(); pause(1)
        app.buttons["Buscar"].tap(); pause(1)
        shot("f03-busca")
        app.buttons["Fechar busca"].tap(); pause(1)
        app.buttons["Veto, fila e ajustes"].tap(); pause(1)
        shot("f04-menu-veto")
        app.buttons["Ajustes"].firstMatch.tap(); pause(2)
        shot("f05-ajustes")
        app.buttons["Fechar"].firstMatch.tap(); pause(1)
        app.textFields.firstMatch.tap(); pause(2)
        shot("f06-composer-teclado")
        app.typeText("Qual o risco de publicar?"); pause(1)
        shot("f07-composer-digitado")
        app.swipeDown(); pause(1)
        let chat = app.buttons["Abrir conversa privada"]
        if chat.exists { chat.tap(); pause(2); shot("f08-conversa-privada"); app.buttons["Fechar"].firstMatch.tap(); pause(1) }
        let mic = app.buttons["Ditar pergunta"]
        if mic.exists { mic.press(forDuration: 1.5); pause(1); shot("f09-voz") }
        dismissAlerts()
        app.staticTexts["Escolher a capa do filme?"].firstMatch.tap(); pause(2)
        shot("f10-card-revisar")
        app.buttons["Veto"].firstMatch.tap(); pause(1)
        app.staticTexts["Apagar a tabela antiga de pedidos?"].firstMatch.tap(); pause(2)
        shot("f11-card-responder")
        app.buttons["Responder"].firstMatch.tap(); pause(2)
        shot("f12-responder-sheet")
        app.buttons["Fechar"].firstMatch.tap(); pause(1)
        app.buttons["Veto"].firstMatch.tap(); pause(1)
        let update = app.buttons.matching(NSPredicate(format: "label CONTAINS 'A galeria abre'")).firstMatch
        update.swipeLeft(velocity: .fast)   // partial swipe: reveals Arquivar without committing
        pause(1)
        shot("f13-swipe-arquivar")
        closeRevealedSwipe()
        let decision = app.staticTexts["Escolher a capa do filme?"].firstMatch
        decision.swipeRight(velocity: .fast)   // partial swipe: reveals the main choice
        pause(1)
        shot("f14-swipe-acao")
        closeRevealedSwipe()
        update.tap(); pause(2)
        shot("f15-card-atualizacao")
        app.buttons["Arquivar"].firstMatch.tap(); pause(1)
        shot("f16-arquivado-desfazer")
        app.buttons["Desfazer arquivar"].firstMatch.tap(); pause(1)
        app.buttons["Veto"].firstMatch.tap(); pause(1)
        app.buttons["Foco"].firstMatch.tap(); pause(2)
        shot("f17-foco")
        app.buttons["Lista"].firstMatch.tap(); pause(1)
        app.buttons["Veto, fila e ajustes"].tap(); pause(1)
        app.buttons["Ajustes"].firstMatch.tap(); pause(2)
        app.buttons["Fosco"].firstMatch.tap(); pause(1)
        shot("f18-ajustes-vidro")
        app.buttons["Vidro"].firstMatch.tap(); pause(1)
        app.buttons["Fechar"].firstMatch.tap(); pause(1)
    }

    /// Taps the screen title, which closes a revealed row swipe without opening a card.
    private func closeRevealedSwipe() {
        let title = app.staticTexts["Radar"].firstMatch
        if title.exists { title.tap() } else { app.navigationBars.firstMatch.tap() }
        pause(1)
    }

    private func realTour() {
        shot("r01-offline-banner")
        XCTAssertFalse(app.buttons["Fechar aviso"].exists)
        pause(1)
        shot("r02-offline-sem-banner")
        app.swipeUp(); pause(1)
        shot("r03-lista-rolada")
        app.swipeUp(); pause(1)
        shot("r04-lista-fim")
        app.swipeDown(); app.swipeDown(); app.swipeDown(); pause(1)
        app.staticTexts["Publicar a versão 2.4 agora?"].firstMatch.tap(); pause(3)
        shot("r05-card-aberto")
        app.buttons["Ler tudo"].firstMatch.tap(); pause(1)
        shot("r05b-leitura")
        app.buttons["Fechar"].firstMatch.tap(); pause(1)
        app.swipeUp(); pause(1)
        shot("r06-card-rolado")
        app.swipeUp(); pause(1)
        shot("r07-card-fim")
        app.buttons["Prova"].firstMatch.tap(); pause(2)
        shot("r09-prova-sheet")
        app.buttons["Fechar"].firstMatch.tap(); pause(1)
        app.buttons["Publicar"].firstMatch.tap(); pause(2)
        shot("r10-decidir-offline")
        app.buttons["Fechar"].firstMatch.tap(); pause(1)
        app.buttons["Veto"].firstMatch.tap(); pause(1)
        app.buttons["Foco"].firstMatch.tap(); pause(2)
        shot("r11-foco")
    }

    private func dismissAlerts() {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        for label in ["Não Permitir", "Don’t Allow", "OK", "Permitir", "Allow"] {
            let button = springboard.alerts.buttons[label]
            if button.exists { shot("f09b-permissao"); button.tap(); pause(1) }
        }
    }
}

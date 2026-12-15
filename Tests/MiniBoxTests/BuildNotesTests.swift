import Foundation
import MiniBoxCore
import Testing

@Suite("Builds do Veto")
struct BuildNotesTests {
    @Test("Reads each build's changes and test steps, newest first, and skips the empty next build")
    func parsesEntries() {
        let notes = MiniBoxBuildNotes.parse("""
        # Builds do Veto

        1. Uma regra numerada fora de um build.

        ## Próximo build

        ### O que mudou

        ### Como testar

        ## Build 452 · 15/12/2026 08:23

        ### O que mudou

        - Cards **animados** no `Radar`.

        ### Como testar

        1. Abra o relatório.
        2. Clique em Passos.

        ## Build 469 · 15/12/2026 09:46

        ### O que mudou

        - Teclas 1 a 5.

        ## Build 470 · 15/12/2026 10:00

        ### O que mudou

        ### Como testar
        """)
        #expect(notes.map(\.build) == [469, 452])
        #expect(notes[1] == MiniBoxBuildNote(build: 452, date: "15/12/2026 08:23",
                                             changes: ["Cards animados no Radar."],
                                             steps: ["Abra o relatório.", "Clique em Passos."]))
        #expect(notes[0].steps.isEmpty)
    }

    @Test("The repository's BUILDS.md parses and every entry says how to test")
    func repositoryFile() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("docs/BUILDS.md")
        let notes = MiniBoxBuildNotes.parse(try String(contentsOf: url, encoding: .utf8))
        #expect(!notes.isEmpty)
        for note in notes {
            #expect(!note.changes.isEmpty, "Build \(note.build) has no changes")
            #expect(!note.steps.isEmpty, "Build \(note.build) has no test steps")
        }
    }
}

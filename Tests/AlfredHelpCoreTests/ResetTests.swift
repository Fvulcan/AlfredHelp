import Testing
import Foundation
@testable import AlfredHelpCore

/// Sammelt Werte aus nebenläufigen Aufgaben ein.
private final class Box: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [String] = []
    func add(_ item: String) { lock.withLock { items.append(item) } }
    func all() -> [String] { lock.withLock { items } }
}

@Suite("Serielle Warteschlange")
struct SerialQueueTests {

    @Test("Arbeit läuft in der Reihenfolge des Einstellens")
    func keepsOrder() async {
        let queue = SerialQueue()
        let box = Box()
        for name in ["A", "B", "C"] {
            await queue.enqueue {
                try? await Task.sleep(for: .milliseconds(20))
                box.add(name)
            }
        }
        await queue.drain()
        #expect(box.all() == ["A", "B", "C"])
    }

    @Test("cancelAll stoppt auch die laufende und die wartende Arbeit")
    func cancelAllStopsEverything() async {
        // Genau das war beim „Gespräch zurücksetzen“ kaputt: cancelAll brach
        // nur die zuletzt eingestellte Aufgabe ab. Die laufende Übersetzung
        // lief zu Ende, die nächste startete danach noch – und weil `tail`
        // dabei auf nil ging, liefen sie zusätzlich parallel zu den
        // Übersetzungen des neuen Gesprächs auf derselben GPU.
        let queue = SerialQueue()
        let box = Box()

        await queue.enqueue {
            box.add("A-start")
            try? await Task.sleep(for: .milliseconds(400))
            if Task.isCancelled { box.add("A-abgebrochen"); return }
            box.add("A-fertig")
        }
        await queue.enqueue { box.add("B-gelaufen") }
        await queue.enqueue { box.add("C-gelaufen") }

        try? await Task.sleep(for: .milliseconds(80))   // A läuft jetzt
        await queue.cancelAll()
        try? await Task.sleep(for: .milliseconds(700))  // reichlich Zeit für B und C

        let seen = box.all()
        #expect(seen.contains("A-start"))
        #expect(!seen.contains("A-fertig"), "Laufende Arbeit wurde nicht abgebrochen")
        #expect(!seen.contains("B-gelaufen"), "Wartende Arbeit lief trotz cancelAll")
        #expect(!seen.contains("C-gelaufen"), "Wartende Arbeit lief trotz cancelAll")
    }

    @Test("Nach cancelAll nimmt die Warteschlange normal wieder auf")
    func resumesAfterCancel() async {
        let queue = SerialQueue()
        let box = Box()
        await queue.enqueue { try? await Task.sleep(for: .milliseconds(200)) }
        await queue.cancelAll()
        await queue.enqueue { box.add("neu") }
        await queue.drain()
        #expect(box.all() == ["neu"])
    }
}

@Suite("Gespräch zurücksetzen")
struct ConversationResetTests {

    private func makePipeline() -> AssistantPipeline {
        var settings = AppSettings()
        settings.translationEnabled = false
        settings.autoAnswerEnabled = false
        settings.qualityModel = "testmodell"
        settings.fastModel = ""
        return AssistantPipeline(client: OllamaClient(), settings: settings)
    }

    @Test("Nach dem Zurücksetzen läuft die Transkription weiter")
    func keepsTranscribingAfterReset() async {
        let pipeline = makePipeline()
        let box = Box()
        await pipeline.setEmitter { event in
            if case .utteranceAdded(let utterance) = event { box.add(utterance.original) }
        }

        await pipeline.ingest(Utterance(source: .system, original: "vorher", startSeconds: 0, endSeconds: 1))
        await pipeline.reset()
        await pipeline.ingest(Utterance(source: .system, original: "nachher", startSeconds: 0, endSeconds: 1))
        await pipeline.ingest(Utterance(source: .system, original: "und weiter", startSeconds: 0, endSeconds: 1))

        #expect(box.all() == ["vorher", "nachher", "und weiter"])
    }

    @Test("Das Gedächtnis behält nur, was nach dem Zurücksetzen kam")
    func memoryStartsOver() async {
        let pipeline = makePipeline()
        await pipeline.ingest(Utterance(source: .system, original: "altes Thema", startSeconds: 0, endSeconds: 1))
        await pipeline.reset()
        await pipeline.ingest(Utterance(source: .system, original: "neues Thema", startSeconds: 0, endSeconds: 1))

        let transcript = await pipeline.transcript()
        #expect(transcript.map(\.original) == ["neues Thema"])
    }

    @Test("Eine angeklickte Äußerung nach dem Zurücksetzen bleibt beantwortbar")
    func manualAnswerWorksAfterReset() async {
        let pipeline = makePipeline()
        let box = Box()
        await pipeline.setEmitter { event in
            if case .answerStarted(let card) = event { box.add("antwort:\(card.question)") }
        }
        await pipeline.reset()
        let utterance = Utterance(
            source: .system, original: "Wie lange dauert das", startSeconds: 0, endSeconds: 1
        )
        await pipeline.ingest(utterance)
        await pipeline.answer(utteranceID: utterance.id)

        #expect(box.all() == ["antwort:Wie lange dauert das"])
    }
}

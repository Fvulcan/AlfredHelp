import Testing
import Foundation
@testable import AlfredHelpCore

@Suite("Utterance-Zusammenbau")
struct AssemblerTests {

    private func event(_ text: String, at time: Double = 0, capturedAt: Double = 0) -> TranscriptEvent {
        TranscriptEvent(
            source: .system,
            text: text,
            isFinal: true,
            startSeconds: time,
            endSeconds: time + 1,
            confidence: 0.9,
            capturedAt: capturedAt
        )
    }

    @Test("Gibt vollständige Sätze sofort heraus")
    func emitsCompleteSentences() {
        let assembler = UtteranceAssembler(source: .system)
        let produced = assembler.append(event("How long does the reindex take? I mean roughly"))
        #expect(produced.count == 1)
        #expect(produced.first?.original == "How long does the reindex take?")
        #expect(assembler.pendingText == "I mean roughly")
    }

    @Test("Setzt Teilergebnisse über mehrere Events zusammen")
    func joinsAcrossEvents() {
        let assembler = UtteranceAssembler(source: .system)
        #expect(assembler.append(event("Der Rollout ist")).isEmpty)
        let produced = assembler.append(event("für März geplant."))
        #expect(produced.count == 1)
        #expect(produced.first?.original == "Der Rollout ist für März geplant.")
    }

    @Test("Zwischenergebnisse werden ignoriert")
    func ignoresVolatile() {
        let assembler = UtteranceAssembler(source: .system)
        let volatileEvent = TranscriptEvent(
            source: .system, text: "halb fertig", isFinal: false,
            startSeconds: 0, endSeconds: 1, confidence: nil
        )
        #expect(assembler.append(volatileEvent).isEmpty)
        #expect(assembler.pendingText.isEmpty)
    }

    @Test("Gibt nach Sprechpause auch ohne Satzzeichen heraus")
    func flushesOnSilence() {
        var options = UtteranceAssembler.Options()
        options.silenceFlushSeconds = 0.5
        let assembler = UtteranceAssembler(source: .system, options: options)
        _ = assembler.append(event("kein Satzzeichen hier", capturedAt: 100))

        #expect(assembler.flushIfIdle(now: 100.2) == nil)
        let flushed = assembler.flushIfIdle(now: 100.8)
        #expect(flushed?.original == "kein Satzzeichen hier")
        #expect(assembler.pendingText.isEmpty)
    }

    @Test("Sehr lange Fragmente werden nicht endlos gepuffert")
    func flushesOnLength() {
        var options = UtteranceAssembler.Options()
        options.maxPendingCharacters = 40
        let assembler = UtteranceAssembler(source: .system, options: options)
        let produced = assembler.append(
            event("das ist ein sehr langer fragmentierter Redefluss ohne jedes Satzzeichen")
        )
        #expect(produced.count == 1)
        #expect(assembler.pendingText.isEmpty)
    }
}

@Suite("JSON-Auswertung")
struct JSONTests {

    @Test("Findet das Objekt in umgebendem Text")
    func extractsEmbedded() {
        let data = ConversationMemory.extractJSON(from: "Hier: {\"frage\": true} – fertig")
        #expect(data != nil)
        let object = (try? JSONSerialization.jsonObject(with: data!)) as? [String: Any]
        #expect((object?["frage"] as? Bool) == true)
    }

    @Test("Verschachtelte Objekte werden vollständig gelesen")
    func extractsNested() {
        let text = "{\"a\": {\"b\": 1}, \"c\": \"}\"}"
        let data = ConversationMemory.extractJSON(from: text)
        #expect(data != nil)
        let object = (try? JSONSerialization.jsonObject(with: data!)) as? [String: Any]
        #expect((object?["c"] as? String) == "}")
    }

    @Test("Zusammenfassung wird korrekt gelesen")
    func parsesSummary() {
        let snapshot = ConversationMemory.parseSummary("""
        {"zusammenfassung":"Es geht um die Migration.",
         "kernpunkte":["Rollout im März","Freigabe fehlt"],
         "offene_punkte":["Wer macht die Abnahme?"]}
        """)
        #expect(snapshot?.summary == "Es geht um die Migration.")
        #expect(snapshot?.keyPoints.count == 2)
        #expect(snapshot?.openPoints == ["Wer macht die Abnahme?"])
    }

    @Test("Status wird im Teilstrom am ersten Buchstaben erkannt")
    func readsEarlyStatus() {
        #expect(QuestionClassifier.earlyDecision(in: "{\"status\": \"") == nil)
        #expect(QuestionClassifier.earlyDecision(in: "{\"status\": \"f") == true)
        #expect(QuestionClassifier.earlyDecision(in: "{\"status\":\"frage\",\"eig") == true)
        #expect(QuestionClassifier.earlyDecision(in: "{\"status\": \"k") == false)
        #expect(QuestionClassifier.earlyDecision(in: "{\"status\":\"unvoll") == false)
        #expect(QuestionClassifier.earlyDecision(in: "{\"eigen") == nil)
    }

    @Test("Vollständige Klassifikator-Antwort wird geparst")
    func parsesVerdict() {
        #expect(QuestionClassifier.parse(
            "{\"status\":\"frage\",\"eigenstaendig\":\"Warum wurde das so entschieden?\"}"
        ) == .question(standalone: "Warum wurde das so entschieden?"))
        #expect(QuestionClassifier.parse(
            "{\"status\":\"keine_frage\",\"eigenstaendig\":\"\"}"
        ) == .notQuestion)
        #expect(QuestionClassifier.parse(
            "{\"status\":\"unvollstaendig\",\"eigenstaendig\":\"\"}"
        ) == .incomplete)
    }
}

@Suite("Manuelle Antwort auf angeklickte Äußerung")
struct ManualAnswerTests {

    /// Sammelt Pipeline-Ereignisse threadsicher ein.
    private final class EventBox: @unchecked Sendable {
        private let lock = NSLock()
        private var events: [PipelineEvent] = []
        func add(_ event: PipelineEvent) { lock.withLock { events.append(event) } }
        func all() -> [PipelineEvent] { lock.withLock { events } }
    }

    private func makePipeline(qualityModel: String) async -> (AssistantPipeline, EventBox) {
        var settings = AppSettings()
        settings.autoAnswerEnabled = false      // die Erkennung hat nichts bemerkt
        settings.translationEnabled = false
        settings.qualityModel = qualityModel
        settings.fastModel = ""
        let pipeline = AssistantPipeline(client: OllamaClient(), settings: settings)
        let box = EventBox()
        await pipeline.setEmitter { box.add($0) }
        return (pipeline, box)
    }

    @Test("Klick startet die Antwort ohne Frageerkennung")
    func clickStartsAnswer() async {
        // Ein erfundener Modellname: entscheidend ist, dass die Antwortkarte
        // sofort erscheint – nicht, ob die Generierung danach gelingt.
        let (pipeline, box) = await makePipeline(qualityModel: "testmodell")
        let utterance = Utterance(
            source: .system,
            original: "Der Rollout ist übrigens erst am Freitag.",
            startSeconds: 0, endSeconds: 1
        )
        await pipeline.ingest(utterance)
        await pipeline.answer(utteranceID: utterance.id)

        let started = box.all().compactMap { event -> AnswerCard? in
            if case .answerStarted(let card) = event { return card }
            return nil
        }
        #expect(started.count == 1)
        #expect(started.first?.id == utterance.id)
        #expect(started.first?.question == utterance.original)
        #expect(started.first?.wasManuallyTriggered == true)
    }

    @Test("Ohne Antwortmodell gibt es eine klare Fehlermeldung")
    func missingModelFailsLoudly() async {
        let (pipeline, box) = await makePipeline(qualityModel: "")
        let utterance = Utterance(
            source: .system, original: "Passt das für euch",
            startSeconds: 0, endSeconds: 1
        )
        await pipeline.ingest(utterance)
        await pipeline.answer(utteranceID: utterance.id)

        let sawFailure = box.all().contains {
            if case .failure = $0 { return true } else { return false }
        }
        #expect(sawFailure)
    }

    @Test("Unbekannte Äußerung wird benannt statt ignoriert")
    func unknownUtteranceIsReported() async {
        let (pipeline, box) = await makePipeline(qualityModel: "testmodell")
        await pipeline.answer(utteranceID: UUID())

        let sawNotice = box.all().contains {
            if case .notice = $0 { return true } else { return false }
        }
        #expect(sawNotice)
        #expect(!box.all().contains {
            if case .answerStarted = $0 { return true } else { return false }
        })
    }
}

@Suite("Gesprächsgedächtnis")
struct MemoryTests {

    private func utterance(_ text: String, source: AudioSourceKind = .system) -> Utterance {
        Utterance(source: source, original: text, startSeconds: 0, endSeconds: 1)
    }

    @Test("Kürzt den Verlauf auf das Token-Budget")
    func respectsBudget() async {
        let memory = ConversationMemory(client: OllamaClient())
        for index in 0..<20 {
            await memory.add(utterance("Wortmeldung Nummer \(index) mit etwas Text dahinter"))
        }
        let short = await memory.recentTranscript(turns: 20, tokenBudget: 40)
        let long = await memory.recentTranscript(turns: 20, tokenBudget: 4000)
        #expect(short.count < long.count)
        #expect(short.contains("Nummer 19"))
    }

    @Test("Übersetzungskontext bleibt kurz")
    func translationContextIsBounded() async {
        let memory = ConversationMemory(client: OllamaClient())
        for index in 0..<10 {
            await memory.add(utterance(String(repeating: "x", count: 120) + "\(index)"))
        }
        let context = await memory.translationContext(maxCharacters: 300)
        #expect(context.count <= 300)
    }

    @Test("Promptdarstellung enthält alle Abschnitte")
    func rendersPrompt() {
        var snapshot = MemorySnapshot()
        snapshot.summary = "Migration des Kundenportals."
        snapshot.keyPoints = ["Rollout im März"]
        snapshot.openPoints = ["Freigabe der Rechtsabteilung"]
        let text = snapshot.promptText
        #expect(text.contains("Migration"))
        #expect(text.contains("Kernpunkte:"))
        #expect(text.contains("Offen:"))
    }
}

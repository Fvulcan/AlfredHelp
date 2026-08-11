import Testing
import Foundation
@testable import AlfredHelpCore

/// Loads `Benchmarks/frageerkennung.json` – the single labelled dataset both
/// benchmark stages share.
struct QuestionDataset {
    struct Example: Decodable {
        let text: String
        let kontext: String
        let lang: String
        let label: String       // frage | keine | unvollstaendig
        let kategorie: String
    }

    struct File: Decodable {
        let beispiele: [Example]
    }

    static func load() throws -> [Example] {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()   // AlfredHelpCoreTests
            .deletingLastPathComponent()   // Tests
            .deletingLastPathComponent()   // Paketwurzel
            .appendingPathComponent("Benchmarks/frageerkennung.json")
        let data = try Data(contentsOf: url)
        return try JSONDecoder().decode(File.self, from: data).beispiele
    }
}

/// Stage-1 benchmark: pure heuristic, runs on every `swift test`.
///
/// What must hold:
/// - The immediate-answer tier (confidence ≥ 0.95) must never fire on a
///   non-question: those answers appear before any model can veto them.
/// - Real questions must not be dropped below the gate (< 0.35), because
///   nothing downstream ever sees them again.
@Suite("Frageerkennung – Heuristik-Benchmark")
struct HeuristicBenchmarkTests {

    private static let gate = 0.35
    private static let shortcut = 0.95

    @Test("Konfusionsmatrix und Schwellen")
    func benchmark() throws {
        let examples = try QuestionDataset.load()
        #expect(examples.count >= 100)

        var immediateFalsePositives: [String] = []
        var droppedQuestions: [String] = []
        var incompleteAsQuestion: [String] = []
        var counts: [String: [String: Int]] = [:]   // label -> predicted tier -> n

        for example in examples {
            let assessment = TextUtilities.assessQuestion(example.text)
            let tier: String
            switch assessment {
            case .notQuestion:
                tier = "keine"
            case .incomplete:
                tier = "unvollstaendig"
            case .question(let confidence):
                if confidence >= Self.shortcut { tier = "sofort" }
                else if confidence >= Self.gate { tier = "pruefen" }
                else { tier = "keine" }
            }
            counts[example.label, default: [:]][tier, default: 0] += 1

            if example.label == "keine" && tier == "sofort" {
                immediateFalsePositives.append(example.text)
            }
            if example.label == "frage" && (tier == "keine" || tier == "unvollstaendig") {
                droppedQuestions.append(example.text)
            }
            if example.label == "unvollstaendig" && (tier == "sofort" || tier == "pruefen") {
                incompleteAsQuestion.append(example.text)
            }
        }

        // Report for the transcript.
        print("── Heuristik-Konfusion (Zeile = Goldlabel) ──")
        for label in ["frage", "keine", "unvollstaendig"] {
            let row = counts[label] ?? [:]
            print(String(
                format: "%-14@ sofort:%3d  pruefen:%3d  keine:%3d  unvollst.:%3d",
                label as NSString,
                row["sofort"] ?? 0, row["pruefen"] ?? 0,
                row["keine"] ?? 0, row["unvollstaendig"] ?? 0
            ))
        }
        if !immediateFalsePositives.isEmpty {
            print("Sofort-FPs: \(immediateFalsePositives)")
        }
        if !droppedQuestions.isEmpty {
            print("Verlorene Fragen: \(droppedQuestions)")
        }
        if !incompleteAsQuestion.isEmpty {
            print("Fragmente als Frage: \(incompleteAsQuestion)")
        }

        // Hard requirements.
        #expect(immediateFalsePositives.isEmpty,
                "Nicht-Fragen dürfen nie die Sofort-Stufe erreichen")
        #expect(incompleteAsQuestion.isEmpty,
                "Fragmente dürfen keine Antwort auslösen")

        let questionTotal = examples.filter { $0.label == "frage" }.count
        let dropped = droppedQuestions.count
        let gateRecall = Double(questionTotal - dropped) / Double(questionTotal)
        print(String(format: "Gate-Recall (Fragen, die Stufe 1 überleben): %.3f", gateRecall))
        #expect(gateRecall >= 0.95, "Zu viele Fragen fallen unter die Prüfschwelle")
    }

    @Test("Fragment-Erkennung fürs längere Warten im Assembler")
    func fragmentDetection() throws {
        let examples = try QuestionDataset.load().filter { $0.label == "unvollstaendig" }
        var missed: [String] = []
        for example in examples where !TextUtilities.endsIncomplete(example.text) {
            missed.append(example.text)
        }
        if !missed.isEmpty { print("Nicht als unvollständig erkannt: \(missed)") }
        #expect(Double(missed.count) / Double(examples.count) <= 0.2)
    }
}

/// Stage-2 benchmark: the full shipped decision path including gemma3:4b.
/// Slow (one model call per mid-confidence example), therefore opt-in:
///
///     ALFREDHELP_LLM_BENCH=1 swift test --filter VollerPfad
///
/// Measures precision, recall, false positives/negatives and the decision
/// latency after end of sentence, then writes `Benchmarks/frage_report.txt`.
@Suite("Frageerkennung – VollerPfad")
struct FullPathBenchmarkTests {

    @Test("Precision, Recall und Latenz mit lokalem Modell")
    func fullPath() async throws {
        guard ProcessInfo.processInfo.environment["ALFREDHELP_LLM_BENCH"] == "1" else {
            return   // opt-in only
        }
        let client = OllamaClient()
        // Vergleichbar machen: das zu prüfende Hilfsmodell ist einstellbar.
        let model = ProcessInfo.processInfo.environment["ALFREDHELP_FAST_MODEL"] ?? "gemma3:4b"
        guard await client.isReachable() else {
            Issue.record("Ollama nicht erreichbar")
            return
        }
        _ = try? await client.chat(
            model: model,
            messages: [.system("Antworte mit OK."), .user("Bereit?")],
            options: GenerationOptions(temperature: 0, numPredict: 4),
            think: false
        )

        let examples = try QuestionDataset.load()
        var truePositives = 0, falsePositives = 0, falseNegatives = 0, trueNegatives = 0
        var falsePositiveTexts: [String] = []
        var falseNegativeTexts: [String] = []
        var latencies: [Double] = []          // ms bis zur Entscheidung
        var immediateCount = 0, modelCount = 0

        for example in examples {
            let goldIsQuestion = example.label == "frage"
            var predictedQuestion = false
            var latency: Double = 0

            switch TextUtilities.assessQuestion(example.text) {
            case .question(let confidence) where confidence >= 0.95:
                predictedQuestion = true
                latency = 0
                immediateCount += 1

            case .question(let confidence) where confidence >= 0.35:
                modelCount += 1
                let start = Clock.now()
                let decided = DecisionBox()
                let verdict = await QuestionClassifier.classify(
                    client: client,
                    model: model,
                    context: "Gegenüber: \(example.kontext)",
                    utterance: example.text,
                    onEarlyDecision: { isQuestion in
                        decided.record(isQuestion: isQuestion, at: Clock.now())
                    }
                )
                if let early = decided.snapshot() {
                    predictedQuestion = early.isQuestion
                    latency = (early.at - start) * 1000
                } else if case .question = verdict {
                    predictedQuestion = true
                    latency = (Clock.now() - start) * 1000
                } else {
                    predictedQuestion = false
                    latency = (Clock.now() - start) * 1000
                }

            default:
                predictedQuestion = false
                latency = 0
            }

            if goldIsQuestion && predictedQuestion { truePositives += 1; latencies.append(latency) }
            if !goldIsQuestion && predictedQuestion {
                falsePositives += 1
                falsePositiveTexts.append(example.text)
            }
            if goldIsQuestion && !predictedQuestion {
                falseNegatives += 1
                falseNegativeTexts.append(example.text)
            }
            if !goldIsQuestion && !predictedQuestion { trueNegatives += 1 }
        }

        let precision = Double(truePositives) / Double(max(1, truePositives + falsePositives))
        let recall = Double(truePositives) / Double(max(1, truePositives + falseNegatives))
        let sorted = latencies.sorted()
        let median = sorted.isEmpty ? 0 : sorted[sorted.count / 2]
        let p90 = sorted.isEmpty ? 0 : sorted[min(sorted.count - 1, Int(Double(sorted.count) * 0.9))]

        var report = """
        Frageerkennung – voller Pfad (Heuristik + \(model))
        Beispiele        : \(examples.count)
        Sofort-Stufe     : \(immediateCount) (0 ms)
        Modell-Stufe     : \(modelCount)
        ─────────────────────────────────────
        Precision        : \(String(format: "%.3f", precision))
        Recall           : \(String(format: "%.3f", recall))
        False Positives  : \(falsePositives)
        False Negatives  : \(falseNegatives)
        Latenz Median    : \(String(format: "%.0f", median)) ms
        Latenz p90       : \(String(format: "%.0f", p90)) ms
        """
        if !falsePositiveTexts.isEmpty {
            report += "\n\nFP:\n" + falsePositiveTexts.map { "  · \($0)" }.joined(separator: "\n")
        }
        if !falseNegativeTexts.isEmpty {
            report += "\n\nFN:\n" + falseNegativeTexts.map { "  · \($0)" }.joined(separator: "\n")
        }
        print(report)

        let reportURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Benchmarks/frage_report.txt")
        try? report.write(to: reportURL, atomically: true, encoding: .utf8)

        #expect(precision >= 0.9)
        #expect(recall >= 0.9)
    }
}

/// Thread-safe capture of the early-decision moment.
private final class DecisionBox: @unchecked Sendable {
    private let lock = NSLock()
    private var value: (isQuestion: Bool, at: Double)?

    func record(isQuestion: Bool, at: Double) {
        lock.withLock { if value == nil { value = (isQuestion, at) } }
    }

    func snapshot() -> (isQuestion: Bool, at: Double)? {
        lock.withLock { value }
    }
}

@Suite("Frageerkennung – Pipeline-Schutz")
struct QuestionPipelineGuardTests {

    @Test("Wiederholte Frage wird als Duplikat erkannt")
    func duplicateDetection() {
        let first = AssistantPipeline.questionFingerprint(
            "Wie lange dauert eine vollständige Neuindizierung auf dem Produktivsystem?"
        )
        let repeated = AssistantPipeline.questionFingerprint(
            "Wie lange dauert eine vollständige Neuindizierung auf dem Produktivsystem"
        )
        let related = AssistantPipeline.questionFingerprint(
            "Und wie lange dauert danach der inkrementelle Lauf im Testsystem?"
        )
        #expect(AssistantPipeline.questionsSimilar(first, repeated))
        #expect(!AssistantPipeline.questionsSimilar(first, related))
    }

    @Test("Recognizer-Doppelung gilt als Duplikat, neue Kurzfrage nicht")
    func nearDuplicates() {
        let a = AssistantPipeline.questionFingerprint("What happens if all three retries fail?")
        let b = AssistantPipeline.questionFingerprint("What happens if all three retries fail")
        let c = AssistantPipeline.questionFingerprint("And what happens after a success?")
        #expect(AssistantPipeline.questionsSimilar(a, b))
        #expect(!AssistantPipeline.questionsSimilar(a, c))
    }

    @Test("Assembler hält erkennbar halbe Sätze länger zurück")
    func assemblerHoldsFragments() {
        var options = UtteranceAssembler.Options()
        options.silenceFlushSeconds = 1.0
        options.continuationFlushSeconds = 2.5
        let assembler = UtteranceAssembler(source: .system)

        _ = assembler
        let holdAssembler = UtteranceAssembler(source: .system, options: options)
        let event = TranscriptEvent(
            source: .system, text: "Wenn wir das so machen und dann", isFinal: true,
            startSeconds: 0, endSeconds: 1, confidence: nil, capturedAt: 100
        )
        _ = holdAssembler.append(event)
        // Nach 1,4 s noch nichts – das Fragment endet mitten im Gedanken.
        #expect(holdAssembler.flushIfIdle(now: 101.4) == nil)
        // Nach 2,6 s kommt es heraus.
        #expect(holdAssembler.flushIfIdle(now: 102.6) != nil)

        // Ein sauber endendes Fragment fließt weiterhin nach der kurzen Frist.
        let cleanAssembler = UtteranceAssembler(source: .system, options: options)
        let cleanEvent = TranscriptEvent(
            source: .system, text: "Das klingt nach einem guten Plan", isFinal: true,
            startSeconds: 0, endSeconds: 1, confidence: nil, capturedAt: 100
        )
        _ = cleanAssembler.append(cleanEvent)
        #expect(cleanAssembler.flushIfIdle(now: 101.2) != nil)
    }

    @Test("Selbstbeantwortete Frage im selben Redefluss löst nichts aus")
    func selfAnsweredRhetoric() {
        #expect(TextUtilities.assessQuestion(
            "Warum erzähle ich das? Weil uns genau das letztes Jahr passiert ist."
        ) == .notQuestion)
        #expect(TextUtilities.assessQuestion(
            "Why does this matter? Because every minute of downtime costs money."
        ) == .notQuestion)
        // Ohne Selbstantwort bleibt es eine Frage.
        if case .question = TextUtilities.assessQuestion("Warum ist das so?") {} else {
            Issue.record("Echte Frage verworfen")
        }
    }

    @Test("Mehrere Fragen hintereinander bleiben eine Frage")
    func multiQuestion() {
        if case .question(let confidence) = TextUtilities.assessQuestion(
            "Wie teuer ist das? Und wie lange dauert die Einführung?"
        ) {
            #expect(confidence >= 0.9)
        } else {
            Issue.record("Mehrfachfrage nicht erkannt")
        }
    }
}

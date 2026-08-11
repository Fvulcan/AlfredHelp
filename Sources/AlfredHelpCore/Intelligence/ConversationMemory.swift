import Foundation

/// What the assistant remembers about the conversation so far.
public struct MemorySnapshot: Sendable, Equatable {
    public var summary: String = ""
    public var keyPoints: [String] = []
    public var openPoints: [String] = []
    public var summarizedUtterances: Int = 0

    public init() {}

    public var isEmpty: Bool {
        summary.isEmpty && keyPoints.isEmpty && openPoints.isEmpty
    }

    /// Compact rendering for the answer prompt.
    public var promptText: String {
        var parts: [String] = []
        if !summary.isEmpty { parts.append(summary) }
        if !keyPoints.isEmpty {
            parts.append("Kernpunkte:\n" + keyPoints.map { "- \($0)" }.joined(separator: "\n"))
        }
        if !openPoints.isEmpty {
            parts.append("Offen:\n" + openPoints.map { "- \($0)" }.joined(separator: "\n"))
        }
        return parts.joined(separator: "\n\n")
    }
}

/// Keeps long conversations usable: the last turns stay verbatim, everything
/// older is folded into a rolling summary by the fast model in the background.
public actor ConversationMemory {

    private let client: OllamaClient
    private var utterances: [Utterance] = []
    private var snapshot = MemorySnapshot()
    private var summarizeTask: Task<Void, Never>?
    private var lastSummarizedIndex = 0

    public private(set) var isSummarizing = false

    public init(client: OllamaClient) {
        self.client = client
    }

    public func reset() {
        summarizeTask?.cancel()
        summarizeTask = nil
        utterances.removeAll()
        snapshot = MemorySnapshot()
        lastSummarizedIndex = 0
    }

    public func add(_ utterance: Utterance) {
        utterances.append(utterance)
    }

    public func update(_ utterance: Utterance) {
        guard let index = utterances.firstIndex(where: { $0.id == utterance.id }) else { return }
        utterances[index] = utterance
    }

    public func current() -> MemorySnapshot { snapshot }

    public func allUtterances() -> [Utterance] { utterances }

    /// The last `count` turns, rendered for a prompt.
    public func recentTranscript(turns: Int, tokenBudget: Int) -> String {
        var lines: [String] = []
        var tokens = 0
        for utterance in utterances.suffix(turns).reversed() {
            let line = "\(utterance.source.speakerLabel): \(utterance.displayText)"
            let cost = TextUtilities.estimatedTokens(line)
            if tokens + cost > tokenBudget { break }
            tokens += cost
            lines.insert(line, at: 0)
        }
        return lines.joined(separator: "\n")
    }

    /// Short context string handed to the translator so pronouns and
    /// terminology stay consistent across sentences.
    public func translationContext(maxCharacters: Int = 400) -> String {
        var text = ""
        for utterance in utterances.suffix(4).reversed() {
            let candidate = utterance.original + " " + text
            if candidate.count > maxCharacters { break }
            text = candidate
        }
        return text.trimmingCharacters(in: .whitespaces)
    }

    /// Kicks off a background summarisation when enough new material piled up.
    public func summarizeIfNeeded(
        model: String,
        every interval: Int,
        keepVerbatim: Int,
        onUpdate: @escaping @Sendable (MemorySnapshot) -> Void
    ) {
        guard summarizeTask == nil else { return }
        let newSinceLast = utterances.count - lastSummarizedIndex
        guard newSinceLast >= interval else { return }

        let upperBound = max(0, utterances.count - keepVerbatim)
        guard upperBound > lastSummarizedIndex else { return }

        let slice = utterances[lastSummarizedIndex..<upperBound]
        let transcript = slice
            .map { "\($0.source.speakerLabel): \($0.displayText)" }
            .joined(separator: "\n")
        guard !transcript.isEmpty else { return }

        let previous = snapshot.promptText
        let newIndex = upperBound
        isSummarizing = true

        summarizeTask = Task { [client] in
            defer { Task { self.finishSummarizing() } }
            do {
                let (text, _) = try await client.chat(
                    model: model,
                    messages: [
                        .system(Prompts.summarySystem),
                        .user(Prompts.summaryUser(previous: previous, transcript: transcript))
                    ],
                    options: GenerationOptions(
                        temperature: 0.1,
                        numPredict: 600,
                        numCtx: 8192
                    ),
                    format: Prompts.summarySchema,
                    think: modelSupportsThinking(model) ? false : nil
                )
                guard !Task.isCancelled else { return }
                if let parsed = Self.parseSummary(text) {
                    self.applySummary(parsed, upTo: newIndex)
                    onUpdate(self.current())
                }
            } catch is CancellationError {
                // Session ended.
            } catch {
                Log.pipeline.error("Summary failed: \(String(describing: error), privacy: .public)")
            }
        }
    }

    private func finishSummarizing() {
        summarizeTask = nil
        isSummarizing = false
    }

    private func applySummary(_ parsed: MemorySnapshot, upTo index: Int) {
        snapshot.summary = parsed.summary.isEmpty ? snapshot.summary : parsed.summary
        snapshot.keyPoints = Self.merge(snapshot.keyPoints, parsed.keyPoints, limit: 14)
        snapshot.openPoints = Self.merge(snapshot.openPoints, parsed.openPoints, limit: 10)
        snapshot.summarizedUtterances = index
        lastSummarizedIndex = index
    }

    private static func merge(_ existing: [String], _ incoming: [String], limit: Int) -> [String] {
        // The model already receives the previous list, so `incoming` is the
        // updated view; keep it and only top up with older entries if it is thin.
        var result = incoming.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        if result.count < limit {
            for entry in existing where !result.contains(entry) {
                result.append(entry)
                if result.count >= limit { break }
            }
        }
        return Array(result.prefix(limit))
    }

    static func parseSummary(_ text: String) -> MemorySnapshot? {
        let cleaned = TextUtilities.stripThinking(text)
        guard let data = extractJSON(from: cleaned),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        var snapshot = MemorySnapshot()
        snapshot.summary = (object["zusammenfassung"] as? String ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        snapshot.keyPoints = (object["kernpunkte"] as? [Any] ?? []).compactMap { $0 as? String }
        snapshot.openPoints = (object["offene_punkte"] as? [Any] ?? []).compactMap { $0 as? String }
        return snapshot
    }

    /// Pulls the first balanced JSON object out of a model response.
    static func extractJSON(from text: String) -> Data? {
        if let data = text.data(using: .utf8),
           (try? JSONSerialization.jsonObject(with: data)) != nil {
            return data
        }
        guard let start = text.firstIndex(of: "{") else { return nil }
        var depth = 0
        var inString = false
        var escaped = false
        var index = start
        while index < text.endIndex {
            let character = text[index]
            if escaped {
                escaped = false
            } else if character == "\\" && inString {
                escaped = true
            } else if character == "\"" {
                inString.toggle()
            } else if !inString {
                if character == "{" { depth += 1 }
                if character == "}" {
                    depth -= 1
                    if depth == 0 {
                        let slice = text[start...index]
                        return String(slice).data(using: .utf8)
                    }
                }
            }
            index = text.index(after: index)
        }
        return nil
    }
}

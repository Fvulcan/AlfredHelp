import Foundation

/// Second stage of question detection: the local model reads the utterance in
/// its conversational context and returns one of three verdicts. Lives outside
/// the pipeline actor so the benchmark exercises exactly the shipped code path.
public struct QuestionClassifier: Sendable {

    public enum Verdict: Sendable, Equatable {
        case question(standalone: String)
        case notQuestion
        case incomplete
        /// The classifier itself failed (model missing, server down). Callers
        /// must fall back to the heuristic instead of dropping the question.
        case failed
    }

    /// Reads the streamed JSON prefix and decides as soon as the `status`
    /// value's first letter is visible: `f`(rage) / `k`(eine_frage) /
    /// `u`(nvollstaendig). This is what makes mid-confidence questions answer
    /// after a dozen tokens instead of sixty.
    public static func earlyDecision(in partialJSON: String) -> Bool? {
        guard let keyRange = partialJSON.range(of: "\"status\"") else { return nil }
        var index = keyRange.upperBound
        var seenColon = false
        var seenQuote = false
        while index < partialJSON.endIndex {
            let character = partialJSON[index]
            if !seenColon {
                if character == ":" { seenColon = true }
            } else if !seenQuote {
                if character == "\"" { seenQuote = true }
            } else {
                switch character {
                case "f": return true          // "frage"
                case "k", "u": return false    // "keine_frage" / "unvollstaendig"
                default: return nil            // unexpected – wait for full JSON
                }
            }
            index = partialJSON.index(after: index)
        }
        return nil
    }

    /// Runs the classifier. `onEarlyDecision` fires once, the moment the
    /// verdict's first token arrives; the returned verdict carries the full
    /// result including the context-resolved standalone question.
    public static func classify(
        client: OllamaClient,
        model: String,
        context: String,
        utterance: String,
        keepAlive: String = "30m",
        onEarlyDecision: (@Sendable (Bool) -> Void)? = nil
    ) async -> Verdict? {
        var accumulated = ""
        var reported = false
        do {
            for try await chunk in client.chatStream(
                model: model,
                messages: [
                    .system(Prompts.classifySystem),
                    .user(Prompts.classifyUser(context: context, utterance: utterance))
                ],
                options: GenerationOptions(temperature: 0, numPredict: 220, numCtx: 4096),
                format: Prompts.classifySchema,
                think: modelSupportsThinking(model) ? false : nil,
                keepAlive: keepAlive
            ) {
                if Task.isCancelled { return nil }
                accumulated += chunk.text
                if !reported, let early = earlyDecision(in: accumulated) {
                    reported = true
                    onEarlyDecision?(early)
                }
            }
        } catch is CancellationError {
            return nil
        } catch {
            Log.pipeline.error("Classification failed: \(String(describing: error), privacy: .public)")
            return .failed
        }

        return parse(accumulated, earlyWasQuestion: reported)
    }

    /// Parses the complete model output into a verdict.
    static func parse(_ text: String, earlyWasQuestion: Bool = false) -> Verdict? {
        guard let data = ConversationMemory.extractJSON(from: TextUtilities.stripThinking(text)),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            // The stream broke after the early signal – trust the signal.
            return earlyWasQuestion ? .question(standalone: "") : nil
        }
        let status = (object["status"] as? String ?? "").lowercased()
        let standalone = (object["eigenstaendig"] as? String ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        switch status {
        case "frage": return .question(standalone: standalone)
        case "unvollstaendig": return .incomplete
        default: return .notQuestion
        }
    }
}

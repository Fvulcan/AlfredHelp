import Foundation

/// Turns finished utterances into German text, detected questions and streamed
/// answers – entirely against the local Ollama instance.
public actor AssistantPipeline {

    private let client: OllamaClient
    private let memory: ConversationMemory
    private let translationQueue = SerialQueue()

    private var settings: AppSettings
    private var emit: (@Sendable (PipelineEvent) -> Void)?
    private var answerTask: Task<Void, Never>?
    private var classifyTasks: [UUID: Task<Void, Never>] = [:]
    private var currentAnswerID: UUID?
    /// A visibly unfinished fragment per source, waiting for its continuation.
    private var pendingFragments: [AudioSourceKind: (text: String, utterance: Utterance, at: Double)] = [:]
    /// Recently answered questions as normalized word sets – blocks duplicates
    /// from recognizer repeats and from people literally asking twice.
    private var answeredQuestions: [(words: Set<String>, at: Double)] = []
    /// When the current answer started and for which question text – used to
    /// merge rapid follow-up questions instead of discarding one of them.
    private var currentQuestionText = ""
    private var currentAnswerStartedAt: Double = 0
    /// Whether the running answer was requested by hand (click or hotkey).
    /// Manual answers are never dismissed as self-answered rhetoric.
    private var currentAnswerIsManual = false

    public init(client: OllamaClient, settings: AppSettings) {
        self.client = client
        self.settings = settings
        self.memory = ConversationMemory(client: client)
    }

    public func setEmitter(_ emit: @escaping @Sendable (PipelineEvent) -> Void) {
        self.emit = emit
    }

    public func update(settings: AppSettings) {
        self.settings = settings
    }

    public func reset() async {
        answerTask?.cancel()
        answerTask = nil
        currentAnswerID = nil
        for task in classifyTasks.values { task.cancel() }
        classifyTasks.removeAll()
        pendingFragments.removeAll()
        answeredQuestions.removeAll()
        refinedQuestions.removeAll()
        currentQuestionText = ""
        currentAnswerIsManual = false
        await translationQueue.cancelAll()
        await memory.reset()
    }

    public func snapshot() async -> MemorySnapshot {
        await memory.current()
    }

    public func transcript() async -> [Utterance] {
        await memory.allUtterances()
    }

    /// Warms both models so the first real utterance does not pay the load cost.
    ///
    /// Order matters and must not be left to a `Set`: the answer model is the
    /// one whose load time the user actually feels, so it goes in first and
    /// keeps its place in memory. The small model follows and is cheap enough
    /// to reload if the system ever evicts it.
    public func warmUp() async {
        var models: [String] = []
        for candidate in [settings.qualityModel, settings.fastModel]
        where !candidate.isEmpty && !models.contains(candidate) {
            models.append(candidate)
        }
        for model in models {
            do {
                try await client.warmUp(model: model, keepAlive: settings.keepAlive)
            } catch is CancellationError {
                return
            } catch {
                // Nicht verschlucken. Ein Modell, das hier nicht lädt – weil es
                // nicht da ist oder der Dienst nicht läuft –, fällt sonst erst
                // bei der ersten echten Frage auf, und zwar mitten im Gespräch.
                Log.pipeline.error(
                    "Warm-up für \(model, privacy: .public) fehlgeschlagen: \(String(describing: error), privacy: .public)"
                )
                publishFailure("Modell „\(model)“ ist nicht bereit: \(error.localizedDescription)")
            }
        }
    }

    // MARK: - Ingest

    public func ingest(_ utterance: Utterance) async {
        var stored = utterance
        if settings.systemAudioIsGerman && utterance.source == .system {
            stored.german = utterance.original
        }
        if utterance.source == .microphone,
           settings.microphoneLocaleValue.language.languageCode?.identifier == "de" {
            stored.german = utterance.original
        }

        await memory.add(stored)
        emit?(.utteranceAdded(stored))

        if settings.translationEnabled && stored.german == nil {
            scheduleTranslation(for: stored)
        }

        let shouldConsider = settings.autoAnswerEnabled
            && (!settings.answerOnlySystemAudio || stored.source == .system)
        if shouldConsider {
            considerQuestion(stored)
        }

        await memory.summarizeIfNeeded(
            model: summaryModel,
            every: settings.summarizeEveryUtterances,
            keepVerbatim: settings.verbatimTurns
        ) { [weak self] snapshot in
            Task { await self?.publish(.memory(snapshot)) }
        }
    }

    private func publish(_ event: PipelineEvent) {
        emit?(event)
    }

    private var lastFailureNoticeAt: Double = 0

    // Shrinking `num_ctx` to fit the prompt looked like free VRAM, so it was
    // tried and measured against the real answer model (`Benchmarks/ctx_ab.py`,
    // identical prompts, gemma3:12b): coverage stayed at 100 %, but the first
    // token arrived 654 → 777 ms later and throughput dropped 13.7 → 12.4 tok/s,
    // for all of 0.4 GB saved. Gemma's sliding-window attention simply does not
    // pay for a smaller window. The configured value is used unchanged.

    /// Rate-limited failure notice so a missing model does not spam the UI.
    private func publishFailure(_ message: String) {
        let now = Clock.now()
        guard now - lastFailureNoticeAt > 60 else { return }
        lastFailureNoticeAt = now
        emit?(.failure(message))
    }

    // MARK: - Translation

    private func scheduleTranslation(for utterance: Utterance) {
        let model = settings.fastModel
        guard !model.isEmpty else { return }
        let languageHint = settings.conversationLanguageName
        let keepAlive = settings.keepAlive
        let contextTokens = settings.contextTokens

        // The queued work is short-lived and must finish, so a strong capture is
        // the honest choice here.
        Task.detached(priority: .userInitiated) { [translationQueue, self] in
            await translationQueue.enqueue {
                await self.runTranslation(
                    utterance: utterance,
                    model: model,
                    languageHint: languageHint,
                    keepAlive: keepAlive,
                    contextTokens: contextTokens
                )
            }
        }
    }

    private func runTranslation(
        utterance: Utterance,
        model: String,
        languageHint: String,
        keepAlive: String,
        contextTokens: Int
    ) async {
        let context = await memory.translationContext()
        let messages: [ChatMessage] = [
            .system(Prompts.translateSystem),
            .user(Prompts.translateUser(
                context: context,
                utterance: utterance.original,
                languageHint: languageHint
            ))
        ]
        let started = Clock.now()
        var accumulated = ""
        var lastEmitAt: Double = 0

        do {
            for try await chunk in client.chatStream(
                model: model,
                messages: messages,
                options: GenerationOptions(
                    temperature: 0.1,
                    numPredict: 320,
                    numCtx: min(contextTokens, 4096)
                ),
                think: modelSupportsThinking(model) ? false : nil,
                keepAlive: keepAlive
            ) {
                if Task.isCancelled { return }
                accumulated += chunk.text
                let now = Clock.now()
                if !chunk.text.isEmpty, now - lastEmitAt >= Self.deltaEmitInterval {
                    lastEmitAt = now
                    emit?(.translation(
                        id: utterance.id,
                        german: TextUtilities.cleanModelText(accumulated),
                        isFinal: false
                    ))
                }
            }
        } catch is CancellationError {
            return
        } catch {
            emit?(.translation(id: utterance.id, german: utterance.original, isFinal: true))
            emit?(.failure("Übersetzung fehlgeschlagen: \(error.localizedDescription)"))
            return
        }

        let german = TextUtilities.cleanModelText(accumulated)
        guard !german.isEmpty else { return }

        var updated = utterance
        updated.german = german
        await memory.update(updated)
        emit?(.translation(id: utterance.id, german: german, isFinal: true))
        Log.pipeline.debug("Translation in \(Clock.millis(since: started), privacy: .public) ms")
    }

    // MARK: - Question detection

    private func considerQuestion(_ utterance: Utterance) {
        let now = Clock.now()

        // Self-answered rhetoric across utterance boundaries: "Warum?" –
        // answer starts – "Weil …" from the same speaker kills it again.
        let loweredStart = utterance.original.lowercased()
            .trimmingCharacters(in: .whitespaces)
        if currentAnswerID != nil,
           !currentAnswerIsManual,
           now - currentAnswerStartedAt < 4,
           loweredStart.hasPrefix("weil") || loweredStart.hasPrefix("because")
            || loweredStart.hasPrefix("na weil") || loweredStart.hasPrefix("denn ") {
            if let id = currentAnswerID { cancelAnswerIfStillRunning(for: id) }
            return
        }

        // Stitch a dangling fragment to its continuation before judging.
        var textToAssess = utterance.original
        if let fragment = pendingFragments[utterance.source] {
            if now - fragment.at < 8 {
                textToAssess = fragment.text + " " + utterance.original
            }
            pendingFragments[utterance.source] = nil
        }

        switch TextUtilities.assessQuestion(textToAssess) {
        case .notQuestion:
            return

        case .incomplete:
            pendingFragments[utterance.source] = (textToAssess, utterance, now)
            return

        case .question(let confidence):
            guard confidence >= settings.questionHeuristicThreshold else { return }
            guard !isDuplicateQuestion(textToAssess, now: now) else {
                Log.pipeline.info("Question suppressed as duplicate")
                return
            }
            // Timings and decisions only – conversation text never goes to the log.
            Log.pipeline.info(
                "Question detected, confidence \(confidence, format: .fixed(precision: 2), privacy: .public)"
            )

            if confidence >= settings.questionCertaintyShortcut {
                // Unambiguous: answer immediately, classifier runs as veto only.
                startAnswer(question: textToAssess, utterance: utterance, manual: false)
                verifyInBackground(utterance, assessedText: textToAssess)
            } else {
                classify(utterance, assessedText: textToAssess, confidence: confidence)
            }
        }
    }

    /// Normalized-word-set similarity against recently answered questions.
    private func isDuplicateQuestion(_ text: String, now: Double) -> Bool {
        let words = Self.questionFingerprint(text)
        guard !words.isEmpty else { return false }
        answeredQuestions.removeAll { now - $0.at > 120 }
        return answeredQuestions.contains { Self.questionsSimilar(words, $0.words) }
    }

    /// Jaccard similarity over normalized word sets – recognizer repeats and
    /// literally re-asked questions land well above the threshold, while a
    /// genuinely new question about the same topic stays below it.
    static func questionsSimilar(_ a: Set<String>, _ b: Set<String>) -> Bool {
        guard !a.isEmpty, !b.isEmpty else { return false }
        let overlap = Double(a.intersection(b).count)
        let union = Double(a.union(b).count)
        return union > 0 && overlap / union >= 0.72
    }

    static func questionFingerprint(_ text: String) -> Set<String> {
        Set(
            text.lowercased()
                .split(whereSeparator: { !$0.isLetter && !$0.isNumber })
                .map(String.init)
                .filter { $0.count > 1 }
        )
    }

    /// Runs the classifier and cancels the speculative answer if the utterance
    /// turns out not to be a question after all.
    private func verifyInBackground(_ utterance: Utterance, assessedText: String) {
        let task = Task { [weak self] in
            guard let self else { return }
            let verdict = await self.runClassifier(assessedText)
            defer { Task { await self.forgetClassification(utterance.id) } }
            guard let verdict else { return }
            switch verdict {
            case .notQuestion, .incomplete:
                await self.cancelAnswerIfStillRunning(for: utterance.id)
            case .question(let standalone):
                if !standalone.isEmpty {
                    await self.refineQuestionText(for: utterance.id, to: standalone)
                }
            case .failed:
                break   // heuristic was confident – let the answer stand
            }
        }
        classifyTasks[utterance.id] = task
    }

    private func forgetClassification(_ id: UUID) {
        classifyTasks.removeValue(forKey: id)
    }

    private func classify(_ utterance: Utterance, assessedText: String, confidence: Double) {
        let task = Task { [weak self] in
            guard let self else { return }

            // Time guard: when the local model is starved (VRAM contention,
            // model still loading), a likely question must not wait forever.
            // After 8 s the heuristic verdict answers; the classifier keeps
            // running and may still veto or refine.
            let fallback: Task<Void, Never>? = confidence >= 0.6
                ? Task { [weak self] in
                    try? await Task.sleep(for: .seconds(8))
                    guard !Task.isCancelled else { return }
                    await self?.startAnswerFromTask(question: assessedText, utterance: utterance)
                }
                : nil
            defer { fallback?.cancel() }

            // The early decision fires after roughly a dozen tokens, long
            // before the rewritten question is finished – that is what keeps an
            // ambiguous utterance from costing seconds.
            let verdict = await self.runClassifier(assessedText) { isQuestion in
                fallback?.cancel()
                guard isQuestion else { return }
                Task { await self.startAnswerFromTask(
                    question: assessedText,
                    utterance: utterance
                ) }
            }
            defer { Task { await self.forgetClassification(utterance.id) } }
            guard let verdict else { return }
            switch verdict {
            case .question(let standalone):
                if !standalone.isEmpty {
                    await self.refineQuestionText(for: utterance.id, to: standalone)
                }
            case .incomplete:
                await self.rememberFragment(utterance, text: assessedText)
                await self.cancelAnswerIfStillRunning(for: utterance.id)
            case .notQuestion:
                await self.cancelAnswerIfStillRunning(for: utterance.id)
            case .failed:
                // A missing model must degrade to "answer likely questions",
                // never to silently ignoring the other side.
                await self.startAnswerFromTask(question: assessedText, utterance: utterance)
                await self.publishFailure("Frageerkennung ohne Sprachmodell – prüfe die Modellauswahl in den Einstellungen.")
            }
        }
        classifyTasks[utterance.id] = task
    }

    private func rememberFragment(_ utterance: Utterance, text: String) {
        pendingFragments[utterance.source] = (text, utterance, Clock.now())
    }

    private func runClassifier(
        _ text: String,
        onEarlyDecision: (@Sendable (Bool) -> Void)? = nil
    ) async -> QuestionClassifier.Verdict? {
        let model = settings.fastModel
        guard !model.isEmpty else { return nil }
        // Mehr Verlauf als früher (6/400): Kurzfragen wie „Und dann?“ oder
        // „Wie genau?“ sind ohne die Wortmeldungen davor nicht zu beurteilen,
        // und das kleine Modell liest die paar hundert Token in Millisekunden.
        let context = await memory.recentTranscript(turns: 8, tokenBudget: 600)
        return await QuestionClassifier.classify(
            client: client,
            model: model,
            context: context,
            utterance: text,
            keepAlive: settings.keepAlive,
            onEarlyDecision: onEarlyDecision
        )
    }

    private func cancelAnswerIfStillRunning(for utteranceID: UUID) {
        guard currentAnswerID == utteranceID else { return }
        answerTask?.cancel()
        answerTask = nil
        currentAnswerID = nil
        // Eine verworfene Antwort läuft nie durch `clearAnswer`; ohne diese
        // Zeile bliebe ihre umformulierte Frage bis zum Programmende liegen.
        refinedQuestions.removeValue(forKey: utteranceID)
        emit?(.answerDiscarded(id: utteranceID))
    }

    private func refineQuestionText(for utteranceID: UUID, to question: String) {
        refinedQuestions[utteranceID] = question
        emit?(.answerQuestionRefined(id: utteranceID, question: question))
    }

    private var refinedQuestions: [UUID: String] = [:]

    private func startAnswerFromTask(question: String, utterance: Utterance) {
        startAnswer(question: question, utterance: utterance, manual: false)
    }

    // MARK: - Answering

    /// Answers the most recent utterance from the other side on demand.
    public func answerLatest() async {
        let utterances = await memory.allUtterances()
        guard let latest = utterances.last(where: { $0.source == .system }) ?? utterances.last else {
            emit?(.notice("Noch nichts gehört, worauf sich antworten ließe."))
            return
        }
        startAnswer(question: latest.displayText, utterance: latest, manual: true)
    }

    /// Answers one specific utterance the user clicked in the transcript.
    /// The click IS the verdict: heuristic and classifier get no veto here –
    /// this is the escape hatch for questions the detection missed.
    public func answer(utteranceID: UUID) async {
        let utterances = await memory.allUtterances()
        guard let utterance = utterances.last(where: { $0.id == utteranceID }) else {
            emit?(.notice("Diese Äußerung ist nicht mehr im Gesprächsverlauf."))
            return
        }
        startAnswer(question: utterance.displayText, utterance: utterance, manual: true)
    }

    private func startAnswer(question: String, utterance: Utterance, manual: Bool) {
        let model = settings.qualityModel
        guard !model.isEmpty else {
            emit?(.failure("Kein Antwortmodell ausgewählt."))
            return
        }

        if manual {
            // The user decided this is a question. A still-running automatic
            // classification for the same utterance must not veto the answer
            // afterwards, and a fragment hold for it is obsolete too.
            classifyTasks[utterance.id]?.cancel()
            classifyTasks.removeValue(forKey: utterance.id)
            for (source, fragment) in pendingFragments where fragment.utterance.id == utterance.id {
                pendingFragments[source] = nil
            }
        }

        // A newer question always wins – nobody wants yesterday's answer.
        // But a question arriving seconds after the previous one is usually
        // part two of the same thought: answer both together.
        var effectiveQuestion = question
        let now = Clock.now()
        if !manual,
           currentAnswerID != nil,
           now - currentAnswerStartedAt < 5,
           !currentQuestionText.isEmpty,
           currentQuestionText != question {
            effectiveQuestion = currentQuestionText + " " + question
        }
        answerTask?.cancel()

        answeredQuestions.append((Self.questionFingerprint(question), now))
        if answeredQuestions.count > 12 { answeredQuestions.removeFirst() }
        currentQuestionText = effectiveQuestion
        currentAnswerStartedAt = now
        currentAnswerIsManual = manual

        let card = AnswerCard(
            id: utterance.id,
            question: effectiveQuestion,
            spoken: utterance.original,
            wasManuallyTriggered: manual
        )
        currentAnswerID = utterance.id
        Log.pipeline.info("Answer started on \(model, privacy: .public)")
        emit?(.answerStarted(card))

        let settingsSnapshot = settings
        let capturedAt = utterance.capturedAt

        answerTask = Task { [weak self] in
            guard let self else { return }
            await self.runAnswer(
                card: card,
                model: model,
                settings: settingsSnapshot,
                capturedAt: capturedAt
            )
        }
    }

    private func runAnswer(
        card: AnswerCard,
        model: String,
        settings: AppSettings,
        capturedAt: Double
    ) async {
        let snapshot = await memory.current()
        let recent = await memory.recentTranscript(
            turns: settings.verbatimTurns,
            tokenBudget: max(600, settings.contextTokens / 3)
        )
        let question = refinedQuestions[card.id] ?? card.question

        let messages: [ChatMessage] = [
            .system(Prompts.answerSystem(
                language: settings.answerLanguage,
                conversationLanguage: settings.conversationLanguageName,
                profile: settings.userProfile
            )),
            .user(Prompts.answerUser(
                memory: snapshot.promptText,
                recent: recent,
                question: question
            ))
        ]

        var stream = TextUtilities.AnswerStreamFormatter()
        var firstTokenAt: Double?
        var finalMetrics: GenerationMetrics?
        var lastEmitAt: Double = 0

        do {
            for try await chunk in client.chatStream(
                model: model,
                messages: messages,
                options: GenerationOptions(
                    temperature: 0.35,
                    topP: 0.9,
                    numPredict: settings.maxAnswerTokens,
                    numCtx: settings.contextTokens
                ),
                think: modelSupportsThinking(model) ? false : nil,
                keepAlive: settings.keepAlive
            ) {
                if Task.isCancelled { return }
                guard !chunk.text.isEmpty || chunk.isDone else { continue }
                if firstTokenAt == nil && !chunk.text.isEmpty {
                    firstTokenAt = Clock.now()
                }
                stream.append(chunk.text)
                // Nicht bei jedem Token melden. Jedes `emit` löst in der
                // Oberfläche einen eigenen Sprung auf den MainActor samt
                // SwiftUI-Neuzeichnung aus; bei 24 Token pro Sekunde ist das
                // Arbeit, die niemand sieht. Ein Bild alle 50 ms liest sich
                // identisch flüssig.
                let now = Clock.now()
                if !chunk.text.isEmpty, now - lastEmitAt >= Self.deltaEmitInterval {
                    lastEmitAt = now
                    let parts = stream.current
                    emit?(.answerDelta(
                        id: card.id, text: parts.spoken, details: parts.details
                    ))
                }
                if let metrics = chunk.metrics { finalMetrics = metrics }
            }
        } catch is CancellationError {
            return
        } catch {
            var failed = card
            failed.isComplete = true
            failed.errorMessage = error.localizedDescription
            emit?(.answerFinished(failed))
            clearAnswer(card.id)
            return
        }

        var finished = card
        finished.question = question
        let parts = stream.finish()
        finished.text = parts.spoken
        finished.details = parts.details
        finished.isComplete = true
        if let firstTokenAt {
            finished.timeToFirstWordMilliseconds = Int(((firstTokenAt - capturedAt) * 1000).rounded())
        }
        finished.totalMilliseconds = Clock.millis(since: capturedAt)
        finished.tokensPerSecond = finalMetrics?.tokensPerSecond
        Log.pipeline.info(
            "Answer finished: \(finished.timeToFirstWordMilliseconds ?? -1, privacy: .public) ms to first word, \(Int(finalMetrics?.tokensPerSecond ?? 0), privacy: .public) tok/s"
        )
        emit?(.answerFinished(finished))
        clearAnswer(card.id)
    }

    private func clearAnswer(_ id: UUID) {
        if currentAnswerID == id {
            currentAnswerID = nil
            answerTask = nil
        }
        refinedQuestions.removeValue(forKey: id)
        classifyTasks.removeValue(forKey: id)
    }

    /// Wie oft ein wachsender Text höchstens gemeldet wird. 50 ms sind unter
    /// der Schwelle, ab der ein Mensch Einzelbilder auseinanderhält, und weit
    /// über der Token-Rate der Modelle.
    private static let deltaEmitInterval: Double = 0.05

    private var summaryModel: String {
        settings.fastModel.isEmpty ? settings.qualityModel : settings.fastModel
    }
}

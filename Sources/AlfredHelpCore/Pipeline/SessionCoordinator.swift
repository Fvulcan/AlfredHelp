import Foundation
import AVFoundation

public struct SessionState: Sendable, Equatable {
    public var isRunning = false
    public var systemAudioActive = false
    public var microphoneActive = false
    public var systemLevel: Float = 0
    public var microphoneLevel: Float = 0
    public var tappedDevice = ""
    public var statusMessage = ""

    public init() {}
}

/// Wires capture → transcription → assistant together and exposes one switch
/// for the UI.
public final class SessionCoordinator: @unchecked Sendable {

    public let client: OllamaClient
    public let pipeline: AssistantPipeline

    private let settingsStore: SettingsStore
    private var systemCapture: (any AudioCapturing)?
    private let microphone = MicrophoneCapture()
    private let assemblerQueue = DispatchQueue(label: "de.alfredhelp.assembler")
    private let stateLock = NSLock()

    private var systemTranscriber: SourceTranscriber?
    private var microphoneTranscriber: SourceTranscriber?
    private var systemAssembler = UtteranceAssembler(source: .system)
    private var microphoneAssembler = UtteranceAssembler(source: .microphone)
    private var idleTimer: DispatchSourceTimer?
    private var levelTimer: DispatchSourceTimer?
    private var permissionWatchdog: DispatchWorkItem?
    private var state = SessionState()
    private var pendingSystemLevel: Float = 0
    /// Latest volatile hypothesis per source – whether there is anything
    /// waiting to be finalised at all.
    private var volatileState: [AudioSourceKind: String] = [:]
    /// Last moment audio from this source was loud enough to be speech.
    private var lastSpeechAt: [AudioSourceKind: Double] = [:]
    private var lastForcedFinalize: [AudioSourceKind: Double] = [:]
    private var maxSystemPeak: Float = 0
    private var silenceWatchdog: DispatchWorkItem?
    private var pendingMicrophoneLevel: Float = 0

    public var onEvent: (@Sendable (PipelineEvent) -> Void)?
    public var onState: (@Sendable (SessionState) -> Void)?

    public init(settingsStore: SettingsStore, client: OllamaClient = OllamaClient()) {
        self.settingsStore = settingsStore
        self.client = client
        self.pipeline = AssistantPipeline(client: client, settings: settingsStore.settings)

    }

    /// Baut die Systemton-Erfassung passend zur Einstellung auf.
    private func makeSystemCapture(_ settings: AppSettings) -> any AudioCapturing {
        switch settings.systemAudioBackend {
        case .screenCapture:
            let capture = ScreenCaptureAudio()
            capture.onStatusChange = { [weak self] message in
                self?.emit(.notice(message))
            }
            return capture
        case .processTap:
            let capture = SystemAudioTap()
            capture.onStatusChange = { [weak self] message in
                self?.emit(.notice(message))
            }
            return capture
        }
    }

    /// Wie viele Rahmen die Systemton-Erfassung bisher geliefert hat.
    private var systemFramesDelivered: Int {
        if let sck = systemCapture as? ScreenCaptureAudio { return sck.diagnostics.deliveredFrames }
        if let tap = systemCapture as? SystemAudioTap { return tap.diagnostics.deliveredFrames }
        return 0
    }

    private var systemDeviceName: String {
        (systemCapture as? SystemAudioTap)?.tappedDeviceName ?? "Systemmischung"
    }

    public var currentState: SessionState {
        stateLock.withLock { state }
    }

    // MARK: - Lifecycle

    public func start() async throws {
        guard !currentState.isRunning else { return }
        do {
            try await bringUp()
        } catch {
            // Ein Start kann auf halber Strecke scheitern – etwa wenn die
            // Systemton-Erfassung nicht aufgeht, nachdem die Erkenner schon
            // laufen. Ohne Aufräumen bleiben die stehen: `isRunning` wurde nie
            // gesetzt, also steigt `stop()` sofort wieder aus, und jeder weitere
            // Versuch legt einen zusätzlichen Erkenner daneben. Sie halten
            // Sprachmodell-Reservierungen und die Audio-Engine fest.
            await rollBack()
            throw error
        }
    }

    private func bringUp() async throws {
        let settings = settingsStore.settings

        await pipeline.update(settings: settings)
        await pipeline.setEmitter { [weak self] event in
            self?.onEvent?(event)
        }

        var gate = SilenceGateOptions()
        gate.enabled = settings.powerSaving

        // Speech models first – without them nothing downstream works.
        if settings.captureSystemAudio {
            let locale = settings.systemLocale
            try await SpeechAssets.ensureModel(for: locale) { [weak self] fraction in
                self?.emit(.notice("Sprachmodell wird geladen … \(Int(fraction * 100)) %"))
            }
            let transcriber = SourceTranscriber(source: .system, locale: locale, gate: gate)
            try await transcriber.start(
                onEvent: { [weak self] event in self?.handle(event) },
                onFailure: { [weak self] error in
                    self?.emit(.failure("Systemaudio-Erkennung gestoppt: \(error.localizedDescription)"))
                }
            )
            systemTranscriber = transcriber
        }

        if settings.captureMicrophone {
            let granted = await MicrophoneCapture.requestAccess()
            if granted {
                let locale = settings.microphoneLocaleValue
                try await SpeechAssets.ensureModel(for: locale)
                let transcriber = SourceTranscriber(source: .microphone, locale: locale, gate: gate)
                try await transcriber.start(
                    onEvent: { [weak self] event in self?.handle(event) },
                    onFailure: { [weak self] error in
                        self?.emit(.failure("Mikrofon-Erkennung gestoppt: \(error.localizedDescription)"))
                    }
                )
                microphoneTranscriber = transcriber
            } else {
                emit(.notice("Ohne Mikrofonzugriff wird nur die Gegenseite transkribiert."))
            }
        }

        // Then the audio taps.
        if settings.captureSystemAudio {
            let capture = makeSystemCapture(settings)
            try capture.start { [weak self] chunk in
                self?.consume(chunk)
            }
            systemCapture = capture
            updateState { $0.systemAudioActive = true; $0.tappedDevice = self.systemDeviceName }
        }
        if microphoneTranscriber != nil {
            do {
                try microphone.start { [weak self] chunk in
                    self?.consume(chunk)
                }
                updateState { $0.microphoneActive = true }
            } catch {
                emit(.notice(error.localizedDescription))
            }
        }

        stateLock.withLock {
            maxSystemPeak = 0
            volatileState.removeAll()
            lastSpeechAt.removeAll()
            lastForcedFinalize.removeAll()
        }
        startTimers()
        if settings.captureSystemAudio { startPermissionWatchdog() }
        updateState { $0.isRunning = true; $0.statusMessage = "Aktiv" }

        Task { [pipeline] in await pipeline.warmUp() }
    }

    public func stop() async {
        await stop(archive: true)
    }

    /// Räumt einen halb aufgebauten Start ab.
    ///
    /// Bewusst ohne den `isRunning`-Wächter aus `stop()` – genau der greift hier
    /// ja nicht – und ohne Archivierung: es gab noch keine Sitzung, die sich zu
    /// sichern lohnte.
    private func rollBack() async {
        stopTimers()
        systemCapture?.stop()
        systemCapture = nil
        microphone.stop()

        await systemTranscriber?.stop()
        await microphoneTranscriber?.stop()
        systemTranscriber = nil
        microphoneTranscriber = nil

        updateState {
            $0.isRunning = false
            $0.systemAudioActive = false
            $0.microphoneActive = false
            $0.systemLevel = 0
            $0.microphoneLevel = 0
        }
    }

    private func stop(archive: Bool) async {
        guard currentState.isRunning else { return }
        stopTimers()
        systemCapture?.stop()
        systemCapture = nil
        microphone.stop()

        await systemTranscriber?.stop()
        await microphoneTranscriber?.stop()
        systemTranscriber = nil
        microphoneTranscriber = nil

        // Direkt awaiten statt über `deliver` zu gehen: das feuert einen
        // losgelösten Task, und das Archiv unten liest den Verlauf womöglich,
        // bevor die letzte halbe Äußerung angekommen ist – sie fehlte dann im
        // gesicherten Protokoll.
        var trailing: [Utterance] = []
        assemblerQueue.sync {
            if let utterance = systemAssembler.flush() { trailing.append(utterance) }
            if let utterance = microphoneAssembler.flush() { trailing.append(utterance) }
        }
        for utterance in trailing {
            await pipeline.ingest(utterance)
        }

        updateState {
            $0.isRunning = false
            $0.systemAudioActive = false
            $0.microphoneActive = false
            $0.systemLevel = 0
            $0.microphoneLevel = 0
            $0.statusMessage = "Gestoppt"
        }

        let settings = settingsStore.settings
        if archive && settings.storeTranscripts {
            let utterances = await pipeline.transcript()
            let memory = await pipeline.snapshot()
            if let url = SessionArchive.save(
                utterances: utterances,
                memory: memory,
                sourceLanguage: settings.systemAudioLocale
            ) {
                emit(.notice("Protokoll gesichert: \(url.lastPathComponent)"))
            }
        }
    }

    public func resetConversation() async {
        await pipeline.reset()
        assemblerQueue.sync {
            systemAssembler = UtteranceAssembler(source: .system)
            microphoneAssembler = UtteranceAssembler(source: .microphone)
        }
    }

    public func applySettings(_ settings: AppSettings) async {
        settingsStore.settings = settings
        await pipeline.update(settings: settings)
    }

    /// Restarts capture so a changed language or audio source takes effect.
    public func restart() async throws {
        let wasRunning = currentState.isRunning
        // A restart is not the end of the conversation – archiving here would
        // write a partial protocol and duplicate it on the real stop.
        await stop(archive: false)
        if wasRunning { try await start() }
    }

    public func answerNow() async {
        await pipeline.answerLatest()
    }

    /// Beantwortet eine im Transkript angeklickte Äußerung.
    public func answer(utteranceID: UUID) async {
        await pipeline.answer(utteranceID: utteranceID)
    }

    // MARK: - Audio → transcription

    private func consume(_ chunk: AudioChunk) {
        switch chunk.source {
        case .system:
            systemTranscriber?.feed(chunk)
            stateLock.withLock {
                pendingSystemLevel = max(pendingSystemLevel, chunk.peak)
                maxSystemPeak = max(maxSystemPeak, chunk.peak)
                if chunk.peak >= Self.speechLevelThreshold {
                    lastSpeechAt[.system] = Clock.now()
                }
            }
        case .microphone:
            microphoneTranscriber?.feed(chunk)
            stateLock.withLock {
                pendingMicrophoneLevel = max(pendingMicrophoneLevel, chunk.peak)
                if chunk.peak >= Self.speechLevelThreshold {
                    lastSpeechAt[.microphone] = Clock.now()
                }
            }
        }
    }

    private func handle(_ event: TranscriptEvent) {
        if !event.isFinal {
            emit(.partialTranscript(source: event.source, text: event.text))
            noteVolatile(event)
            return
        }
        stateLock.withLock {
            volatileState[event.source] = nil
        }
        assemblerQueue.async { [weak self] in
            guard let self else { return }
            let produced = event.source == .system
                ? systemAssembler.append(event)
                : microphoneAssembler.append(event)
            for utterance in produced { deliver(utterance) }
        }
    }

    private func deliver(_ utterance: Utterance) {
        Task { [pipeline] in
            await pipeline.ingest(utterance)
        }
    }

    // MARK: - Erzwungene Finalisierung

    /// Remembers the current hypothesis so the idle check can tell whether the
    /// speaker has actually stopped.
    private func noteVolatile(_ event: TranscriptEvent) {
        let text = event.text.trimmingCharacters(in: .whitespacesAndNewlines)
        stateLock.withLock { volatileState[event.source] = text }
    }

    /// Asks the recognizer to finish once the speaker has actually stopped.
    ///
    /// The trigger is the audio, not the text. Text stability was tried first
    /// and measured: a hypothesis stands still between words often enough that
    /// forcing on it chopped one spoken question into three finalised fragments
    /// ("Wie lange dauert eine vollständige" / "Eine neue Indizierung auf" /
    /// "Produktivsystem"). A gap of silence is what actually ends a sentence.
    private func finalizeAfterSpeechPause() {
        let now = Clock.now()
        let snapshot = stateLock.withLock {
            (volatile: volatileState, speech: lastSpeechAt, forced: lastForcedFinalize)
        }

        for (source, text) in snapshot.volatile where !text.isEmpty {
            guard let spokeAt = snapshot.speech[source] else { continue }
            let quietFor = now - spokeAt
            guard quietFor >= Self.speechPauseSeconds else { continue }
            if let last = snapshot.forced[source], now - last < 1.0 { continue }

            let transcriber = source == .system ? systemTranscriber : microphoneTranscriber
            guard let transcriber else { continue }
            stateLock.withLock { lastForcedFinalize[source] = now }
            Log.speech.info(
                "Speech pause of \(Int(quietFor * 1000), privacy: .public) ms – finalizing \(source.rawValue, privacy: .public)"
            )
            Task { await transcriber.finalizeNow() }
        }
    }

    /// A pause this long ends a sentence. Shorter, and normal gaps between
    /// words would cut utterances apart; much longer and the wait returns.
    private static let speechPauseSeconds = 0.6
    /// Amplitude above which audio counts as someone speaking (≈ −40 dBFS).
    private static let speechLevelThreshold: Float = 0.01

    // MARK: - Timers

    private func startTimers() {
        let idle = DispatchSource.makeTimerSource(queue: assemblerQueue)
        idle.schedule(deadline: .now() + 0.25, repeating: 0.25)
        idle.setEventHandler { [weak self] in
            guard let self else { return }
            finalizeAfterSpeechPause()
            if let utterance = systemAssembler.flushIfIdle() { deliver(utterance) }
            if let utterance = microphoneAssembler.flushIfIdle() { deliver(utterance) }
        }
        idle.resume()
        idleTimer = idle

        let levels = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .utility))
        levels.schedule(deadline: .now() + 0.08, repeating: 0.08)
        levels.setEventHandler { [weak self] in
            guard let self else { return }
            let (system, microphone) = stateLock.withLock { () -> (Float, Float) in
                let values = (pendingSystemLevel, pendingMicrophoneLevel)
                // Decay so the meter falls smoothly instead of snapping to zero.
                pendingSystemLevel *= 0.55
                pendingMicrophoneLevel *= 0.55
                return values
            }
            updateState { $0.systemLevel = system; $0.microphoneLevel = microphone }
        }
        levels.resume()
        levelTimer = levels
    }

    /// Ein Tap ohne Berechtigung wirft keinen Fehler – er bleibt einfach stumm.
    /// Statt den Nutzer raten zu lassen, wird das nach wenigen Sekunden gemeldet.
    private func startPermissionWatchdog() {
        permissionWatchdog?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self, currentState.isRunning else { return }
            guard systemFramesDelivered == 0 else { return }
            Log.audio.error("No system audio frames after 6 s")
            emit(.audioPermissionNeeded)
        }
        permissionWatchdog = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 6, execute: item)

        // Ein TCC-Eintrag mit veralteter Prüfsumme lässt den Stream laufen und
        // liefert trotzdem nur Nullen – von echter Stille aus der Ferne nicht
        // zu unterscheiden. Deshalb nach 30 s ohne jeden Pegel genau EIN
        // Hinweis; kommt später Ton an, räumt die Oberfläche ihn selbst weg
        // (siehe AppModel, utteranceAdded).
        silenceWatchdog?.cancel()
        let silenceItem = DispatchWorkItem { [weak self] in
            guard let self, currentState.isRunning else { return }
            let peak = stateLock.withLock { maxSystemPeak }
            guard peak == 0 else { return }
            Log.audio.error("30 s without any signal level – stale permission or simply nothing playing")
            emit(.audioPermissionNeeded)
        }
        silenceWatchdog = silenceItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 30, execute: silenceItem)
    }

    private func stopTimers() {
        permissionWatchdog?.cancel()
        permissionWatchdog = nil
        silenceWatchdog?.cancel()
        silenceWatchdog = nil
        idleTimer?.cancel()
        idleTimer = nil
        levelTimer?.cancel()
        levelTimer = nil
    }

    // MARK: - Helpers

    private func updateState(_ mutate: (inout SessionState) -> Void) {
        let updated: SessionState = stateLock.withLock {
            mutate(&state)
            return state
        }
        onState?(updated)
    }

    private func emit(_ event: PipelineEvent) {
        onEvent?(event)
    }
}

import Foundation
import Observation
import SwiftUI
import AVFoundation
import AlfredHelpCore

/// A transcript line as the overlay shows it.
struct TranscriptRow: Identifiable, Equatable {
    let id: UUID
    let source: AudioSourceKind
    var original: String
    var german: String?
    var isTranslating: Bool
    let timestamp: Date
}

struct Notice: Identifiable, Equatable {
    enum Kind { case info, problem }
    let id = UUID()
    let kind: Kind
    let text: String
    let date = Date()
}

@MainActor
@Observable
final class AppModel {

    // MARK: Observable state
    var sessionState = SessionState()
    var rows: [TranscriptRow] = []
    var partials: [AudioSourceKind: String] = [:]
    var answers: [AnswerCard] = []
    var memory = MemorySnapshot()
    var notices: [Notice] = []

    var settings: AppSettings {
        didSet {
            guard settings != oldValue else { return }
            store.settings = settings
            if oldValue.overlayHiddenFromScreenSharing != settings.overlayHiddenFromScreenSharing {
                WindowPrivacy.apply(hidden: settings.overlayHiddenFromScreenSharing)
            }
            let needsRestart = sessionState.isRunning && capturesDiffer(oldValue, settings)
            Task {
                await coordinator.applySettings(settings)
                if needsRestart { restartCapture() }
            }
        }
    }

    /// Changes that only take effect by rebuilding the capture chain.
    private func capturesDiffer(_ lhs: AppSettings, _ rhs: AppSettings) -> Bool {
        lhs.captureSystemAudio != rhs.captureSystemAudio
            || lhs.captureMicrophone != rhs.captureMicrophone
            || lhs.systemAudioLocale != rhs.systemAudioLocale
            || lhs.microphoneLocale != rhs.microphoneLocale
            || lhs.powerSaving != rhs.powerSaving
    }

    var installedModels: [OllamaModel] = []
    var availableLocales: [SpeechAssets.LocaleInfo] = []
    var ollamaReachable = false
    var ollamaVersion = ""
    var isBusy = false
    var overlayVisible = false
    var pullStatus: String?
    var pullFraction: Double = 0
    /// Läuft gerade die Ersteinrichtung? Trägt den aktuellen Schritt.
    var setupProgress: SetupProgress?
    /// Short status while a model is being loaded into memory.
    var modelStatus: String?
    /// Systemton wurde angefordert, kommt aber nicht an – nur der Nutzer kann
    /// das in den Systemeinstellungen freigeben.
    var needsAudioPermission = false
    var systemAudioPermission: PermissionState = .unknown
    var microphonePermission: PermissionState = .unknown
    var isVerifyingAudio = false

    /// Rolling median of the answer latency, shown in the header.
    var recentAnswerLatencies: [Int] = []

    private let store: SettingsStore
    let coordinator: SessionCoordinator
    private var overlayController: OverlayWindowController?
    private var onboardingController: OnboardingWindowController?
    private let maximumRows = 500

    init() {
        let store = SettingsStore()
        LegacyMigration.run(into: store)
        self.store = store
        self.settings = store.settings
        self.coordinator = SessionCoordinator(settingsStore: store)

        coordinator.onEvent = { [weak self] event in
            Task { @MainActor in self?.apply(event) }
        }
        coordinator.onState = { [weak self] state in
            Task { @MainActor in self?.sessionState = state }
        }
    }

    // MARK: - Bootstrap

    func bootstrap() async {
        isBusy = true
        defer { isBusy = false }

        // Auf einem fremden Mac fehlt in aller Regel alles: Ollama, ein Modell,
        // die Erkennungsdaten. Das wird hier beschafft, bevor irgendetwas
        // anderes geprüft wird – und wer schon alles hat, merkt davon nichts.
        let report = await runDependencySetup()

        ollamaReachable = report.ollamaRunning
        if report.ollamaRunning {
            ollamaVersion = (try? await coordinator.client.version()) ?? ""
            await refreshModels()
            if report.installedOllama {
                push(.info, "Ollama wurde eingerichtet – AlfredHelp ist startklar.")
            }
        } else if OllamaSupervisor.isInstalledAnywhere {
            push(.problem, "Ollama konnte nicht gestartet werden.")
        } else {
            push(.problem, "Ollama ist nicht installiert. Ohne Ollama gibt es keine lokalen Antworten.")
        }
        for problem in report.problems { push(.problem, problem) }

        refreshPermissionStates()

        // Einmal erteilt heißt einmal gefragt. Entscheidend ist allein, ob die
        // Aufnahme jetzt gerade funktioniert – nicht, ob seit dem letzten Start
        // eine Prüfsumme gewandert ist und schon gar nicht, ob zufällig jemand
        // spricht. Deshalb eine stille Kurzprüfung statt einer Rückfrage.
        let canCapture = await SystemAudioPermission.canCapture(backend: settings.systemAudioBackend)
        if canCapture {
            systemAudioPermission = .granted
            if !settings.systemAudioVerified
                || settings.verifiedCodeHash != SystemAudioPermission.codeHash {
                settings.systemAudioVerified = true
                settings.verifiedCodeHash = SystemAudioPermission.codeHash
            }
        } else {
            // Nur wenn die Aufnahme wirklich nicht geht, wird gefragt.
            if settings.systemAudioVerified {
                push(.problem, "Der Systemton lässt sich nicht mehr aufnehmen – die Freigabe muss erneut erteilt werden.")
            }
            systemAudioPermission = SystemAudioPermission.isGranted ? .silent : .denied
            showOnboarding()
        }

        availableLocales = await SpeechAssets.availableLocales()
        if !SpeechAssets.isAvailable {
            push(.problem, "Die lokale Spracherkennung ist auf diesem Mac nicht verfügbar.")
        }

        // Gilt ab jetzt für jedes Fenster der App, auch für später erzeugte.
        WindowPrivacy.apply(hidden: settings.overlayHiddenFromScreenSharing)

        if settings.launchOverlayOnStart { showOverlay() }

        // Everything the user needs is now in place – start listening without
        // making them press anything.
        if settings.autoStartSession { await autoStartIfReady() }
    }

    // MARK: - Ersteinrichtung

    /// Beschafft, was auf diesem Mac fehlt, und spiegelt den Fortschritt in die
    /// Oberfläche.
    ///
    /// Sichtbar ist das aus zwei Gründen und nicht wirklich „im Hintergrund":
    /// Es werden Gigabyte über die Leitung geholt, und der Nutzer soll sehen,
    /// woran es liegt, wenn die App noch nicht antwortet. Klicken muss er
    /// nichts – die Einrichtung läuft von selbst durch.
    private func runDependencySetup() async -> DependencySetup.Report {
        let plan = await makeSetupPlan()

        // Fehlt Ollama, dauert das mehrere Minuten. Dann gehört das Fenster auf
        // den Schirm, sonst sitzt jemand vor einer Menüleiste, die nichts tut.
        if !OllamaSupervisor.isInstalledAnywhere && plan.installsOllama {
            showOnboarding()
        }

        return await DependencySetup.run(client: coordinator.client, plan: plan) { [weak self] progress in
            Task { @MainActor in self?.setupProgress = progress }
        }
    }

    private func makeSetupPlan() async -> DependencySetup.Plan {
        guard settings.installMissingDependencies else {
            return DependencySetup.Plan(installsOllama: false, pullsModel: nil, speechLocales: [])
        }
        // Erkennungsdaten nur für Sprachen, die wirklich fehlen.
        let known = await SpeechAssets.availableLocales()
        let wanted = [settings.systemAudioLocale, settings.microphoneLocale]
        let missing = Set(wanted).filter { identifier in
            guard let entry = known.first(where: { $0.identifier == identifier }) else { return false }
            return !entry.isInstalled
        }
        return DependencySetup.Plan(
            installsOllama: true,
            pullsModel: ModelCatalog.preferredHelper.name,
            speechLocales: wanted.filter { missing.contains($0) }
        )
    }

    /// Erneuter Anlauf, wenn beim ersten etwas schiefging.
    func retryDependencySetup() {
        guard setupProgress == nil else { return }
        Task { await bootstrap() }
    }

    /// True when the app can start on its own: a model is installed and macOS
    /// lets us hear the system.
    var isReadyToListen: Bool {
        ollamaReachable
            && !settings.qualityModel.isEmpty
            && installedModels.contains { $0.name == settings.qualityModel }
            && SystemAudioPermission.isGranted
    }

    private func autoStartIfReady() async {
        guard !sessionState.isRunning else { return }
        guard isReadyToListen else { return }
        await start()
    }

    func refreshModels() async {
        guard let models = try? await coordinator.client.installedModels() else { return }
        installedModels = models

        // The user picks one model; the small helper follows from it.
        if settings.qualityModel.isEmpty
            || !models.contains(where: { $0.name == settings.qualityModel }) {
            settings.qualityModel = ModelCatalog.autoSelect(from: models).quality
        }
        if !settings.qualityModel.isEmpty {
            settings.fastModel = ModelCatalog.helperModel(
                for: settings.qualityModel, installed: models
            )
        }
    }

    // MARK: - Modellauswahl

    /// The single choice the user makes. Everything else follows: download if
    /// needed, load into memory, and start listening.
    func selectModel(_ name: String) {
        Task {
            let installed = installedModels.contains { $0.name == name }
            if !installed {
                guard await pullAndWait(name) else { return }
            }

            settings.qualityModel = name
            settings.fastModel = ModelCatalog.helperModel(for: name, installed: installedModels)

            // Ohne kleines Hilfsmodell laufen Übersetzung und Frageerkennung auf
            // dem großen Modell. Das funktioniert, ist aber langsamer – deshalb
            // wird es angeboten, nicht ungefragt heruntergeladen. Wer nur ein
            // Modell auf der Platte haben will, soll auch nur eines bekommen.
            modelStatus = "Modell wird geladen …"
            await coordinator.pipeline.warmUp()
            modelStatus = nil

            if settings.autoStartSession {
                if sessionState.isRunning {
                    restartCapture()
                } else {
                    await autoStartIfReady()
                }
            }
        }
    }

    /// True, wenn Übersetzung und Frageerkennung mangels kleinem Modell auf
    /// dem großen Antwortmodell mitlaufen.
    var helperIsMissing: Bool {
        !settings.qualityModel.isEmpty
            && settings.fastModel == settings.qualityModel
            && (ModelCatalog.profile(for: settings.qualityModel)?.approximateGigabytes ?? 0) > 4
            && !installedModels.contains { $0.name == ModelCatalog.preferredHelper.name }
    }

    /// Lädt das kleine Hilfsmodell – ausschließlich auf ausdrücklichen Wunsch.
    func installHelperModel() {
        Task {
            guard await pullAndWait(ModelCatalog.preferredHelper.name) else { return }
            settings.fastModel = ModelCatalog.helperModel(
                for: settings.qualityModel, installed: installedModels
            )
            modelStatus = "Modell wird geladen …"
            await coordinator.pipeline.warmUp()
            modelStatus = nil
            if sessionState.isRunning { restartCapture() }
        }
    }

    /// Downloads a model and reports progress; returns whether it is ready.
    private func pullAndWait(_ name: String) async -> Bool {
        pullStatus = "Lade \(name) …"
        pullFraction = 0
        do {
            for try await progress in coordinator.client.pull(model: name) {
                pullStatus = "\(name): \(progress.status)"
                pullFraction = progress.fraction
            }
            pullStatus = nil
            await refreshModels()
            return true
        } catch {
            pullStatus = nil
            push(.problem, "Download von \(name) fehlgeschlagen: \(error.localizedDescription)")
            return false
        }
    }

    // MARK: - Session control

    func toggleSession() {
        Task { sessionState.isRunning ? await stop() : await start() }
    }

    /// Öffnet den Bereich, in dem die Audio-Berechtigung erteilt wird.
    func openAudioPrivacySettings() {
        SystemAudioPermission.openSettings(backend: settings.systemAudioBackend)
    }

    func start() async {
        guard !sessionState.isRunning else { return }
        needsAudioPermission = false
        if !ollamaReachable {
            guard await recoverOllama() else { return }
        }
        guard !settings.fastModel.isEmpty, !settings.qualityModel.isEmpty else {
            push(.problem, "Es ist noch kein Modell gewählt. Einstellungen › Modelle – dort ein Antwort- und ein Schnellmodell auswählen.")
            return
        }
        isBusy = true
        defer { isBusy = false }
        do {
            try await coordinator.start()
            showOverlay()
        } catch {
            push(.problem, Self.actionable("Das Zuhören ließ sich nicht starten", error))
        }
    }

    func stop() async {
        await coordinator.stop()
    }

    /// Leert Oberfläche und Pipeline – in dieser Reihenfolge.
    ///
    /// Vorher stand das Leeren der Oberfläche **hinter** dem `await`. In dem
    /// Fenster dazwischen läuft die Erkennung weiter: der Zwangsabschluss nach
    /// 0,6 s Stille finalisiert die gerade gesprochene Äußerung, sie wird
    /// eingespeist und als Zeile angehängt – und danach räumte `removeAll()`
    /// genau diese Zeile wieder weg. Sie blieb dauerhaft unsichtbar, obwohl
    /// die Pipeline sie kannte, und auch ihre nachgelieferte Übersetzung fand
    /// keine Zeile mehr. Genau das sah aus wie „zeigt nicht mehr an, was
    /// gerade aufgenommen wird“. Synchron geleert kann nichts mehr
    /// dazwischenrutschen: alles ab dem Klick bleibt stehen.
    func clearConversation() {
        rows.removeAll()
        answers.removeAll()
        partials.removeAll()
        memory = MemorySnapshot()
        recentAnswerLatencies.removeAll()
        Task { await coordinator.resetConversation() }
    }

    /// Kann gerade überhaupt geantwortet werden?
    ///
    /// Ohne laufende Sitzung gibt es keine letzte Äußerung, auf die sich eine
    /// Antwort beziehen könnte, und ohne erreichbares Ollama niemanden, der
    /// sie schreibt.
    var canAnswerNow: Bool {
        sessionState.isRunning && ollamaReachable
    }

    /// Erzwingt eine Antwort auf die letzte Äußerung.
    ///
    /// Geht das gerade nicht, wird das **gesagt**. Vorher passierte sichtbar
    /// nichts: der Knopf im Overlay war im Gegensatz zum Menüpunkt nie
    /// deaktiviert, und das globale Kürzel ⌥⌘A ist ohnehin immer scharf. Wer es
    /// mitten im Gespräch drückt, soll nicht raten müssen, ob die App ihn
    /// gehört hat.
    func answerNow() {
        guard canAnswerNow else {
            if !sessionState.isRunning {
                push(.problem, "AlfredHelp hört gerade nicht zu – mit ⌥⌘L starten.")
            } else {
                Task { await recoverOllama() }
            }
            return
        }
        Task { await coordinator.answerNow() }
    }

    /// Beantwortet die angeklickte Transkriptzeile – der Rettungsanker, wenn
    /// die automatische Erkennung eine Frage übersehen hat.
    func answerUtterance(_ id: UUID) {
        guard ollamaReachable else {
            Task { await recoverOllama() }
            return
        }
        Task { await coordinator.answer(utteranceID: id) }
    }

    func restartCapture() {
        Task {
            isBusy = true
            defer { isBusy = false }
            do {
                try await coordinator.restart()
            } catch {
                push(.problem, Self.actionable("Die Aufnahme ließ sich nicht neu starten", error))
            }
        }
    }

    // MARK: - Berechtigungen

    func refreshPermissionStates() {
        systemAudioPermission = SystemAudioPermission.isGranted ? .granted : .denied
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: microphonePermission = .granted
        case .notDetermined: microphonePermission = .unknown
        default: microphonePermission = .denied
        }
    }

    func showOnboarding() {
        if onboardingController == nil {
            onboardingController = OnboardingWindowController(model: self)
        }
        refreshPermissionStates()
        onboardingController?.show()
    }

    func requestSystemAudioPermission() {
        // Zeigt den macOS-Dialog. Danach ist ein Neustart der Anwendung nötig,
        // weil macOS die Entscheidung erst dem nächsten Prozessstart mitgibt.
        let granted = SystemAudioPermission.request()
        if granted {
            verifySystemAudio()
        } else {
            systemAudioPermission = .denied
            push(.info, "Bitte „AlfredHelp“ in den Systemeinstellungen aktivieren und die App neu starten.")
        }
    }

    func requestMicrophonePermission() {
        Task {
            _ = await MicrophoneCapture.requestAccess()
            refreshPermissionStates()
        }
    }

    /// Prüft, ob die Aufnahme läuft.
    ///
    /// Ausschlaggebend ist, dass überhaupt Puffer ankommen – nicht, ob gerade
    /// jemand spricht. Wer die Freigabe in einem stillen Moment erteilt, soll
    /// nicht vor einem gesperrten „Fertig“-Knopf sitzen und raten, was fehlt.
    /// Der Pegel wird zusätzlich gemeldet, wenn zufällig Ton lief.
    func verifySystemAudio() {
        guard !isVerifyingAudio else { return }
        isVerifyingAudio = true
        Task {
            let result = await SystemAudioPermission.verify(backend: settings.systemAudioBackend, seconds: 4)
            isVerifyingAudio = false

            guard result.frames > 0 else {
                systemAudioPermission = .denied
                return
            }
            systemAudioPermission = result.peak > 0.002 ? .working(peak: result.peak) : .granted
            needsAudioPermission = false
            settings.systemAudioVerified = true
            settings.verifiedCodeHash = SystemAudioPermission.codeHash
            // Freigabe steht – ab hier braucht es keinen weiteren Klick.
            if settings.autoStartSession { await autoStartIfReady() }
        }
    }

    // MARK: - Overlay

    func showOverlay() {
        if overlayController == nil {
            overlayController = OverlayWindowController(model: self)
        }
        overlayController?.show()
        overlayVisible = true
    }

    func hideOverlay() {
        overlayController?.hide()
        overlayVisible = false
    }

    func toggleOverlay() {
        overlayVisible ? hideOverlay() : showOverlay()
    }

    func applyOverlayPreferences() {
        overlayController?.applyPreferences()
        WindowPrivacy.apply(hidden: settings.overlayHiddenFromScreenSharing)
    }

    // MARK: - Models

    func pull(model name: String) {
        Task {
            pullStatus = "Lade \(name) …"
            pullFraction = 0
            do {
                for try await progress in coordinator.client.pull(model: name) {
                    pullStatus = "\(name): \(progress.status)"
                    pullFraction = progress.fraction
                }
                pullStatus = nil
                await refreshModels()
                push(.info, "\(name) ist bereit.")
            } catch {
                pullStatus = nil
                push(.problem, Self.actionable("\(name) ließ sich nicht laden", error))
            }
        }
    }

    // MARK: - Export

    func transcriptMarkdown() -> String {
        var lines = ["# Gesprächsprotokoll", "", "_\(Branding.signature)_", ""]
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        for row in rows {
            let time = formatter.string(from: row.timestamp)
            lines.append("**\(time) · \(row.source.speakerLabel)**")
            if let german = row.german, german != row.original {
                lines.append(german)
                lines.append("<sub>\(row.original)</sub>")
            } else {
                lines.append(row.original)
            }
            lines.append("")
        }
        if !answers.isEmpty {
            lines.append("## Antwortvorschläge")
            lines.append("")
            for answer in answers.reversed() {
                lines.append("**\(answer.question)**")
                lines.append("")
                lines.append(answer.text)
                lines.append("")
            }
        }
        lines.append("")
        lines.append("---")
        lines.append("_Erstellt mit \(Branding.signature) – vollständig lokal._")
        return lines.joined(separator: "\n")
    }

    // MARK: - Events

    private func apply(_ event: PipelineEvent) {
        switch event {
        case .partialTranscript(let source, let text):
            partials[source] = text

        case .utteranceAdded(let utterance):
            // Es kommt Text an – die Aufnahmekette funktioniert also. Ein noch
            // stehendes Berechtigungs-Banner (etwa vom Stille-Wächter, der in
            // einem ruhigen Meeting angeschlagen hat) wäre ab jetzt falsch.
            if needsAudioPermission && utterance.source == .system {
                needsAudioPermission = false
                systemAudioPermission = .granted
            }
            partials[utterance.source] = ""
            rows.append(TranscriptRow(
                id: utterance.id,
                source: utterance.source,
                original: utterance.original,
                german: utterance.german,
                isTranslating: utterance.german == nil && settings.translationEnabled
                    && !settings.systemAudioIsGerman,
                timestamp: utterance.createdAt
            ))
            if rows.count > maximumRows { rows.removeFirst(rows.count - maximumRows) }

        case .translation(let id, let german, let isFinal):
            guard let index = rows.firstIndex(where: { $0.id == id }) else { return }
            rows[index].german = german
            rows[index].isTranslating = !isFinal

        case .answerStarted(let card):
            answers.removeAll { $0.id == card.id }
            answers.insert(card, at: 0)
            if answers.count > 40 { answers.removeLast(answers.count - 40) }

        case .answerQuestionRefined(let id, let question):
            guard let index = answers.firstIndex(where: { $0.id == id }), !question.isEmpty else { return }
            answers[index].question = question

        case .answerDelta(let id, let text, let details):
            guard let index = answers.firstIndex(where: { $0.id == id }) else { return }
            if !text.isEmpty { answers[index].text = text }
            answers[index].details = details

        case .answerDiscarded(let id):
            answers.removeAll { $0.id == id }

        case .answerFinished(let card):
            guard let index = answers.firstIndex(where: { $0.id == card.id }) else { return }
            answers[index] = card
            if let latency = card.timeToFirstWordMilliseconds {
                recentAnswerLatencies.append(latency)
                if recentAnswerLatencies.count > 20 { recentAnswerLatencies.removeFirst() }
            }

        case .memory(let snapshot):
            memory = snapshot

        case .audioPermissionNeeded:
            // Ein stummer Ausgang liefert dieselben Nullpuffer wie eine
            // entzogene Freigabe. Das ist aber kein Berechtigungsproblem, also
            // wird auch nicht die Einrichtung aufgerissen.
            if let reason = OutputVolume.current.explanation {
                push(.info, "Kein Systemton: \(reason)")
            } else {
                needsAudioPermission = true
                systemAudioPermission = SystemAudioPermission.isGranted ? .silent : .denied
                push(.problem, "Kein Systemton – Freigabe für Systemaudioaufnahme prüfen.")
            }

        case .notice(let text):
            push(.info, text)

        case .failure(let text):
            push(.problem, text)
        }
    }

    /// Setzt eine Systemmeldung in einen Satz, der sagt, **was** nicht ging.
    ///
    /// `error.localizedDescription` allein ist eine Systemformulierung: sie
    /// beschreibt den technischen Zustand, nennt aber weder den Vorgang, an dem
    /// es lag, noch einen nächsten Schritt. Wer mitten in einer Besprechung
    /// „The operation couldn’t be completed" liest, weiß danach genauso viel
    /// wie davor.
    private static func actionable(_ what: String, _ error: Error) -> String {
        let detail = error.localizedDescription.trimmingCharacters(in: .whitespacesAndNewlines)
        // Fehler aus dem eigenen Code tragen ihren Rat schon in sich – die
        // Audio-Fehler etwa nennen den Bereich in den Systemeinstellungen
        // beim Namen. Solche Texte werden nicht verwässert.
        if error is LocalizedError, !detail.isEmpty {
            return "\(what): \(detail)"
        }
        return "\(what): \(detail) – erneut versuchen; bleibt es dabei, hilft ein Neustart von AlfredHelp."
    }

    /// Versucht, den lokalen Dienst selbst wieder ans Laufen zu bringen.
    ///
    /// Vorher stand hier „Ollama ist nicht erreichbar – bitte zuerst starten."
    /// Das widersprach der eigenen Zusage in den Einstellungen, dass AlfredHelp
    /// Ollama selbst startet – und verlangte vom Nutzer eine Handlung, für die
    /// es mit `OllamaSupervisor.ensureRunning` längst einen Weg gibt. Jetzt
    /// wird der Weg gegangen, statt ihn zu verlangen.
    @discardableResult
    private func recoverOllama() async -> Bool {
        push(.info, "Ollama antwortet nicht – wird gestartet …")
        let running = await OllamaSupervisor.ensureRunning(
            client: coordinator.client, timeout: .seconds(15)
        )
        ollamaReachable = running
        guard running else {
            push(.problem, OllamaSupervisor.isInstalledAnywhere
                 ? "Ollama ließ sich nicht starten. Einstellungen › Modelle › „Erneut prüfen“ – hilft das nicht, Ollama einmal von Hand beenden und neu öffnen."
                 : "Ollama fehlt auf diesem Mac. Einstellungen › Modelle › „Erneut prüfen“ holt es nach.")
            return false
        }
        ollamaVersion = (try? await coordinator.client.version()) ?? ""
        await refreshModels()
        push(.info, "Ollama läuft wieder.")
        return true
    }

    private func push(_ kind: Notice.Kind, _ text: String) {
        notices.append(Notice(kind: kind, text: text))
        if notices.count > 6 { notices.removeFirst(notices.count - 6) }
        let notice = notices.last!
        Task {
            try? await Task.sleep(for: .seconds(kind == .problem ? 12 : 6))
            notices.removeAll { $0.id == notice.id }
        }
    }

    var medianAnswerLatency: Int? {
        guard !recentAnswerLatencies.isEmpty else { return nil }
        let sorted = recentAnswerLatencies.sorted()
        return sorted[sorted.count / 2]
    }
}

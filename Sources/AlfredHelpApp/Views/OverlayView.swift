import SwiftUI
import AlfredHelpCore

struct OverlayView: View {
    @Bindable var model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            OverlayHeader(model: model)
            Divider().opacity(0.5)
            HSplitView {
                TranscriptPane(model: model)
                    .frame(minWidth: 260)
                AnswerPane(model: model)
                    .frame(minWidth: 280)
            }
            if let status = model.pullStatus {
                ProgressView(status, value: model.pullFraction)
                    .progressViewStyle(.linear)
                    .font(.caption)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
            }
            if model.needsAudioPermission {
                PermissionBanner(model: model)
            }
            NoticeBar(notices: model.notices)
        }
        // An opaque base under the material: a live transcript has to stay
        // readable over whatever the meeting window is showing.
        .background {
            ZStack {
                Rectangle().fill(.regularMaterial)
                Rectangle().fill(Color(nsColor: .windowBackgroundColor).opacity(0.80))
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: Theme.corner))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.corner)
                .strokeBorder(.white.opacity(0.08), lineWidth: 1)
        )
        .frame(minWidth: 560, minHeight: 280)
    }
}

private struct OverlayHeader: View {
    @Bindable var model: AppModel
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        HStack(spacing: 10) {
            Button {
                model.toggleSession()
            } label: {
                Label(
                    model.sessionState.isRunning ? "Stopp" : "Start",
                    systemImage: model.sessionState.isRunning ? "stop.fill" : "play.fill"
                )
                .font(.system(size: 12, weight: .semibold))
            }
            .buttonStyle(.borderedProminent)
            .tint(model.sessionState.isRunning ? .red : .accentColor)
            .disabled(model.isBusy)

            if model.sessionState.systemAudioActive {
                Pill(tint: Theme.sourceColor(.system)) {
                    Image(systemName: "speaker.wave.2.fill")
                    LevelMeter(level: model.sessionState.systemLevel, tint: Theme.sourceColor(.system))
                }
                .help("Systemaudio von „\(model.sessionState.tappedDevice)“")
            }
            if model.sessionState.microphoneActive {
                Pill(tint: Theme.sourceColor(.microphone)) {
                    Image(systemName: "mic.fill")
                    LevelMeter(level: model.sessionState.microphoneLevel, tint: Theme.sourceColor(.microphone))
                }
                .help("Mikrofon")
            }

            Spacer(minLength: 8)

            Watermark()

            if let latency = model.medianAnswerLatency {
                Pill(tint: Theme.latencyColor(latency)) {
                    Image(systemName: "bolt.fill")
                    Text("\(latency) ms")
                }
                .help("Median: gesprochenes Satzende bis erstes Antwortwort")
            }

            Pill(tint: model.ollamaReachable ? .secondary : .orange) {
                Image(systemName: model.ollamaReachable ? "cpu" : "exclamationmark.triangle.fill")
                Text(model.settings.qualityModel.isEmpty ? "kein Modell" : model.settings.qualityModel)
            }
            .help("Antwortmodell – läuft lokal über Ollama")

            Button {
                model.answerNow()
            } label: {
                Image(systemName: "sparkles")
            }
            .buttonStyle(.borderless)
            // Derselbe Zustand wie der gleichnamige Menüpunkt. Dass beide
            // dasselbe auslösen, aber unterschiedlich aussahen, war für den
            // Nutzer nicht zu erklären.
            .disabled(!model.canAnswerNow)
            .help(model.canAnswerNow
                  ? "Antwort zur letzten Äußerung erzeugen (⌥⌘A)"
                  : "Erst zuhören lassen (⌥⌘L) – dann lässt sich eine Antwort erzwingen")
            .accessibilityLabel("Antwort zur letzten Äußerung erzeugen")

            Menu {
                Button("Gespräch zurücksetzen", action: model.clearConversation)
                Button("Protokoll kopieren") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(model.transcriptMarkdown(), forType: .string)
                }
                Divider()
                Toggle("Originaltext anzeigen", isOn: $model.settings.showOriginalText)
                Toggle("Vor Bildschirmfreigabe verbergen", isOn: Binding(
                    get: { model.settings.overlayHiddenFromScreenSharing },
                    set: { model.settings.overlayHiddenFromScreenSharing = $0; model.applyOverlayPreferences() }
                ))
                Divider()
                Button("Einstellungen …") { openSettings() }
                Button("Overlay ausblenden") { model.hideOverlay() }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
    }
}

/// Erscheint, wenn der Tap läuft, aber stumm bleibt – der einzige Fall, in dem
/// der Nutzer selbst etwas tun muss.
private struct PermissionBanner: View {
    @Bindable var model: AppModel

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "waveform.slash")
            VStack(alignment: .leading, spacing: 1) {
                Text("Kein Systemton")
                    .font(.system(size: 12, weight: .semibold))
                Text("„AlfredHelp“ unter Datenschutz & Sicherheit › Bildschirm- & Systemaudioaufnahme aktivieren, danach neu starten.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("Einrichten") { model.showOnboarding() }
                .controlSize(.small)
            Button("Erneut versuchen") { model.restartCapture() }
                .controlSize(.small)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color.orange.opacity(0.14))
    }
}

private struct NoticeBar: View {
    let notices: [Notice]

    /// Was angezeigt wird, wenn mehreres ansteht.
    ///
    /// Nicht einfach das Jüngste: ein ungelöstes Problem – „Kein Systemton,
    /// Freigabe prüfen" – verschwand sonst, sobald irgendeine belanglose
    /// Meldung nachrückte. Der Nutzer saß dann im Gespräch vor einer stummen
    /// App ohne jeden Hinweis. Probleme haben deshalb Vorrang, solange sie
    /// stehen; unter gleichrangigen gewinnt weiterhin das Jüngste.
    private var current: Notice? {
        notices.last { $0.kind == .problem } ?? notices.last
    }

    var body: some View {
        if let notice = current {
            HStack(spacing: 6) {
                Image(systemName: notice.kind == .problem
                      ? "exclamationmark.triangle.fill" : "info.circle")
                Text(notice.text)
                    .lineLimit(2)
                Spacer()
            }
            .font(.system(size: 11))
            .foregroundStyle(notice.kind == .problem ? Color.orange : Color.secondary)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(notice.kind == .problem ? Color.orange.opacity(0.1) : Color.clear)
            .transition(.opacity)
        }
    }
}

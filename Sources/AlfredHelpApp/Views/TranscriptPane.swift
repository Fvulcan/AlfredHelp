import SwiftUI
import AlfredHelpCore

struct TranscriptPane: View {
    @Bindable var model: AppModel
    /// Zeiger über dem Verlauf: dann will der Nutzer etwas anklicken, und der
    /// Verlauf muss stillhalten.
    @State private var pointerInside = false

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    if model.rows.isEmpty && livePartial == nil {
                        EmptyHint(
                            icon: "waveform",
                            title: "Noch nichts gehört",
                            detail: model.sessionState.isRunning
                                ? "Sobald jemand spricht, erscheint hier die Transkription."
                                : "Auf Start drücken, dann läuft alles mit – egal aus welcher App der Ton kommt."
                        )
                        .padding(.top, 40)
                    }

                    ForEach(model.rows) { row in
                        TranscriptRowView(
                            row: row,
                            showOriginal: model.settings.showOriginalText,
                            // Nur die Gegenseite: ein Klick behandelt die Zeile
                            // als Frage, falls die Erkennung sie übersehen hat.
                            onAnswer: row.source == .system
                                ? { model.answerUtterance(row.id) }
                                : nil
                        )
                        .id(row.id)
                    }

                    if let partial = livePartial {
                        LivePartialView(text: partial.text, source: partial.source)
                            .id("live")
                    }
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 10)
            }
            .onChange(of: model.rows.count) { previous, current in
                scrollToEnd(proxy)
                // Nach „Gespräch zurücksetzen“ steht der ScrollView noch auf
                // dem Versatz des alten, langen Verlaufs, und beim Leeren
                // scrollt gar nichts (es gibt kein Ziel). Die erste Zeile des
                // neuen Gesprächs ist im LazyVStack in derselben Layoutrunde
                // noch nicht platziert – ein sofortiges scrollTo läuft deshalb
                // ins Leere und die Zeile bleibt außerhalb des Sichtfensters.
                if previous == 0 && current > 0 { scrollToEndAfterLayout(proxy) }
            }
            .onChange(of: livePartial?.text) { previous, current in
                // Ohne Animation: die Teilerkennung ändert sich mehrmals pro
                // Sekunde. Eine dauernd laufende Scroll-Animation verschluckt
                // Klicks auf die Zeilenknöpfe – genau das ließ den Knopf
                // „hängen“.
                scrollToEnd(proxy, animated: false)
                if previous == nil && current != nil { scrollToEndAfterLayout(proxy) }
            }
            .onHover { inside in
                pointerInside = inside
                // Zeiger weg: der Verlauf springt wieder ans Ende und läuft
                // von selbst weiter mit.
                if !inside { scrollToEnd(proxy) }
            }
        }
        .background(.clear)
    }

    private var livePartial: (source: AudioSourceKind, text: String)? {
        for source in [AudioSourceKind.system, .microphone] {
            if let text = model.partials[source], !text.isEmpty {
                return (source, text)
            }
        }
        return nil
    }

    private func scrollToEnd(_ proxy: ScrollViewProxy, animated: Bool = true) {
        // Solange der Zeiger über dem Verlauf steht, wird nicht gescrollt.
        // Sonst wandert die Zeile, die der Nutzer gerade anklicken will, unter
        // dem Mauszeiger weg – bei laufender Erkennung mehrmals pro Sekunde.
        guard !pointerInside else { return }
        let scroll = {
            if livePartial != nil {
                proxy.scrollTo("live", anchor: .bottom)
            } else if let last = model.rows.last {
                proxy.scrollTo(last.id, anchor: .bottom)
            }
        }
        if animated {
            withAnimation(.easeOut(duration: 0.18), scroll)
        } else {
            scroll()
        }
    }

    /// Dasselbe eine Layoutrunde später – für Inhalte, die es im Moment des
    /// `onChange` noch gar nicht auf dem Bildschirm gibt.
    private func scrollToEndAfterLayout(_ proxy: ScrollViewProxy) {
        Task { @MainActor in
            await Task.yield()
            scrollToEnd(proxy)
        }
    }
}

private struct TranscriptRowView: View {
    let row: TranscriptRow
    let showOriginal: Bool
    /// Vorhanden bei Zeilen der Gegenseite: beantwortet die Äußerung auf Klick
    /// als Frage – ohne Veto durch Heuristik oder Klassifikator.
    let onAnswer: (() -> Void)?

    @State private var hovering = false
    @State private var asked = false

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Circle()
                    .fill(Theme.sourceColor(row.source))
                    .frame(width: 6, height: 6)
                Text(row.source.speakerLabel)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Theme.sourceColor(row.source))
                Text(row.timestamp, format: .dateTime.hour().minute().second())
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
                if row.isTranslating {
                    ProgressView().controlSize(.mini).scaleEffect(0.6)
                }
                if onAnswer != nil {
                    Spacer(minLength: 4)
                    Button(action: triggerAnswer) {
                        Image(systemName: asked ? "checkmark.circle.fill" : "questionmark.bubble")
                            .font(.system(size: 13))
                            .foregroundStyle(askButtonColor)
                            // Ein 13-pt-Symbol ist als Ziel zu klein, wenn der
                            // Verlauf gerade mitläuft. Die Trefferfläche ist
                            // deshalb deutlich größer als das Symbol.
                            .frame(width: 26, height: 22)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Als Frage beantworten – falls die automatische Erkennung sie übersehen hat")
                }
            }

            Text(row.german ?? row.original)
                .font(.system(size: 14))
                .textSelection(.enabled)
                .foregroundStyle(.primary)

            if showOriginal, let german = row.german, german != row.original {
                Text(row.original)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .background(
            (hovering && onAnswer != nil) ? Color.primary.opacity(0.05) : Color.clear,
            in: RoundedRectangle(cornerRadius: 6)
        )
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .contextMenu {
            if let onAnswer {
                Button("Als Frage beantworten", action: { triggerAnswer(onAnswer) })
            }
            Button("Text kopieren") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(row.german ?? row.original, forType: .string)
            }
        }
    }

    private var askButtonColor: Color {
        if asked { return .green }
        return hovering ? Color.accentColor : Color.secondary.opacity(0.45)
    }

    private func triggerAnswer() {
        guard let onAnswer else { return }
        triggerAnswer(onAnswer)
    }

    /// Kurze Bestätigung am Knopf – die Antwortkarte selbst erscheint rechts.
    private func triggerAnswer(_ action: () -> Void) {
        action()
        asked = true
        Task {
            try? await Task.sleep(for: .seconds(2))
            asked = false
        }
    }
}

private struct LivePartialView: View {
    let text: String
    let source: AudioSourceKind

    var body: some View {
        HStack(alignment: .top, spacing: 6) {
            Circle()
                .fill(Theme.sourceColor(source))
                .frame(width: 6, height: 6)
                .padding(.top, 6)
            Text(text)
                .font(.system(size: 14))
                .foregroundStyle(.secondary)
                .italic()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct EmptyHint: View {
    let icon: String
    let title: String
    let detail: String

    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: icon)
                .font(.system(size: 22))
                .foregroundStyle(.tertiary)
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.secondary)
            Text(detail)
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 20)
    }
}

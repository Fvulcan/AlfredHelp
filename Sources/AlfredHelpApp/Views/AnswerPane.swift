import SwiftUI
import AlfredHelpCore

struct AnswerPane: View {
    @Bindable var model: AppModel

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 10) {
                if !model.memory.isEmpty {
                    MemoryCard(memory: model.memory)
                }

                if model.answers.isEmpty {
                    EmptyHint(
                        icon: "sparkles",
                        title: "Keine Frage erkannt",
                        detail: "Stellt die Gegenseite eine Frage, erscheint hier automatisch eine Antwort. Wurde eine Frage übersehen: links im Transkript auf die Sprechblase der Zeile klicken. ⌥⌘A beantwortet die letzte Äußerung."
                    )
                    .padding(.top, 40)
                }

                ForEach(model.answers) { answer in
                    // Nur die oberste Karte darf sich melden. Wäre das an
                    // „ist neu" statt an der Position festgemacht, blitzte beim
                    // Zurückscrollen jede Karte erneut auf.
                    AnswerCardView(
                        answer: answer,
                        isNewest: answer.id == model.answers.first?.id
                    )
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            // Die neue Karte schiebt sich oben herein, statt schlagartig da zu
            // sein. Wer nebenbei hinsieht, nimmt eine Bewegung wahr – einen
            // Zustandswechsel ohne Bewegung nicht.
            .animation(.easeOut(duration: 0.22), value: model.answers.map(\.id))
        }
    }
}

private struct AnswerCardView: View {
    let answer: AnswerCard
    /// Steht diese Karte gerade oben? Nur dann wird sie kurz hervorgehoben.
    var isNewest = false
    @State private var copied = false
    @State private var showsDetails = false
    /// Blendet nach kurzer Zeit von selbst wieder ab. Ein Rahmen, der bleibt,
    /// wäre nach der dritten Frage nur noch Dekoration.
    @State private var highlighted = false

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .top, spacing: 6) {
                Image(systemName: answer.wasManuallyTriggered ? "hand.tap.fill" : "questionmark.bubble.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(.tint)
                    .padding(.top, 2)
                Text(answer.question)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.primary)
                    .textSelection(.enabled)
                Spacer(minLength: 4)
                if let latency = answer.timeToFirstWordMilliseconds {
                    Text("\(latency) ms")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(Theme.latencyColor(latency))
                        .help("Vom Satzende bis zum ersten Antwortwort")
                }
            }

            if answer.text.isEmpty && !answer.isComplete {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small).scaleEffect(0.7)
                    Text("denkt nach …")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            } else {
                // Der Satz zum Vorlesen – bewusst größer als alles andere auf
                // der Karte, weil er im Gespräch abgelesen wird.
                Text(answer.text)
                    .font(.system(size: 15, weight: .medium))
                    .lineSpacing(2)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if !answer.details.isEmpty {
                DisclosureGroup(isExpanded: $showsDetails) {
                    Text(answer.details)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 4)
                } label: {
                    Text(showsDetails ? "Weniger" : "Ausführlich")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                .disclosureGroupStyle(.automatic)
            }

            if let error = answer.errorMessage {
                Text(error)
                    .font(.system(size: 11))
                    .foregroundStyle(.orange)
            }

            HStack(spacing: 8) {
                Button {
                    NSPasteboard.general.clearContents()
                    // Kopiert wird der vorlesbare Satz, nicht der Hintergrund.
                    NSPasteboard.general.setString(answer.text, forType: .string)
                    copied = true
                    Task {
                        try? await Task.sleep(for: .seconds(1.5))
                        copied = false
                    }
                } label: {
                    Label(copied ? "Kopiert" : "Kopieren", systemImage: copied ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 10))
                }
                .buttonStyle(.borderless)
                .disabled(answer.text.isEmpty)

                if let speed = answer.tokensPerSecond, speed > 0 {
                    Text("\(Int(speed)) Tok/s")
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                }
                Spacer()
                Text(answer.spoken)
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        }
        .padding(10)
        .cardBackground()
        // Ein Akzentrahmen für zwei Sekunden. Kein Ton, kein Aufblitzen: die
        // App läuft während einer Besprechung und darf den Nutzer nicht
        // erschrecken – sie muss ihn nur darauf stoßen, dass etwas Neues da ist.
        .overlay(
            RoundedRectangle(cornerRadius: Theme.cardCorner)
                .strokeBorder(Color.accentColor, lineWidth: 1.5)
                .opacity(highlighted ? 1 : 0)
        )
        .animation(.easeOut(duration: 0.45), value: highlighted)
        .task(id: answer.id) {
            guard isNewest else { return }
            highlighted = true
            try? await Task.sleep(for: .seconds(2))
            highlighted = false
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityText)
    }

    /// Für VoiceOver in der Reihenfolge, in der es zählt: erst die Frage, dann
    /// der Satz zum Vorlesen. Die Kennzahlen bleiben außen vor.
    private var accessibilityText: String {
        var parts = ["Frage: \(answer.question)"]
        if answer.text.isEmpty && !answer.isComplete {
            parts.append("Antwort wird geschrieben")
        } else {
            parts.append("Antwort: \(answer.text)")
        }
        if !answer.details.isEmpty { parts.append("Hintergrund verfügbar") }
        if let error = answer.errorMessage { parts.append("Fehler: \(error)") }
        return parts.joined(separator: ". ")
    }
}

private struct MemoryCard: View {
    let memory: MemorySnapshot
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                withAnimation(.easeInOut(duration: 0.15)) { expanded.toggle() }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "brain")
                        .font(.system(size: 11))
                    Text("Gesprächsgedächtnis")
                        .font(.system(size: 11, weight: .semibold))
                    Spacer()
                    Image(systemName: expanded ? "chevron.up" : "chevron.down")
                        .font(.system(size: 9))
                }
                .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)

            if expanded {
                if !memory.summary.isEmpty {
                    Text(memory.summary)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
                if !memory.keyPoints.isEmpty {
                    BulletList(title: "Kernpunkte", items: memory.keyPoints)
                }
                if !memory.openPoints.isEmpty {
                    BulletList(title: "Offen", items: memory.openPoints)
                }
            } else if !memory.openPoints.isEmpty {
                Text("\(memory.openPoints.count) offene Punkte")
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(10)
        .cardBackground()
    }
}

private struct BulletList: View {
    let title: String
    let items: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.tertiary)
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                HStack(alignment: .top, spacing: 4) {
                    Text("·").foregroundStyle(.tertiary)
                    Text(item)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
            }
        }
    }
}

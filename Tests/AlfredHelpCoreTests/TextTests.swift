import Testing
import Foundation
@testable import AlfredHelpCore

@Suite("Satzsegmentierung")
struct SentenceTests {

    @Test("Trennt an Satzzeichen und behält den Rest")
    func splitsSentences() {
        let (complete, remainder) = TextUtilities.splitSentences(
            "Das ist der erste Satz. Und hier der zweite! Der dritte ist noch nicht"
        )
        #expect(complete == ["Das ist der erste Satz.", "Und hier der zweite!"])
        #expect(remainder == "Der dritte ist noch nicht")
    }

    @Test("Abkürzungen beenden keinen Satz")
    func keepsAbbreviations() {
        let (complete, remainder) = TextUtilities.splitSentences("Wir nutzen z.B. Postgres")
        #expect(complete.isEmpty)
        #expect(remainder == "Wir nutzen z.B. Postgres")
    }

    @Test("Zahlen mit Punkt beenden keinen Satz")
    func keepsOrdinals() {
        let (complete, _) = TextUtilities.splitSentences("Der Termin ist am 3. März geplant")
        #expect(complete.isEmpty)
    }

    @Test("Fragezeichen am Ende schließt den Satz ab")
    func closesOnQuestionMark() {
        let (complete, remainder) = TextUtilities.splitSentences("Wie lange dauert das?")
        #expect(complete == ["Wie lange dauert das?"])
        #expect(remainder.isEmpty)
    }

    @Test("Anführungszeichen nach dem Satzzeichen gehören noch dazu")
    func keepsTrailingQuotes() {
        let (complete, _) = TextUtilities.splitSentences("Er sagte \"das passt.\" Danach ging er")
        #expect(complete.first == "Er sagte \"das passt.\"")
    }
}

@Suite("Frageerkennung (Heuristik)")
struct QuestionHeuristicTests {

    @Test("Eindeutige Fragen liegen hoch", arguments: [
        "How long does a full reindex take?",
        "Was kostet die Lizenz im Jahr?",
        "Pourquoi est-ce que le service est tombé ?",
        "¿Cuándo podemos firmar el contrato?",
        "Can you walk us through the architecture?"
    ])
    func detectsQuestions(_ text: String) {
        #expect(TextUtilities.questionLikelihood(text) >= 0.6)
    }

    @Test("Aussagen liegen niedrig", arguments: [
        "I'll run it on staging tonight and report back tomorrow.",
        "Der Dienst war etwa vierzig Minuten ausgefallen.",
        "Both runs gave nearly identical numbers, so I trust the result.",
        "Genau, das passt zu unserer Dokumentation."
    ])
    func ignoresStatements(_ text: String) {
        #expect(TextUtilities.questionLikelihood(text) < 0.35)
    }

    @Test("Bitten ohne Fragezeichen werden erkannt")
    func detectsRequests() {
        #expect(TextUtilities.questionLikelihood("Tell me about a time you debugged consumer lag.") >= 0.35)
        #expect(TextUtilities.questionLikelihood("Erkläre uns kurz den Unterschied.") >= 0.35)
    }

    @Test("Kurze Einwürfe lösen nichts aus")
    func ignoresBackchannels() {
        #expect(TextUtilities.questionLikelihood("Ja genau") < 0.3)
        #expect(TextUtilities.questionLikelihood("Okay") < 0.3)
    }

    @Test("Füllwörter am Satzanfang verdecken die Frage nicht", arguments: [
        "Also, wie machen wir jetzt weiter",
        "Ja und was bedeutet das für den Zeitplan?",
        "Okay, und wer übernimmt dann das Testing",
        "Sag mal, was kostet das Ganze",
        "So, and what happens after the rollout",
        "Well, how does the failover work then",
        "Right, so what's the timeline for phase two"
    ])
    func detectsFillerQuestions(_ text: String) {
        #expect(TextUtilities.questionLikelihood(text) >= 0.6, "\(text)")
    }

    @Test("Bestätigungs-Anhängsel ohne Fragezeichen werden erkannt", arguments: [
        "Das schaffen wir bis Freitag, oder",
        "Die Schnittstelle bleibt so stabil, richtig",
        "Das war so abgesprochen, korrekt",
        "That matches your numbers, right"
    ])
    func detectsTagsWithoutQuestionMark(_ text: String) {
        #expect(TextUtilities.questionLikelihood(text) >= 0.6, "\(text)")
    }

    @Test("Elliptische Kurzfragen gehen zur Prüfung statt verloren", arguments: [
        "Wie lange", "Wie viel denn", "How many", "Wozu"
    ])
    func detectsEllipticalQuestions(_ text: String) {
        // Mittlere Konfidenz: nicht verlieren, aber der Klassifikator prüft
        // mit Kontext, ob es wirklich eine Frage oder ein Bruchstück war.
        #expect(TextUtilities.questionLikelihood(text) >= 0.35, "\(text)")
    }

    @Test("Höfliche Bitten mit bitte/please werden erkannt")
    func detectsPoliteRequests() {
        #expect(TextUtilities.questionLikelihood("Bitte erklären Sie kurz den Rollback-Prozess.") >= 0.6)
        #expect(TextUtilities.questionLikelihood("Please walk us through the incident timeline.") >= 0.6)
    }

    @Test("Kontraktionen zählen als Frageeinstieg")
    func detectsContractions() {
        #expect(TextUtilities.questionLikelihood("What's the current error rate") >= 0.6)
        #expect(TextUtilities.questionLikelihood("Isn't that covered by the retry logic") >= 0.35)
    }

    @Test("An den Zuhörer gerichtete Aussagen gehen zur Modellprüfung", arguments: [
        "Ich bin gespannt, wie ihr das gelöst habt.",
        "Mich interessiert vor allem, wie ihr die Last verteilt.",
        "Ich bin neugierig, was du davon hältst.",
        "I'm interested in how you scaled that to ten thousand users."
    ])
    func detectsListenerDirectedStatements(_ text: String) {
        let value = TextUtilities.questionLikelihood(text)
        // Muss die Schwelle überleben …
        #expect(value >= 0.35, "\(text) → \(value)")
        // … darf aber nie ohne Modellprüfung sofort antworten.
        #expect(value < 0.95, "\(text) → \(value)")
    }

    @Test("Die Anrede-Stufe liegt genau auf der einstellbaren Schwelle")
    func listenerTierConfidence() {
        // 0,40 ist der Wert, den der Regler in den Einstellungen ein- und
        // ausschaltet: darunter prüft das Modell mit, darüber nicht mehr.
        #expect(TextUtilities.questionLikelihood("Ich bin gespannt, wie ihr das gelöst habt.") == 0.4)
    }

    @Test("Anrede allein macht noch keine Frage")
    func addressAloneIsNotEnough() {
        #expect(TextUtilities.questionLikelihood("Ich schicke dir gleich die Unterlagen.") < 0.35)
        #expect(TextUtilities.questionLikelihood("Danke dir, das hilft weiter.") < 0.35)
        #expect(TextUtilities.questionLikelihood("I'll send you the numbers tonight.") < 0.35)
    }

    @Test("Gefüllte Aussagen bleiben unten", arguments: [
        "Ja genau, so machen wir das.",
        "Also gut, dann übernehme ich das Ticket.",
        "Right, sounds good to me.",
        "Mhm, macht Sinn.",
        "Dann machen wir mit dem nächsten Punkt weiter.",
        "Genau richtig."
    ])
    func fillerStatementsStayLow(_ text: String) {
        #expect(TextUtilities.questionLikelihood(text) < 0.35, "\(text)")
    }
}

@Suite("Modelltext-Aufbereitung")
struct ModelTextTests {

    @Test("Entfernt Denkblöcke")
    func stripsThinking() {
        let cleaned = TextUtilities.stripThinking("<think>Überlegung …</think>Die Antwort.")
        #expect(cleaned == "Die Antwort.")
    }

    @Test("Entfernt unvollständige Denkblöcke")
    func stripsUnterminatedThinking() {
        #expect(TextUtilities.stripThinking("Text <think>abgeschnitten") == "Text ")
    }

    @Test("Entfernt Präfixe und Anführungszeichen")
    func cleansPrefixes() {
        #expect(TextUtilities.cleanModelText("Übersetzung: \"Guten Morgen.\"") == "Guten Morgen.")
        #expect(TextUtilities.cleanModelText("„Das passt.“") == "Das passt.")
    }

    @Test("Kürzt an der letzten Satzgrenze")
    func clampsAtSentence() {
        let text = "Erster Satz. Zweiter Satz. Dritter Satz, der abgeschnitten wird"
        let clamped = TextUtilities.clampToSentence(text, maxCharacters: 30)
        #expect(clamped == "Erster Satz. Zweiter Satz.")
    }
}

@Suite("Antwort in Vorlese- und Hintergrundteil trennen")
struct AnswerSplitTests {

    @Test("Trennt an der Marke")
    func splitsAtMarker() {
        let (spoken, details) = TextUtilities.splitAnswer(
            "Wir geben da 429 zurück.\n---MEHR---\nZusätzlich gehört ein Retry-After-Header dazu."
        )
        #expect(spoken == "Wir geben da 429 zurück.")
        #expect(details == "Zusätzlich gehört ein Retry-After-Header dazu.")
    }

    @Test("Ohne Marke ist alles vorlesbar")
    func noMarkerMeansAllSpoken() {
        let (spoken, details) = TextUtilities.splitAnswer("Wir geben 429 zurück.")
        #expect(spoken == "Wir geben 429 zurück.")
        #expect(details.isEmpty)
    }

    @Test("Halb angekommene Marke blitzt nicht auf")
    func hidesPartialMarker() {
        // Genau das passiert beim Streamen Zeichen für Zeichen.
        for partial in ["-", "--", "---", "---M", "---ME", "---MEH", "---MEHR", "---MEHR--"] {
            let (spoken, _) = TextUtilities.splitAnswer("Antwort.\n" + partial)
            #expect(
                !spoken.contains("-"),
                "Bruchstück „\(partial)“ ist sichtbar geworden: \(spoken)"
            )
        }
    }

    @Test("Verträgt abweichende Schreibweisen des Modells")
    func toleratesVariants() {
        for variant in ["[[MEHR]]", "**---MEHR---**", "TEIL 2"] {
            let (spoken, details) = TextUtilities.splitAnswer(
                "Kurze Antwort.\n\(variant)\nLange Erklärung."
            )
            #expect(spoken == "Kurze Antwort.", "Variante \(variant)")
            #expect(details == "Lange Erklärung.", "Variante \(variant)")
        }
    }

    @Test("Entfernt Teil-Beschriftungen, wenn das Modell sie doch setzt")
    func stripsLabels() {
        let (spoken, details) = TextUtilities.splitAnswer(
            "TEIL 1: Kurze Antwort.\n---MEHR---\nTeil 2: Lange Erklärung."
        )
        #expect(spoken == "Kurze Antwort.")
        #expect(details == "Lange Erklärung.")
    }

    @Test("Entfernt Beschriftungen, die auf einer eigenen Zeile stehen")
    func stripsLabelLines() {
        // Genau so beschriftet gemma3:12b in der Praxis.
        let (spoken, details) = TextUtilities.splitAnswer(
            """
            TEIL 1 – zum Vorlesen.
            Ich würde 429 Too Many Requests verwenden.
            ---MEHR---
            **TEIL 2 – Hintergrund.**
            Gemäß RFC 6585 ist das der empfohlene Code.
            """
        )
        #expect(spoken == "Ich würde 429 Too Many Requests verwenden.")
        #expect(details == "Gemäß RFC 6585 ist das der empfohlene Code.")
    }

    @Test("Streaming führt nie zu verlorenem Text")
    func streamingKeepsEverything() {
        let complete = "Wir geben 429 zurück.\n---MEHR---\nMit Retry-After-Header."
        var seen = ""
        for index in complete.indices {
            let prefix = String(complete[...index])
            let (spoken, details) = TextUtilities.splitAnswer(prefix)
            seen = spoken + details
        }
        #expect(seen.contains("429"))
        #expect(seen.contains("Retry-After"))
    }
}

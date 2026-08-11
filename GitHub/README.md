# AlfredHelp

**Dein Mac hört mit, übersetzt live ins Deutsche und beantwortet Fragen der
Gegenseite – vollständig lokal, ohne Konto, ohne Cloud, ohne Internetverbindung
im Betrieb.**

[![CI](https://github.com/Fvulcan/AlfredHelp/actions/workflows/ci.yml/badge.svg)](https://github.com/Fvulcan/AlfredHelp/actions/workflows/ci.yml)
[![Lizenz: MIT](https://img.shields.io/badge/Lizenz-MIT-blue.svg)](LICENSE)
[![Plattform](https://img.shields.io/badge/Plattform-macOS%2026%2B-lightgrey.svg)](#voraussetzungen)

<sub>GitHub-FVulcan</sub>

Es spielt keine Rolle, aus welcher Anwendung der Ton kommt: Microsoft Teams,
Zoom, Discord, ein Browser-Tab, ein Video. Erfasst wird, was der Mac abspielt.

---

## Was es tut

- **Hört jeden Systemton mit.** Über ScreenCaptureKit, unabhängig von der App,
  die ihn abspielt. Für dich bleibt der Ton unverändert hörbar.
- **Übersetzt live ins Deutsche.** Satzweise, während gesprochen wird.
- **Erkennt Fragen der Gegenseite selbst** – zweistufig, Heuristik zuerst, das
  Sprachmodell nur im Graubereich.
- **Schreibt eine vorlesbare Antwort.** Oben der Satz zum Vorlesen, darunter
  aufklappbar Begründung, Zahlen und Randfälle.
- **Bleibt unsichtbar bei Bildschirmfreigaben.** Wer deinen Bildschirm in Teams
  oder Zoom sieht, sieht AlfredHelp nicht.

---

## Installation

**`AlfredHelp.app` herunterladen, in den Programme-Ordner ziehen, öffnen.**
Mehr nicht.

Beim ersten Start beschafft AlfredHelp selbst, was auf diesem Mac fehlt:

| Was | Woher | Größe |
|---|---|---|
| Ollama | offizielles, notarisiertes Bündel von ollama.com | ~180 MB |
| Sprachmodell `gemma3:4b` | über Ollama | 3,3 GB |
| Erkennungsdaten der Sprache | Apples geräteinterne Modelle | je nach Sprache |

Der Fortschritt steht im Einrichtungsfenster und in der Menüleiste. **Vorhandenes
wird nie angefasst**: Wer Ollama schon hat oder eigene Modelle liegen hat,
bekommt keinen einzigen Download.

Das geladene Ollama wird vor der Installation geprüft – nicht nur auf eine heile
Signatur, sondern auf die richtige: Entwickler-ID-Signatur **und** die
Team-Kennung des Herstellers (`3MU9H2V9Y9`). Stimmt eines davon nicht, wird es
verworfen statt installiert. Abschaltbar unter *Einstellungen › Modelle ›
Dienst*.

Das einzige, was AlfredHelp **nicht** selbst erledigen kann, ist die Freigabe
für die Systemtonaufnahme – die erteilt nur macOS auf deinen Klick hin. Das
Einrichtungsfenster führt dich hindurch und prüft danach mit echten Tonproben
nach, ob sie wirklich greift.

### Voraussetzungen

- macOS 26 oder neuer, Apple Silicon
- 16 GB Arbeitsspeicher für `gemma3:4b`, 24 GB für `gemma3:12b`
- Internet **nur** für die einmalige Einrichtung

---

## Bedienung

| | |
|---|---|
| `⌥⌘L` | Mithören starten / stoppen |
| `⌥⌘O` | Fenster ein- / ausblenden |
| `⌥⌘A` | Antwort zur letzten Äußerung erzwingen |

Wurde eine Frage nicht erkannt, trägt jede Zeile der Gegenseite rechts eine
Sprechblase (？): ein Klick beantwortet genau diese Äußerung, ohne dass die
automatische Erkennung noch dazwischenfunken kann.

---

## Datenschutz

- Der Ton wird im System abgegriffen und **nie auf die Festplatte geschrieben**.
- Die Spracherkennung nutzt Apples geräteinterne Modelle.
- Übersetzung, Frageerkennung und Antworten laufen über Ollama auf `127.0.0.1`.
  Es gibt in dieser Anwendung **keinen zweiten Netzwerkpfad** – der HTTP-Client
  ist auf Loopback festgelegt und ohne Proxy konfiguriert.
- Netzwerkzugriff nach außen gibt es an **genau einer** Stelle: dem Download von
  Ollama bei der Ersteinrichtung. Danach nie wieder.
- Gesprächsprotokolle landen nur lokal unter
  `~/Library/Application Support/AlfredHelp/Protokolle` – abschaltbar.

Nachprüfbar: `AlfredHelp --privacy-check` nimmt den Bildschirm auf und vergleicht
Bildpunkte, mit Gegenprobe, damit der Test nicht bloß immer „bestanden" sagt.

---

## Gemessen, nicht behauptet

Jede Zahl in diesem Projekt stammt aus `Benchmarks/`, nicht aus einem Bauchgefühl.

**Frageerkennung** – 162 gelabelte DE/EN-Beispiele, die Heuristik-Stufe läuft bei
jedem `swift test`:

| | |
|---|---|
| Precision / Recall | **1,000 / 1,000** |
| Sofort-Fehlalarme | **0** |
| Erkennungszeit Median | **0 ms** nach Satzende |

**Erkennungslatenz** – gemessen mit `--recognition-latency`, nachdem die
Finalisierung an den Tonpegel statt an die Texthypothese gehängt wurde:

| Äußerung | vorher | nachher |
|---|---:|---:|
| „Wie lange dauert eine vollständige Neuindizierung …?" | 4 451 ms | **782 ms** |
| „Und was kostet uns das im Monat?" | 6 991 ms | **1 048 ms** |

**Modelle** – Abdeckung geforderter Kernpunkte über acht Fachfragen, Durchsatz
parallel gemessen:

| Modell | Antwortqualität | Tempo | Größe |
|---|---|---|---:|
| **gemma3:12b** | ●●●●● 100 % | ●●●○○ 14 Tok/s | 8,1 GB |
| qwen3:14b | ●●●●● 96 % | ●●○○○ 9 Tok/s | 9,3 GB |
| gemma3:4b | ●●●●○ 94 % | ●●●●○ 24 Tok/s | 3,3 GB |
| llama3.2:3b | ●●●○○ 88 % | ●●●●● 32 Tok/s | 2,0 GB |

Vollständige Tabelle und Methodik in
[`docs/Technische-Dokumentation.md`](docs/Technische-Dokumentation.md).

---

## Selbst bauen

```bash
git clone https://github.com/Fvulcan/AlfredHelp.git
cd AlfredHelp
./build.sh
open dist/AlfredHelp.app
```

Ein Hinweis, der Zeit spart: **ohne Entwicklerzertifikat wird ad-hoc signiert**,
und macOS bindet die Freigabe für die Systemtonaufnahme an die Prüfsumme des
Programms. Nach jedem Neubau ist sie damit weg, und die Aufnahme liefert nur
noch Stille. `build.sh` erklärt beim ersten Mal, wie man sich einmalig eine
selbstsignierte Identität anlegt, die das Problem dauerhaft löst.

Tests:

```bash
swift test
```

---

## Projektaufbau

```
Sources/AlfredHelpCore/    Audio, Erkennung, Pipeline, Ollama, Ersteinrichtung
Sources/AlfredHelpApp/     Menüleiste, Overlay, Einstellungen
Tests/                     97 Tests, darunter der Frageerkennungs-Benchmark
Benchmarks/                Messskripte und Datensätze
Windows-Portierung/        Vollständige Spezifikation für eine Windows-Fassung
```

---

## Mitmachen

Fehler und Wünsche gern als [Issue](https://github.com/Fvulcan/AlfredHelp/issues).
Was bei Änderungen zu beachten ist, steht in [CONTRIBUTING.md](CONTRIBUTING.md) –
kurz gefasst: die Oberfläche ist deutsch, Messwerte werden nicht geschätzt, und
neue Schwellenwerte brauchen eine Zahl aus `Benchmarks/`.

Sicherheitslücken bitte **nicht** als Issue, sondern über den Weg in
[SECURITY.md](SECURITY.md).

---

## Lizenz

[MIT](LICENSE) · © 2026 FVulcan

AlfredHelp lädt bei der Ersteinrichtung Ollama herunter. Ollama ist ein eigenes
Projekt mit eigener Lizenz (MIT) und gehört nicht zu dieser Software.

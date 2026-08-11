# Fassungsgeschichte

Das Format folgt [Keep a Changelog](https://keepachangelog.com/de/1.1.0/),
die Nummerierung [Semantic Versioning](https://semver.org/lang/de/).

## [Unveröffentlicht]

## [1.0.0] – 2026-08-11

Erste Veröffentlichung.

### Neu

- **Ersteinrichtung ohne Zutun.** Fehlt auf dem Mac Ollama, ein Sprachmodell
  oder die Erkennungsdaten der eingestellten Sprache, holt AlfredHelp das beim
  Start selbst nach. Das geladene Ollama wird vor der Installation gegen
  Entwickler-ID-Signatur und Team-Kennung des Herstellers geprüft; ohne
  Administratorrechte weicht die Ablage nach `~/Programme` aus. Abschaltbar
  unter *Einstellungen › Modelle › Dienst*.
- **Systemton mitschneiden** über ScreenCaptureKit, unabhängig von der
  abspielenden Anwendung. Alternativ ein Core-Audio-Prozess-Tap.
- **Live-Übersetzung ins Deutsche**, satzweise und streamend.
- **Frageerkennung in zwei Stufen** – verankerte Heuristik zuerst, das
  Sprachmodell nur im Graubereich. Precision und Recall je 1,000 auf 162
  gelabelten DE/EN-Beispielen.
- **Antwortkarten** mit vorlesbarem Satz oben und aufklappbarem Hintergrund
  darunter.
- **Handbetrieb als Rettungsanker**: jede Zeile der Gegenseite lässt sich per
  Klick als Frage beantworten, ohne Veto der automatischen Erkennung.
- **Gesprächsgedächtnis** aus rollierender Zusammenfassung und wörtlichen
  letzten Zügen.
- **Vor Bildschirmfreigaben verborgen**, nachprüfbar mit `--privacy-check`.
- **Modellauswahl mit gemessenen Werten** statt Adjektiven, gespeist aus
  `Benchmarks/benchmark.py`.
- Diagnosewege auf der Kommandozeile: `--selftest`, `--audio-diagnose`,
  `--audio-watch`, `--audio-devices`, `--capture-probe`, `--transcribe-test`,
  `--recognition-latency`, `--privacy-check`.

### Gemessen

- Erkennungslatenz nach Sprechende von 4 451 auf **782 ms** gesenkt, indem die
  Finalisierung an den Tonpegel statt an die Texthypothese gehängt wurde.
- Frageerkennung mit `gemma3:4b` als Helfer: 375 statt 881 ms gegenüber
  `gemma3:12b` in derselben Rolle, ein Erkennungsfehler weniger.

[Unveröffentlicht]: https://github.com/FVulcan/AlfredHelp/compare/v1.0.0...HEAD
[1.0.0]: https://github.com/FVulcan/AlfredHelp/releases/tag/v1.0.0

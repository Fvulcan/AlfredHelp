# Changelog

The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
the numbering [Semantic Versioning](https://semver.org/).

## [Unreleased]

## [1.0.0] – 2026-08-11

First release.

### Added

- **First-run setup that needs no input.** If Ollama, a language model or the
  speech assets for the configured language are missing on the Mac, AlfredHelp
  fetches them at launch. The downloaded Ollama is verified against a Developer
  ID signature and the vendor's team identifier before installation; without
  administrator rights it falls back to `~/Applications`. Can be switched off
  under *Einstellungen › Modelle › Dienst*.
- **System audio capture** via ScreenCaptureKit, independent of the application
  playing it. A Core Audio process tap is available as an alternative.
- **Live translation into German**, sentence by sentence and streamed.
- **Two-stage question detection** — anchored heuristics first, the language
  model only for the grey zone. Precision and recall of 1.000 each on 162
  labelled German/English examples.
- **Answer cards** with the sentence to read out on top and the reasoning
  collapsed underneath.
- **Manual override as a safety net**: any line from the other side can be
  answered with a click, with no veto from the automatic detection.
- **Conversation memory** built from a rolling summary plus the last turns
  verbatim.
- **Hidden from screen sharing**, verifiable with `--privacy-check`.
- **Model picker showing measured figures** instead of adjectives, fed from
  `Benchmarks/benchmark.py`.
- Command-line diagnostics: `--selftest`, `--audio-diagnose`, `--audio-watch`,
  `--audio-devices`, `--capture-probe`, `--transcribe-test`,
  `--recognition-latency`, `--privacy-check`.

### Measured

- Recognition latency after end of speech reduced from 4,451 ms to **782 ms** by
  tying finalisation to the audio level rather than the text hypothesis.
- Question detection with `gemma3:4b` as the helper model: 375 ms instead of
  881 ms compared to `gemma3:12b` in the same role, with one detection error
  fewer.

[Unreleased]: https://github.com/Fvulcan/AlfredHelp/compare/v1.0.0...HEAD
[1.0.0]: https://github.com/Fvulcan/AlfredHelp/releases/tag/v1.0.0

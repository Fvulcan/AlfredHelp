# AlfredHelp

**Your Mac listens in, translates live into German, and answers the other
side's questions — entirely locally, with no account, no cloud, and no internet
connection while running.**

[![CI](https://github.com/Fvulcan/AlfredHelp/actions/workflows/ci.yml/badge.svg)](https://github.com/Fvulcan/AlfredHelp/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)
[![Platform](https://img.shields.io/badge/Platform-macOS%2026%2B-lightgrey.svg)](#requirements)

<sub>GitHub-FVulcan</sub>

It does not matter which application the sound comes from: Microsoft Teams,
Zoom, Discord, a browser tab, a video. What gets captured is whatever the Mac
plays.

> **The app itself is in German.** Its target audience is German speakers who
> sit in English-language meetings: it translates *into* German and answers *in*
> German. Buttons, notices and the answer cards are German throughout, and there
> is no language switch. This README and [CONTRIBUTING.md](CONTRIBUTING.md) are
> in English so the code stays approachable — the product is not.

---

## What it does

- **Listens to all system audio.** Via ScreenCaptureKit, independent of the app
  playing it. You keep hearing the sound unchanged.
- **Translates into German live.** Sentence by sentence, while people speak.
- **Detects the other side's questions on its own** — two stages, heuristics
  first, the language model only for the grey zone.
- **Writes an answer you can read out.** The sentence to say out loud on top,
  reasoning, figures and edge cases collapsed underneath.
- **Stays invisible during screen sharing.** Whoever sees your screen in Teams
  or Zoom does not see AlfredHelp.

---

## Installation

**Download `AlfredHelp.app`, drag it into your Applications folder, open it.**
That is all.

On first launch AlfredHelp fetches whatever is missing on that Mac:

| What | From where | Size |
|---|---|---|
| Ollama | official, notarised bundle from ollama.com | ~180 MB |
| Language model `gemma3:4b` | via Ollama | 3.3 GB |
| Speech recognition assets | Apple's on-device models | depends on language |

Progress is shown in the setup window and in the menu bar. **Anything already
present is never touched**: if you already have Ollama or your own models, you
get no download at all.

The downloaded Ollama is verified before installation — not merely for an intact
signature, but for the *right* one: a Developer ID signature **and** the
vendor's team identifier (`3MU9H2V9Y9`). If either fails, it is discarded rather
than installed. Can be switched off under *Einstellungen › Modelle › Dienst*.

The one thing AlfredHelp **cannot** do for you is grant the system-audio
recording permission — only macOS can, and only on your click. The setup window
walks you through it and afterwards verifies with real audio samples that it
actually took effect.

### Requirements

- macOS 26 or newer, Apple silicon
- 16 GB RAM for `gemma3:4b`, 24 GB for `gemma3:12b`
- Internet **only** for the one-time setup

---

## Usage

| | |
|---|---|
| `⌥⌘L` | Start / stop listening |
| `⌥⌘O` | Show / hide the window |
| `⌥⌘A` | Force an answer to the last utterance |

If a question went undetected, every line from the other side carries a speech
bubble (？) on the right: one click answers that exact utterance, with no way
for the automatic detection to override it.

---

## Privacy

- Audio is tapped in the system and **never written to disk**.
- Speech recognition uses Apple's on-device models.
- Translation, question detection and answers all run through Ollama on
  `127.0.0.1`. There is **no second network path** in this application — the
  HTTP client is pinned to loopback and configured without a proxy.
- Outbound network access happens in exactly **one** place: downloading Ollama
  during first-time setup. Never again afterwards.
- Conversation transcripts stay local under
  `~/Library/Application Support/AlfredHelp/Protokolle` — and can be turned off.

Verifiable: `AlfredHelp --privacy-check` records the screen and compares pixels,
with a control run so the test cannot simply always report "passed".

---

## Measured, not claimed

Every number in this project comes out of `Benchmarks/`, not out of a gut
feeling.

**Question detection** — 162 labelled German/English examples; the heuristic
stage runs on every `swift test`:

| | |
|---|---|
| Precision / recall | **1.000 / 1.000** |
| Immediate false positives | **0** |
| Median detection time | **0 ms** after end of sentence |

**Recognition latency** — measured with `--recognition-latency`, after
finalisation was tied to the audio level instead of the text hypothesis:

| Utterance | before | after |
|---|---:|---:|
| "How long does a full reindex of production take?" | 4,451 ms | **782 ms** |
| "And what does that cost us per month?" | 6,991 ms | **1,048 ms** |

**Models** — coverage of required key points across eight technical questions,
throughput measured alongside:

| Model | Answer quality | Speed | Size |
|---|---|---|---:|
| **gemma3:12b** | ●●●●● 100 % | ●●●○○ 14 tok/s | 8.1 GB |
| qwen3:14b | ●●●●● 96 % | ●●○○○ 9 tok/s | 9.3 GB |
| gemma3:4b | ●●●●○ 94 % | ●●●●○ 24 tok/s | 3.3 GB |
| llama3.2:3b | ●●●○○ 88 % | ●●●●● 32 tok/s | 2.0 GB |

Full table and methodology in
[`docs/Technische-Dokumentation.md`](docs/Technische-Dokumentation.md)
(in German).

---

## Building it yourself

```bash
git clone https://github.com/Fvulcan/AlfredHelp.git
cd AlfredHelp
./build.sh
open dist/AlfredHelp.app
```

One hint that saves time: **without a developer certificate the build is ad-hoc
signed**, and macOS ties the system-audio permission to the program's checksum.
After every rebuild it is therefore gone, and capture delivers nothing but
silence. On its first run `build.sh` explains how to create a one-off
self-signed identity that solves this for good.

Tests:

```bash
swift test
```

---

## Project layout

```
Sources/AlfredHelpCore/    Audio, recognition, pipeline, Ollama, first-run setup
Sources/AlfredHelpApp/     Menu bar, overlay, settings
Tests/                     127 tests, including the question-detection benchmark
Benchmarks/                Measurement scripts and datasets
Windows-Portierung/        Full specification for a Windows port (in German)
```

---

## Contributing

Bugs and requests are welcome as an
[issue](https://github.com/Fvulcan/AlfredHelp/issues) — in English or German.
What to watch out for is in [CONTRIBUTING.md](CONTRIBUTING.md); in short: the
product's interface stays German, numbers are measured rather than estimated,
and any new threshold needs a figure from `Benchmarks/`.

Security issues please **not** as an issue, but via the route described in
[SECURITY.md](SECURITY.md).

---

## License

[MIT](LICENSE) · © 2026 FVulcan

AlfredHelp downloads Ollama during first-time setup. Ollama is a separate
project under its own licence (MIT) and is not part of this software.

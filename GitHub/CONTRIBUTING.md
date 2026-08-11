# Contributing

Thanks for looking. This project has a few quirks that are not self-evident —
knowing them up front saves you a round trip.

---

## Getting started

```bash
git clone https://github.com/Fvulcan/AlfredHelp.git
cd AlfredHelp
swift test        # 97 tests, runs without Ollama and without a GPU
./build.sh        # builds dist/AlfredHelp.app
```

Requires macOS 26 with Swift 6.4 or newer.

---

## The four rules that apply here

### 1. The user interface is German

Every piece of text a user gets to see is German — buttons, notices, error
messages, the lines in an exported transcript. Type names, function names and
comments are mixed: the source follows whatever the file it lives in already
does. Either is fine; switching languages *within* one file is not.

This rule is about the product, not about you. Issues and pull requests in
English are welcome — this document is in English for exactly that reason.

### 2. Numbers are measured, not estimated

The source is full of thresholds, rankings and latency figures. None of them
were guessed — every one comes out of `Benchmarks/`. If you change a value, you
change the measurement too, or you put the new one next to it:

| What | Measured with |
|---|---|
| Model ranking, coverage, throughput | `Benchmarks/benchmark.py` |
| Question detection, confusion matrix | `Benchmarks/frage_benchmark.sh`, dataset `frageerkennung.json` |
| Recognition latency | `AlfredHelp --recognition-latency <file> <language>` |
| Answer format | `Benchmarks/antwort_ab.py` |

The heuristic stage of question detection runs on every `swift test` and holds
gate recall 1.000 at 0 immediate false positives. Touch the heuristic and break
that threshold, and you will know right away.

The full path needs a **free GPU**. Latencies measured while a call is running
are worthless.

### 3. Nothing leaves the Mac

This application has exactly **two** network paths, and both are deliberate:

1. `OllamaClient` — pinned to `127.0.0.1`, configured without a proxy.
2. `OllamaInstaller` — fetches Ollama once, verifies signature and team
   identifier, and only then installs.

A third path will not be accepted. Conversation content belongs on neither of
the two.

### 4. Mind the signature

Without a developer certificate the app is ad-hoc signed, and macOS ties the
system-audio recording permission to the program's checksum. After every rebuild
that permission is gone — and the capture does **not** report an error, it just
delivers silent buffers. Most reports of "it stopped transcribing" are this, and
nothing else.

On its first run `build.sh` explains how to create a one-off self-signed
identity called *AlfredHelp Local Signing*. After that the permission survives
every rebuild.

---

## Submitting changes

1. Branch off `main`.
2. `swift test` must be green.
3. Anything visible in behaviour belongs in `CHANGELOG.md` under
   *Unveröffentlicht*.
4. Open a pull request and fill in the template.

Commit subjects in the imperative and to the point: *Tie recognition latency to
the audio level*, not *Changes to the pipeline*.

### What separates a good change from a laborious one

**Welcome:** a bug report with `--selftest` output; a new case in the
`frageerkennung.json` dataset together with its label; a measurement that
disproves an existing claim.

**Open an issue first:** new dependencies (the project deliberately has none),
an additional network path, disabling the window's invisibility during screen
sharing.

---

## Reporting bugs

Please use the template and include this output:

```bash
"/Applications/AlfredHelp.app/Contents/MacOS/AlfredHelp" --selftest
```

In a few lines it says whether Ollama is running, whether a model is present,
whether the audio permission actually works, and whether speech recognition is
available. That answers most follow-up questions before they get asked.

**No transcripts, no conversation content in issues.** If a bug only shows up on
one particular sentence, a re-created example sentence is enough.

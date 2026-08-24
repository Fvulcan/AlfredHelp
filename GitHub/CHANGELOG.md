# Changelog

The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
the numbering [Semantic Versioning](https://semver.org/).

## [Unreleased]

### Fixed

- **Quitting the app now actually stops the session.** `applicationWillTerminate`
  started a task and waited on a semaphore — but `AppModel` is `@MainActor` and
  the wait blocked the very actor the task needed, so the teardown never ran.
  Capture stayed up and the session transcript was never written. Quitting now
  goes through `applicationShouldTerminate` with `.terminateLater`.
- **Data race on the transcribers.** `systemTranscriber` and
  `microphoneTranscriber` were written without the lock but read from the audio
  thread — an unsynchronised access to a strong reference, not merely a stale
  value. They are now guarded, and the audio callback no longer reads them at
  all: the transcriber is captured in the capture closure instead.
- **Overlapping starts built two capture chains.** `isRunning` was only set at
  the end of `bringUp()`, seconds in, so the guard at the top of `start()` did
  not cover the startup itself. The first chain became unreachable and held its
  speech-model reservation until the process ended.
- **Stopping during startup is no longer a silent no-op.** The request is
  recorded and honoured once the startup completes; `restart()` counts an
  in-flight startup as active, so a language or backend change made in that
  window is no longer lost.
- **A stream that outlived `stop()`.** `SCStream` setup is asynchronous; a
  `stop()` arriving mid-setup was overwritten by the completing start, leaving
  the stream running and the macOS recording indicator lit. Superseded startups
  are now invalidated by a generation counter.
- **The permission check ignored the configured backend.** It always probed
  screen recording, even with the Core Audio process tap selected, which needs
  the audio-recording permission instead. Check, session and the jump into
  System Settings now all follow the setting.
- **The installer could destroy an existing Ollama.** It removed the
  destination before moving; a failed move left neither. It now moves the old
  one aside and only discards it once the new one is in place.
- **Signature verification** now runs as a single `codesign -R` requirement
  expression instead of a text comparison against `codesign -dv` output.
- **Warm-up failures are no longer swallowed.** A missing model surfaced only at
  the first real question, mid-conversation.

### Changed

- **Answer streaming is no longer quadratic.** Every token re-parsed the whole
  accumulated text — six marker variants plus two cleanup passes — on the
  pipeline actor, blocking capture and translation exactly when latency
  matters. A new incremental formatter latches the split point once it can no
  longer move; deltas are emitted at most every 50 ms. The stored result is
  byte-for-byte identical to before, which the tests assert.
- Peak detection and channel mixdown now use Accelerate (`vDSP`) instead of
  per-sample loops on the audio thread.
- `WindowPrivacy` follows the run loop only while the setting is on, and
  observes `beforeWaiting` alone rather than `beforeSources` as well.
- Removed `.unsafeFlags(["-Onone"])` from `Package.swift`: a no-op in debug, but
  it barred `AlfredHelpCore` from ever being used as a package dependency.
- A discarded answer is now its own `answerDiscarded` event instead of an
  `answerFinished` card carrying the string `"verworfen"` across the module
  boundary.
- The silence gate moved out of `SourceTranscriber` into a testable
  `SilenceGate`.

### Added

- **A new answer card announces itself** — it slides in and carries an accent
  border for two seconds. No sound, no flashing.
- **Problems keep the notice bar** until they expire, instead of being pushed
  aside by the next harmless message.
- **`⌥⌘A` says when it cannot do anything.** The overlay button now shares the
  menu item's disabled state, and a press with no session running reports why.
- **Ollama is restarted by the app** when it stops answering, instead of the
  app telling the user to start it — which contradicted its own promise in the
  settings.
- The disabled *Fertig* button in first-run setup now names the step that is
  still missing.
- 30 tests: answer-stream equivalence, `cleanModelText`, the streaming
  resampler, the silence gate, and the Ollama NDJSON parser against a stubbed
  transport — the last of which previously needed a running Ollama, so it was
  never checked automatically. 97 → 127.
- CI: a `sw_vers` gate that fails with an explanation instead of an obscure SDK
  error, the Swift version in the cache key, and `-warnings-as-errors` for the
  release build.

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

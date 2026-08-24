**Your Mac listens in, translates live into German, and answers the other
side's questions — entirely locally, with no account, no cloud, and no internet
connection while running.**

First release.

## First things first: this build is not notarised

It is signed, but not notarised with Apple — that requires a paid Developer ID.
On first launch macOS will therefore say the app comes from an *unverified
developer*.

**How to open it anyway:** right-click `AlfredHelp.app` → *Open* → *Open* again
in the dialog. That is needed once; afterwards it starts normally.

If that is a step too far: `./build.sh` builds the same app from the source you
can read here in full.

And a second point that saves time later: because the signature does not come
from a Developer ID, macOS ties the system-audio recording permission to the
program's checksum. After an update it therefore has to be **granted again** —
the app says so itself when that happens.

## Installing

Download `AlfredHelp.zip`, unpack it, drag `AlfredHelp.app` into your
Applications folder, open it (the first time via right-click, see above).
**That is all.**

Whatever is missing on your Mac, the app fetches on first launch: Ollama
(~180 MB, verified against the vendor's signature), the language model
`gemma3:4b` (3.3 GB) and the recognition assets for your language. Progress is
shown in the setup window. If you already have Ollama or your own models, you
get no download at all.

The one thing the app cannot do for you is grant the system-audio recording
permission — only macOS can, and only on your click. The setup window walks you
through it and afterwards verifies with real audio samples that it actually took
effect.

**Requirements:** macOS 26 or newer, Apple silicon, 16 GB RAM.

## What is in it

- Capture system audio — no matter which app it comes from
- Live translation into German, sentence by sentence
- Two-stage question detection: **precision and recall of 1.000 each** on 162
  labelled German/English examples, median **0 ms** after end of sentence
- Answer cards with the sentence to read out on top and the reasoning
  collapsible underneath
- Every line from the other side answerable with a click, in case the detection
  misses a question
- Hidden from screen sharing — verifiable with `--privacy-check`
- Model picker with measured figures instead of adjectives

## Privacy

Audio is never written to disk. Translation, question detection and answers all
run through Ollama on `127.0.0.1`; the HTTP client is pinned to loopback and
configured without a proxy. Outbound network access happens in exactly one
place: downloading Ollama during first-time setup. Never again afterwards.

## Shortcuts

| | |
|---|---|
| `⌥⌘L` | Start / stop listening |
| `⌥⌘O` | Show / hide the window |
| `⌥⌘A` | Force an answer to the last utterance |

## If something is stuck

```
"/Applications/AlfredHelp.app/Contents/MacOS/AlfredHelp" --selftest
```

Says in a few lines what the matter is. That output belongs in every bug report.

---

Full list in [CHANGELOG.md](https://github.com/Fvulcan/AlfredHelp/blob/main/CHANGELOG.md)
· Background and all measured figures in the technical documentation.

<sub>AlfredHelp · GitHub-FVulcan</sub>

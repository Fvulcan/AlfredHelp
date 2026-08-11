# Security

## Reporting a vulnerability

**Please do not open a public issue.** Use GitHub's confidential channel
instead:

*Security → Report a vulnerability* at
<https://github.com/Fvulcan/AlfredHelp/security/advisories/new>

That is the only reporting route — it goes directly and privately to the
project's maintainer.

Expect a reply within seven days as a rule. Anyone reporting a vulnerability
will be credited in the advisory on request.

## Supported versions

| Version | Supported |
|---|---|
| 1.0.x | ✅ |
| older | – |

---

## What this application does, and what it does not

This is not marketing copy — it is the attack surface, and it deserves to be
spelled out.

### Audio

System audio is tapped via ScreenCaptureKit and **never written to disk**.
Speech recognition runs inside Apple's on-device models.

### Network

There are exactly **two** outbound paths:

1. **`127.0.0.1:11434`** — Ollama. The HTTP client is pinned to loopback and
   configured with an empty proxy dictionary, so that even a system-wide proxy
   never gets to see this traffic. Conversation content goes here and nowhere
   else.

2. **`ollama.com` / `github.com`** — once, during first-time setup, to fetch
   Ollama. **No data is sent** in the process, a file is only retrieved. Never
   again afterwards.

A third path does not exist.

### First-time setup

This is the most delicate part of the application: it downloads foreign code
from the internet and places it in the Applications folder. That is why it is
built the way it is:

- Downloads happen only from the vendor's official location, over TLS.
- **Before** any write outside the temporary directory it is verified:
  `codesign --verify --deep --strict`, then the team identifier `3MU9H2V9Y9`
  and a Developer ID signature. A merely *intact* signature is not enough — any
  other properly signed application fails this check. That is pinned down by
  tests (`Tests/AlfredHelpCoreTests/SetupTests.swift`).
- Only then is the quarantine flag removed. Whatever Gatekeeper would check has
  already been checked at that point.
- Without administrator rights it falls back to `~/Applications`. There is **no**
  password prompt and no privileged helper.
- An existing installation is never replaced or touched.

Can be switched off under *Einstellungen › Modelle › Dienst*. The app then only
reports what is missing.

### Permissions

| Permission | Used for |
|---|---|
| Screen & System Audio Recording | hearing the other side |
| Microphone | optional, for your own side of the conversation |
| Speech Recognition | Apple's on-device models |

The App Sandbox is not enabled: the application starts Ollama as its own process
and writes to the Applications folder during first-time setup. Neither is
possible inside a sandbox.

### What is stored locally

`~/Library/Application Support/AlfredHelp/Protokolle` — conversation transcripts
only, only when enabled, and switchable off in the settings. Nothing else.

---

## Known limitation

Builds made without a developer certificate are ad-hoc signed. macOS then ties
the audio permission to the program's checksum, which changes with every build.
That is an inconvenience rather than a vulnerability — but it is why published
builds have to be signed and notarised.

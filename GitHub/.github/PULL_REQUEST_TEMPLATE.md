## What changes

<!-- One to three sentences. What does the app do differently afterwards? -->

## Why

<!-- Which problem does it solve? For a bug: Fixes #123 -->

## Verified

- [ ] `swift test` passes
- [ ] `./build.sh` produces a launchable bundle
- [ ] For visible changes: looked at it in the running app

## The four house rules

- [ ] **German interface** — every new text a user sees is German
- [ ] **Numbers are measured** — new or changed thresholds, rankings and latency
      figures come from `Benchmarks/`, not from a gut feeling. What was measured
      with is noted below.
- [ ] **No third network path** — it stays loopback to Ollama plus the one-time
      Ollama download
- [ ] **No new dependency** — or there is an issue where this was discussed

## Measurement

<!--
Only if numbers are affected. Measured with what, and what came out?
Example:
  Benchmarks/frage_benchmark.sh, 162 examples, free GPU
  Recall 1.000 → 1.000, precision 1.000 → 1.000, p90 492 → 447 ms
-->

## Changelog

<!-- The line that belongs under "Unreleased" in CHANGELOG.md. -->

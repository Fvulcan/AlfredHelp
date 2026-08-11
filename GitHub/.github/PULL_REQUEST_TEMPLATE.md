## Was sich ändert

<!-- Ein bis drei Sätze. Was tut die App nachher anders? -->

## Warum

<!-- Welches Problem löst es? Bei einem Fehler: Fixes #123 -->

## Nachgeprüft

- [ ] `swift test` läuft durch
- [ ] `./build.sh` baut ein startfähiges Bündel
- [ ] Bei sichtbaren Änderungen: in der laufenden App angesehen

## Die vier Hausregeln

- [ ] **Deutsche Oberfläche** – jeder neue Text, den ein Nutzer sieht, ist deutsch
- [ ] **Zahlen sind gemessen** – neue oder geänderte Schwellen, Ranglisten und
      Latenzangaben stammen aus `Benchmarks/`, nicht aus dem Bauch. Womit
      gemessen wurde, steht unten.
- [ ] **Kein dritter Netzwerkpfad** – es bleibt bei Loopback zu Ollama und dem
      einmaligen Ollama-Download
- [ ] **Keine neue Abhängigkeit** – oder es gibt ein Issue, in dem das
      besprochen wurde

## Messung

<!--
Nur wenn Zahlen betroffen sind. Womit, und was kam heraus?
Beispiel:
  Benchmarks/frage_benchmark.sh, 162 Beispiele, freie GPU
  Recall 1,000 → 1,000, Precision 1,000 → 1,000, p90 492 → 447 ms
-->

## Changelog

<!-- Die Zeile, die unter „Unveröffentlicht" in CHANGELOG.md gehört. -->

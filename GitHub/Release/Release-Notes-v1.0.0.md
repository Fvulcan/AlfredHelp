**Dein Mac hört mit, übersetzt live ins Deutsche und beantwortet Fragen der
Gegenseite – vollständig lokal, ohne Konto, ohne Cloud, ohne Internetverbindung
im Betrieb.**

Erste Veröffentlichung.

## Zuerst: diese Fassung ist nicht notarisiert

Sie ist signiert, aber nicht bei Apple notarisiert – dafür braucht es eine
kostenpflichtige Entwickler-ID. Beim ersten Öffnen sagt macOS deshalb, die App
stamme von einem *nicht verifizierten Entwickler*.

**So öffnest du sie trotzdem:** Rechtsklick auf `AlfredHelp.app` → *Öffnen* →
im Dialog nochmals *Öffnen*. Das ist einmalig nötig; danach startet sie normal.

Wem das zu weit geht: `./build.sh` baut dieselbe App aus dem Quelltext, den du
hier vollständig einsehen kannst.

Und ein zweiter Punkt, der später Zeit spart: Weil die Signatur nicht von einer
Entwickler-ID stammt, bindet macOS die Freigabe für die Systemtonaufnahme an die
Prüfsumme des Programms. Nach einem Update muss sie deshalb **erneut erteilt**
werden – die App meldet sich in dem Fall von selbst.

## Installieren

`AlfredHelp.zip` laden, entpacken, `AlfredHelp.app` in den Programme-Ordner
ziehen, öffnen (beim ersten Mal per Rechtsklick, siehe oben). **Mehr nicht.**

Was auf deinem Mac fehlt, holt sich die App beim ersten Start selbst: Ollama
(~180 MB, geprüft gegen die Signatur des Herstellers), das Sprachmodell
`gemma3:4b` (3,3 GB) und die Erkennungsdaten deiner Sprache. Der Fortschritt
steht im Einrichtungsfenster. Wer Ollama oder eigene Modelle schon hat, bekommt
keinen einzigen Download.

Das einzige, was die App nicht selbst erledigen kann, ist die Freigabe für die
Systemtonaufnahme – die erteilt nur macOS auf deinen Klick hin. Das
Einrichtungsfenster führt dich hindurch und prüft danach mit echten Tonproben
nach, ob sie wirklich greift.

**Voraussetzungen:** macOS 26 oder neuer, Apple Silicon, 16 GB Arbeitsspeicher.

## Was drin ist

- Systemton mitschneiden – egal aus welcher App er kommt
- Live-Übersetzung ins Deutsche, satzweise
- Frageerkennung in zwei Stufen: **Precision und Recall je 1,000** auf 162
  gelabelten DE/EN-Beispielen, Median **0 ms** nach Satzende
- Antwortkarten mit vorlesbarem Satz oben und aufklappbarem Hintergrund
- Jede Zeile der Gegenseite per Klick beantwortbar, falls die Erkennung eine
  Frage übersieht
- Vor Bildschirmfreigaben verborgen – nachprüfbar mit `--privacy-check`
- Modellauswahl mit gemessenen Werten statt Adjektiven

## Datenschutz

Der Ton wird nie auf die Festplatte geschrieben. Übersetzung, Frageerkennung und
Antworten laufen über Ollama auf `127.0.0.1`; der HTTP-Client ist auf Loopback
festgelegt und ohne Proxy konfiguriert. Nach außen geht genau ein einziges Mal
etwas: der Ollama-Download bei der Ersteinrichtung. Danach nie wieder.

## Tastenkürzel

| | |
|---|---|
| `⌥⌘L` | Mithören starten / stoppen |
| `⌥⌘O` | Fenster ein- / ausblenden |
| `⌥⌘A` | Antwort zur letzten Äußerung erzwingen |

## Wenn etwas klemmt

```
"/Applications/AlfredHelp.app/Contents/MacOS/AlfredHelp" --selftest
```

Sagt in wenigen Zeilen, woran es liegt. Die Ausgabe gehört in jeden
Fehlerbericht.

---

Vollständige Liste in [CHANGELOG.md](../CHANGELOG.md) · Hintergrund und alle
Messwerte in der technischen Dokumentation.

<sub>AlfredHelp · GitHub-FVulcan</sub>

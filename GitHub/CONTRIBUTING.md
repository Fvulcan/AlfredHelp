# Mitmachen

Danke fürs Hinsehen. Dieses Projekt hat ein paar Eigenheiten, die nicht
selbsterklärend sind – wer sie kennt, spart sich eine Runde.

---

## Womit anfangen

```bash
git clone https://github.com/Fvulcan/AlfredHelp.git
cd AlfredHelp
swift test        # 97 Tests, läuft ohne Ollama und ohne GPU
./build.sh        # baut dist/AlfredHelp.app
```

Voraussetzung ist macOS 26 mit Swift 6.4 oder neuer.

---

## Die vier Regeln, die hier gelten

### 1. Die Oberfläche ist deutsch

Jeder Text, den ein Nutzer zu sehen bekommt, ist deutsch – Knöpfe, Meldungen,
Fehlertexte, Protokollzeilen im Export. Typnamen, Funktionsnamen und Kommentare
sind gemischt: der Quelltext folgt darin dem, was in der jeweiligen Datei schon
steht. Beides ist in Ordnung, ein Bruch innerhalb einer Datei nicht.

### 2. Zahlen werden gemessen, nicht geschätzt

Im Quelltext stehen viele Schwellen, Ranglisten und Latenzangaben. Keine davon
ist geraten – jede stammt aus `Benchmarks/`. Wer einen Wert ändert, ändert auch
die Messung oder legt die neue daneben:

| Was | Womit |
|---|---|
| Modellrangliste, Abdeckung, Durchsatz | `Benchmarks/benchmark.py` |
| Frageerkennung, Konfusionsmatrix | `Benchmarks/frage_benchmark.sh`, Datensatz `frageerkennung.json` |
| Erkennungslatenz | `AlfredHelp --recognition-latency <datei> <sprache>` |
| Antwortformat | `Benchmarks/antwort_ab.py` |

Der Heuristik-Teil der Frageerkennung läuft bei jedem `swift test` mit und hält
Gate-Recall 1,000 bei 0 Sofort-Fehlalarmen. Wer die Heuristik anfasst und diese
Schwelle reißt, sieht es sofort.

Für den vollen Pfad braucht es eine **freie GPU**. Unter der Last eines
laufenden Calls gemessene Latenzen sind wertlos.

### 3. Nichts verlässt den Mac

Es gibt in dieser Anwendung genau **zwei** Netzwerkpfade, und beide sind
Absicht:

1. `OllamaClient` – fest auf `127.0.0.1`, ohne Proxy konfiguriert.
2. `OllamaInstaller` – lädt einmalig Ollama, prüft Signatur und Team-Kennung
   und installiert erst dann.

Ein dritter Pfad wird nicht angenommen. Gesprächsinhalte gehören auf keinen von
beiden.

### 4. Signatur beachten

Ohne Entwicklerzertifikat wird ad-hoc signiert, und macOS bindet die Freigabe
für die Systemtonaufnahme an die Prüfsumme des Programms. Nach jedem Neubau ist
sie damit weg – und die Aufnahme liefert **keinen Fehler**, sondern stumme
Tonpuffer. Wer „es transkribiert nichts mehr" meldet, ohne das ausgeschlossen zu
haben, meldet meistens genau das.

`build.sh` erklärt beim ersten Lauf, wie man sich einmalig eine selbstsignierte
Identität namens *AlfredHelp Local Signing* anlegt. Danach überlebt die Freigabe
jeden Neubau.

---

## Änderungen einreichen

1. Zweig von `main` abzweigen.
2. `swift test` muss grün sein.
3. Was am Verhalten sichtbar ist, gehört in `CHANGELOG.md` unter
   *Unveröffentlicht*.
4. Pull Request aufmachen, die Vorlage ausfüllen.

Commit-Titel im Imperativ und auf den Punkt: *Erkennungslatenz an den Tonpegel
hängen*, nicht *Änderungen an der Pipeline*.

### Was gute Änderungen von mühsamen unterscheidet

**Gern gesehen:** ein Fehlerbericht mit `--selftest`-Ausgabe; ein neuer Fall im
Datensatz `frageerkennung.json` samt Label; eine Messung, die eine bestehende
Behauptung widerlegt.

**Braucht vorher ein Issue:** neue Abhängigkeiten (das Projekt hat bewusst
keine), ein weiterer Netzwerkpfad, das Abschalten der Fensterverdeckung bei
Bildschirmfreigaben.

---

## Fehler melden

Bitte die Vorlage benutzen und diese Ausgabe beilegen:

```bash
"/Applications/AlfredHelp.app/Contents/MacOS/AlfredHelp" --selftest
```

Sie sagt in wenigen Zeilen, ob Ollama läuft, ob ein Modell da ist, ob die
Audiofreigabe wirklich greift und ob die Spracherkennung verfügbar ist. Das
beantwortet die meisten Rückfragen, bevor sie gestellt werden.

**Keine Transkripte, keine Gesprächsinhalte in Issues.** Wenn ein Fehler nur an
einem bestimmten Satz auftritt, reicht ein nachgestellter Beispielsatz.

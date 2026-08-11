# Veröffentlichung – Schritt für Schritt

<sub>GitHub-FVulcan</sub>

Von oben nach unten. Was mit **⚠️** markiert ist, lässt sich nach der
Veröffentlichung nicht mehr geradeziehen.

---

## 0. Einmalig, vor der allerersten Veröffentlichung

### ⚠️ Entwicklerzertifikat besorgen

Das ist der einzige Punkt, der Geld und Wartezeit kostet, und er ist nicht
optional.

Ohne Entwickler-ID wird ad-hoc signiert. macOS bindet die Freigabe für die
Systemtonaufnahme dann an die Prüfsumme des Programms – **jedes Update wirft sie
weg**, und die App liefert danach stumme Tonpuffer statt einer Fehlermeldung.
Wer eine unsignierte Fassung verteilt, verteilt eine App, die beim zweiten
Update scheinbar kaputtgeht.

1. Apple Developer Program, 99 $/Jahr
2. Zertifikat *Developer ID Application* anlegen und ins Schlüsselbund laden
3. Notarisierungs-Schlüssel unter App Store Connect → *Integrations* → *Keys*
   mit der Rolle *Developer* anlegen (`.p8`, Key-ID, Issuer-ID)

### Geheimnisse im Repository hinterlegen

*Settings → Secrets and variables → Actions*:

| Name | Inhalt |
|---|---|
| `MACOS_CERTIFICATE_P12` | `.p12` des Zertifikats, base64-kodiert |
| `MACOS_CERTIFICATE_PASSWORD` | Passwort des `.p12` |
| `MACOS_SIGNING_IDENTITY` | z. B. `Developer ID Application: Dein Name (TEAMID)` |
| `NOTARY_API_KEY` | Inhalt der `.p8`, base64-kodiert |
| `NOTARY_API_KEY_ID` | Key-ID |
| `NOTARY_API_ISSUER` | Issuer-ID |

Base64 erzeugen:

```bash
base64 -i zertifikat.p12 | pbcopy
```

### Repository einrichten

Beschreibung, Themen und Einstellungen stehen fertig in
[`Repo-Beschreibung.md`](Repo-Beschreibung.md).

---

## 1. Unterlagen in Stellung bringen

```bash
./GitHub/Bereitstellen.command
```

Zeigt erst, was es täte, und tut es nach einem ausdrücklichen `ja`. Danach
liegen `README.md`, `LICENSE`, `.github/` und die übrigen Dateien dort, wo
GitHub sie erwartet.

Danach durchsehen und die Platzhalter ersetzen:

- [x] Meldeweg in `SECURITY.md` und `CODE_OF_CONDUCT.md` (GitHub-Advisory)
- [x] Repo-Pfad `FVulcan/AlfredHelp` überall stimmig
- [ ] Bildschirmfoto unter `docs/bilder/overlay.png` abgelegt

---

## 2. Fassung festlegen

- [ ] `Resources/Info.plist`: `CFBundleShortVersionString` und `CFBundleVersion`
- [ ] `CHANGELOG.md`: Abschnitt *Unveröffentlicht* in die neue Nummer umbenennen,
      Datum eintragen, Vergleichslinks unten anpassen
- [ ] `GitHub/Release/Release-Notes-v<nummer>.md` anlegen – der Ablauf sucht
      genau diesen Dateinamen und erzeugt sonst automatische Notizen

---

## 3. Prüfen, bevor irgendetwas hochgeht

```bash
swift test                       # muss vollständig grün sein
./build.sh                       # baut dist/AlfredHelp.app
codesign --verify --deep --strict --verbose=2 dist/AlfredHelp.app
spctl --assess --type execute -vv dist/AlfredHelp.app
"dist/AlfredHelp.app/Contents/MacOS/AlfredHelp" --selftest
"dist/AlfredHelp.app/Contents/MacOS/AlfredHelp" --privacy-check
```

- [ ] Tests grün
- [ ] `spctl` sagt *accepted, source=Notarized Developer ID*
- [ ] Selbsttest ohne Beanstandung
- [ ] Datenschutzprüfung bestanden (Fenster bleibt in Aufnahmen unsichtbar)

### ⚠️ Der Test, den nur ein zweiter Mac liefern kann

Die Ersteinrichtung ist der Teil, der auf dem Entwicklungsrechner **nie** läuft –
dort ist ja alles schon da. Genau deshalb muss sie einmal auf einem Mac geprüft
werden, auf dem sie wirklich greift:

- [ ] Auf einem Mac **ohne Ollama** (zweiter Rechner, frisches Benutzerkonto
      oder eine VM) das gebaute Bündel öffnen
- [ ] Einrichtungsfenster erscheint und zeigt „Ollama wird eingerichtet"
- [ ] Ollama landet in `/Programme` – bei einem Nutzer ohne Administratorrechte
      in `~/Programme`
- [ ] Danach lädt `gemma3:4b` durch, und die App hört von selbst zu
- [ ] Ohne Netz gestartet: die App meldet den Fehler verständlich und stürzt
      nicht ab

Ein frisches Benutzerkonto ist der schnellste Weg dahin: *Systemeinstellungen →
Benutzer & Gruppen → Benutzer hinzufügen*, dann dort anmelden. Ollama liegt zwar
weiterhin in `/Programme`, aber die Modelle liegen unter `~/.ollama` und fehlen
dem neuen Konto – damit lässt sich wenigstens der Modell-Download echt prüfen.

---

## 4. Veröffentlichen

```bash
git add -A
git commit -m "AlfredHelp 1.0.0"
git tag -a v1.0.0 -m "AlfredHelp 1.0.0"
git push origin main --tags
```

Der Tag löst `release.yml` aus. Das Ergebnis ist ein **Entwurf**, keine fertige
Veröffentlichung – Absicht, damit dazwischen noch jemand hinsieht.

- [ ] Ablauf ist grün durchgelaufen
- [ ] Archiv aus dem Entwurf heruntergeladen, entpackt, gestartet – auf einem
      anderen Mac als dem, der es gebaut hat
- [ ] Prüfsumme in der `.sha256` stimmt mit der geladenen Datei überein
- [ ] Erst dann: *Publish release*

---

## 5. Danach

- [ ] `CHANGELOG.md` bekommt wieder einen leeren Abschnitt *Unveröffentlicht*
- [ ] In den Repo-Einstellungen die Veröffentlichung rechts anheften
- [ ] Ein Issue mit dem Titel „Rückmeldungen zu 1.0.0" aufmachen und anheften

---

## Wenn etwas schiefgeht

**Der Ablauf bricht beim Signieren ab.** Meist fehlt eines der Geheimnisse. Ohne
sie überspringt der Ablauf die Signatur und baut ad-hoc weiter – das Ergebnis
ist dann **nicht** veröffentlichungstauglich, auch wenn der Ablauf grün ist. Die
Stufe *Signatur des Archivs nachweisen* schlägt in dem Fall Alarm.

**`spctl` sagt „rejected".** Nicht notarisiert oder der Heftzettel fehlt.
`xcrun notarytool log <id>` nennt den Grund.

**Der Bau scheitert am SDK.** `runs-on: macos-latest` hat noch kein macOS-26-SDK.
Dann entweder auf ein festes Abbild umstellen, sobald GitHub eines anbietet,
oder lokal bauen und das Archiv von Hand an den Entwurf hängen.

**Ein Tag muss zurückgezogen werden.**

```bash
git tag -d v1.0.0
git push origin :refs/tags/v1.0.0
```

Solange die Veröffentlichung noch ein Entwurf ist, geht das ohne Spuren. Danach
nicht mehr – dann lieber eine neue Nummer.

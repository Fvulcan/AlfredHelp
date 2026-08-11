# Was in diesem Ordner liegt

Alles, was für eine Veröffentlichung auf GitHub gebraucht wird – fertig
geschrieben, aber **noch nicht in Stellung gebracht**. Das Projekt ist
unverändert lauffähig, und nichts hier verändert den Quelltext.

<sub>GitHub-FVulcan · angelegt am 2026-08-11</sub>

---

## Warum ein eigener Ordner und nicht gleich richtig

GitHub erkennt seine Dateien nur an festen Orten: `README.md`, `LICENSE` und
`CODE_OF_CONDUCT.md` im **Wurzelverzeichnis** des Repositorys, Vorlagen und
Abläufe unter `.github/`. Läge das alles schon dort, wäre die Veröffentlichung
faktisch vorbereitet und der erste `git push` würde sie auslösen.

Deshalb liegt hier die vollständige Fassung, und ein einziges Skript bringt sie
an ihren Platz – dann, wenn du es willst.

---

## Inhalt

| Datei | Wofür |
|---|---|
| `README.md` | Die Startseite des Repositorys. Was die App ist, wie man sie installiert, was gemessen wurde. |
| `LICENSE` | MIT-Lizenz. |
| `CHANGELOG.md` | Fassungsgeschichte nach *Keep a Changelog*. |
| `CONTRIBUTING.md` | Wie man beiträgt – inklusive der Eigenheiten dieses Projekts (Signatur, Messwerte, Sprache). |
| `CODE_OF_CONDUCT.md` | Contributor Covenant 2.1, deutsch. |
| `SECURITY.md` | Meldeweg für Sicherheitslücken. |
| `.gitattributes` | Zeilenenden und Sprachstatistik. |
| `.github/workflows/ci.yml` | Baut und testet bei jedem Push. |
| `.github/workflows/release.yml` | Baut auf einen Tag hin ein Archiv und legt einen **Entwurf** einer Veröffentlichung an. |
| `.github/ISSUE_TEMPLATE/` | Zwei Formulare: Fehler und Wunsch. |
| `.github/PULL_REQUEST_TEMPLATE.md` | Checkliste für Änderungsanträge. |
| `Release/Release-Checkliste.md` | Der Ablauf einer Veröffentlichung, Schritt für Schritt. |
| `Release/Release-Notes-v1.0.0.md` | Fertiger Text für die erste Veröffentlichung. |
| `Release/Repo-Beschreibung.md` | Beschreibung, Themen und Einstellungen für die Repo-Oberfläche. |
| `Bereitstellen.command` | Kopiert alles an seinen Platz. Fragt vorher nach. |

---

## Wenn es so weit ist

```
./GitHub/Bereitstellen.command
```

Das Skript zeigt zuerst, was es tun würde, und tut es erst nach einem
ausdrücklichen `ja`. Es verschiebt dabei die bisherige `README.md` – die
technische Dokumentation – nach `docs/Technische-Dokumentation.md` und setzt die
kürzere Startseite an ihre Stelle. Nichts wird gelöscht.

Danach steht in `Release/Release-Checkliste.md`, was noch fehlt: Signatur,
Notarisierung, Tag, Veröffentlichung.

---

## Stand

Bereitgestellt am 2026-08-11. Die Dateien liegen im Wurzelverzeichnis, der
Meldeweg für Sicherheitslücken läuft über GitHubs vertraulichen Kanal, und der
Repo-Pfad ist überall `Fvulcan/AlfredHelp`.

Offen bleibt nur eines: ein **Bildschirmfoto** unter `docs/bilder/overlay.png`.
Die `README.md` bindet derzeit bewusst keines ein – ein toter Bild-Link sähe
schlechter aus als gar keiner. Wer eines ablegt, trägt die Zeile

```markdown
![Das Overlay im Betrieb](docs/bilder/overlay.png)
```

unter der Einleitung nach und benutzt dasselbe Bild als Social-Preview.

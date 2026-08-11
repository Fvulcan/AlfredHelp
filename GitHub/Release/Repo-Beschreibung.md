# Einstellungen der Repo-Oberfläche

Zum Kopieren. Alles hier trägt nichts zur Funktion bei – es entscheidet nur
darüber, ob das Projekt gefunden und verstanden wird.

---

## Beschreibung

*Settings → oben rechts „About" → Description* (max. 350 Zeichen):

```
Macht mit, was dein Mac abspielt: transkribiert live, übersetzt ins Deutsche, erkennt Fragen der Gegenseite und schreibt eine vorlesbare Antwort. Vollständig lokal über Ollama – ohne Cloud, ohne Konto, ohne Internet im Betrieb. Richtet sich beim ersten Start selbst ein.
```

## Website

```
(leer lassen, oder später eine Projektseite)
```

## Themen

*About → Topics*:

```
macos  swift  swiftui  ollama  llm  local-llm  speech-recognition
speech-to-text  translation  meeting-assistant  privacy  on-device
screencapturekit  german  real-time
```

## Häkchen im About-Kasten

- [x] Releases
- [ ] Packages
- [ ] Deployments
- [ ] Environments

---

## Repo-Einstellungen

*Settings → General*:

| Einstellung | Wert | Warum |
|---|---|---|
| Default branch | `main` | |
| Wikis | aus | Die Dokumentation liegt im Repo und altert dort nicht getrennt vom Code. |
| Issues | an | |
| Discussions | an | Die Vorlagen verweisen darauf. |
| Projects | aus | |
| Allow merge commits | an | |
| Allow squash merging | an | |
| Allow rebase merging | aus | |
| Automatically delete head branches | an | |

*Settings → Branches → Rule für `main`*:

- [x] Require a pull request before merging
- [x] Require status checks to pass → `Bauen und testen`
- [x] Require branches to be up to date before merging

*Settings → Actions → General*:

- Workflow permissions: **Read and write** – `release.yml` braucht das, um den
  Entwurf anzulegen.

---

## Vorschaubild

*Settings → General → Social preview*, 1280 × 640 px.

Ein Bildschirmfoto des Overlays im Betrieb wirkt besser als ein Logo: Man sieht
sofort, was die App tut. Links das mitlaufende Gespräch, rechts eine
Antwortkarte.

Dasselbe Bild gehört als `docs/bilder/overlay.png` ins Repo – die `README.md`
bindet es dort ein.

---

## Erster Eindruck – worauf es ankommt

Die drei Dinge, die dieses Projekt von einem beliebigen weiteren
Meeting-Werkzeug unterscheiden, gehören nach ganz oben und stehen deshalb schon
in der `README.md`:

1. **Es läuft wirklich lokal.** Nicht „datenschutzfreundlich", sondern: ein
   einziger Netzwerkpfad zu `127.0.0.1`, und nach außen exakt ein Download bei
   der Einrichtung.
2. **Die Zahlen sind gemessen.** Precision, Recall, Latenzen, Modellrangliste –
   alles aus `Benchmarks/`, mit Methodik daneben.
3. **Es installiert sich selbst.** Herunterladen, öffnen, fertig. Kein
   Terminal, kein Homebrew, keine Anleitung.

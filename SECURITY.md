# Sicherheit

## Lücken melden

**Bitte nicht als öffentliches Issue.** Stattdessen über GitHubs vertraulichen
Weg:

*Security → Report a vulnerability* unter
<https://github.com/Fvulcan/AlfredHelp/security/advisories/new>

Das ist der einzige Meldeweg – er geht direkt und nicht öffentlich an den
Betreuer des Projekts.

Antwort in der Regel innerhalb von sieben Tagen. Wer eine Lücke meldet, wird auf
Wunsch im Hinweis genannt.

## Unterstützte Fassungen

| Fassung | Wird versorgt |
|---|---|
| 1.0.x | ✅ |
| älter | – |

---

## Was diese Anwendung tut, und was nicht

Das ist keine Werbung, sondern die Angriffsfläche – sie gehört benannt.

### Ton

Der Systemton wird über ScreenCaptureKit abgegriffen und **nie auf die
Festplatte geschrieben**. Die Spracherkennung läuft in Apples geräteinternen
Modellen.

### Netzwerk

Es gibt genau **zwei** ausgehende Pfade:

1. **`127.0.0.1:11434`** – Ollama. Der HTTP-Client ist fest auf Loopback
   gesetzt und mit leerem Proxy-Wörterbuch konfiguriert, damit auch ein
   systemweit eingetragener Proxy diesen Verkehr nie zu sehen bekommt.
   Gesprächsinhalte gehen ausschließlich hierhin.

2. **`ollama.com` / `github.com`** – einmalig bei der Ersteinrichtung, um
   Ollama zu laden. Es werden dabei **keine Daten gesendet**, nur eine Datei
   geholt. Danach nie wieder.

Ein dritter Pfad existiert nicht.

### Die Ersteinrichtung

Das ist die heikelste Stelle der Anwendung: Sie lädt fremden Code aus dem Netz
und legt ihn in den Programme-Ordner. Deshalb ist sie so gebaut:

- Geladen wird nur vom offiziellen Ort des Herstellers, über TLS.
- **Vor** jedem Schreibzugriff außerhalb des temporären Ordners wird geprüft:
  `codesign --verify --deep --strict`, dann die Team-Kennung `3MU9H2V9Y9` und
  eine Entwickler-ID-Signatur. Eine bloß *heile* Signatur genügt nicht – ein
  beliebiges anderes, sauber signiertes Programm fällt durch. Das ist als Test
  festgehalten (`Tests/AlfredHelpCoreTests/SetupTests.swift`).
- Erst danach wird der Quarantäne-Merker entfernt. Was Gatekeeper prüfen würde,
  ist zu diesem Zeitpunkt bereits geprüft.
- Ohne Administratorrechte wird nach `~/Programme` ausgewichen. Es gibt **keine**
  Passwortabfrage und keinen privilegierten Helfer.
- Eine bestehende Installation wird nie ersetzt oder angefasst.

Abschaltbar unter *Einstellungen › Modelle › Dienst*. Dann meldet die App nur
noch, was fehlt.

### Berechtigungen

| Berechtigung | Wofür |
|---|---|
| Bildschirm- & Systemaudioaufnahme | den Ton der Gegenseite hören |
| Mikrofon | optional, für den eigenen Gesprächskontext |
| Spracherkennung | Apples geräteinterne Modelle |

Ein Sandkasten ist nicht aktiv: Die Anwendung startet Ollama als eigenen Prozess
und schreibt bei der Ersteinrichtung in den Programme-Ordner. Beides geht in
einem Sandkasten nicht.

### Was lokal gespeichert wird

`~/Library/Application Support/AlfredHelp/Protokolle` – nur Gesprächsprotokolle,
nur wenn eingeschaltet, abschaltbar in den Einstellungen. Sonst nichts.

---

## Bekannte Einschränkung

Ohne Entwicklerzertifikat gebaute Fassungen sind ad-hoc signiert. macOS bindet
die Audiofreigabe dann an die Prüfsumme des Programms, die sich mit jedem Bau
ändert. Das ist eine Unbequemlichkeit, keine Lücke – aber es erklärt, warum
veröffentlichte Fassungen signiert und notarisiert sein müssen.

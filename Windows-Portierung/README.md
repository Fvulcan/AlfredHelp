# AlfredHelp für Windows – vollständige Portierungsvorlage

<sub>GitHub-FVulcan · erstellt am 2026-08-10 aus dem macOS-Quellstand in `../Sources`</sub>

Diese Datei ist der Auftrag und die Spezifikation für eine **1:1-Portierung** der
macOS-Anwendung AlfredHelp nach Windows. Sie ist so geschrieben, dass eine neue
Claude-Code-Sitzung ohne Vorwissen daraus arbeiten kann.

**Der Swift-Quellcode liegt direkt daneben und ist die verbindliche Wahrheit.**
Wo diese Datei und `../Sources/**` sich widersprechen, gilt der Quellcode. Jede
Zahl, jeder Prompt und jede Wortliste in dieser Datei wurde aus ihm entnommen und
mit Dateipfad belegt. Nichts davon ist geschätzt oder frei erfunden.

---

## 0. Auftrag in drei Sätzen

Baue dieselbe Anwendung für Windows: eine Tray-Anwendung, die **jeden Ton, den
der PC abspielt**, mithört, ihn live ins Deutsche übersetzt, Fragen der Gegenseite
selbstständig erkennt und binnen unter einer Sekunde eine vorlesbare Antwort
anzeigt – **vollständig lokal**, ohne Cloud, ohne Konto, ohne Internetverbindung
im Betrieb.

Verhalten, Fenstergestaltung, deutsche Texte, Schwellenwerte, Prompts und
Latenzziele sind zu übernehmen, nicht neu zu erfinden. Ausgetauscht wird nur, was
auf Windows technisch anders sein **muss** (Abschnitt 8) – und das ausschließlich
an den in Abschnitt 8 benannten Stellen.

---

## 1. Was die Anwendung für den Nutzer tut

Der Nutzer sitzt in einem Videocall (Teams, Zoom, Discord, Browser). Die
Gegenseite spricht Englisch. AlfredHelp liegt als schmales, schwebendes Fenster
unten rechts über dem Call:

* **Links** läuft das Transkript. Groß die deutsche Übersetzung, klein darunter
  das Original. Während gesprochen wird, steht die noch vorläufige Hypothese
  kursiv und grau am Ende.
* **Rechts** erscheinen Antwortkarten. Sobald die Gegenseite eine Frage stellt,
  taucht dort automatisch eine Karte auf: oben groß **ein bis drei Sätze zum
  Vorlesen**, darunter der aufklappbare Bereich „Ausführlich" mit Begründung,
  Zahlen und Randfällen. Rechts in der Kopfzeile der Karte steht die gemessene
  Zeit vom Satzende bis zum ersten Antwortwort.
* Das Fenster **nimmt dem Call nie den Fokus** und ist **aus der Bildschirm­freigabe
  ausgeblendet** – die Gegenseite sieht es nicht, auch nicht auf geteiltem Bildschirm.

Der Nutzer trifft genau **eine** Entscheidung: welches Sprachmodell. Alles
andere – Ollama starten, Modell laden, Hilfsmodell wählen, zuhören beginnen –
macht die Anwendung selbst.

### 1.1 Der Nutzer startet nur die App – sonst nichts

**Das ist eine harte Anforderung, keine Bequemlichkeit.** Der Nutzer doppelklickt
AlfredHelp. Ab da fährt alles im Hintergrund von selbst hoch, ohne Terminal, ohne
PowerShell, ohne vorher irgendeinen Dienst zu starten:

1. **Ollama wird von AlfredHelp selbst gestartet.** Läuft der Dienst schon, wird
   er benutzt; läuft er nicht, startet ihn die Anwendung – ist Ollama als Programm
   installiert, im Hintergrund und ohne sichtbares Fenster, sonst als
   `ollama.exe serve` als Kindprozess. Danach wird gewartet, bis der Dienst
   antwortet (Abschnitt 7.2).
2. **Das gewählte Modell wird geladen und aufgewärmt** – erst das Antwortmodell,
   dann das kleine Hilfsmodell, damit die erste echte Äußerung nicht die Ladezeit
   bezahlt (`AssistantPipeline.warmUp`, `../Sources/AlfredHelpCore/Pipeline/AssistantPipeline.swift:67`).
3. **Das Overlay erscheint** (Einstellung `launchOverlayOnStart`, Standard an).
4. **Das Mithören beginnt automatisch**, sobald Ollama erreichbar, ein
   Antwortmodell installiert und die Tonerfassung nutzbar ist – ohne dass der
   Nutzer auf „Start" drückt (`autoStartSession`, Standard an; `AppModel.bootstrap`
   und `autoStartIfReady`, `../Sources/AlfredHelpApp/AppModel.swift:104`).

Nachgewiesen auf macOS: Bei **gestopptem Ollama genügt der Start von AlfredHelp**,
danach antwortet der Dienst. Genau dieses Verhalten ist auf Windows
nachzubauen und zu belegen – der Selbsttest (`--selftest`) startet Ollama
ebenfalls selbst und ist damit die Prüfung dafür.

Wer das nicht will, schaltet in den Einstellungen „**Beim Programmstart sofort
zuhören**" ab. Der Standard bleibt: einschalten und loslegen.

Umgekehrt gilt: AlfredHelp beendet Ollama **nicht** wieder. Wurde Ollama als
Programm gestartet, verwaltet es seinen Dienst selbst und überlebt das Beenden
von AlfredHelp.

---

## 2. Verbindliche Architektur (unverändert übernehmen)

```
Systemton (Loopback, alle Apps)   ─┐
                                   ├─→ Spracherkennung (lokal, je Quelle eine Instanz)
Mikrofon (optional)               ─┘        │
                                             │ vorläufige + finale Ergebnisse
                                             ▼
                                   Satzweiser Zusammenbau (UtteranceAssembler)
                                             │
             ┌───────────────────────────────┼───────────────────────────┐
             ▼                               ▼                           ▼
   Übersetzung (Ollama,            Frageerkennung             Rollierende
    Streaming, seriell)      Heuristik → LLM (Streaming)     Zusammenfassung
             │                          │                            │
             ▼                          ▼                            ▼
      deutsche Zeile          Antwort (Ollama, Streaming) ←── Gesprächsgedächtnis
```

Modulgrenzen wie im Original: ein **Core ohne jede UI-Abhängigkeit** (testbar,
CLI-fähig) und darüber eine dünne UI-Schicht.

| macOS-Ordner | Inhalt | Windows-Entsprechung |
|---|---|---|
| `Sources/AlfredHelpCore/Audio` | Erfassung, Pegel, Ausgabelautstärke | `AlfredHelp.Core/Audio` |
| `Sources/AlfredHelpCore/Transcription` | Erkenner-Anbindung, Resampling, Stille-Gate | `AlfredHelp.Core/Transcription` |
| `Sources/AlfredHelpCore/Ollama` | HTTP-Client, Supervisor, Modellkatalog | `AlfredHelp.Core/Ollama` |
| `Sources/AlfredHelpCore/Intelligence` | Prompts, Textwerkzeuge, Gedächtnis, Klassifikator | `AlfredHelp.Core/Intelligence` |
| `Sources/AlfredHelpCore/Pipeline` | Orchestrierung, Sitzungssteuerung | `AlfredHelp.Core/Pipeline` |
| `Sources/AlfredHelpCore/Settings` | `AppSettings`, `SettingsStore` | `AlfredHelp.Core/Settings` |
| `Sources/AlfredHelpApp` | Oberfläche, Overlay, Hotkeys, Diagnose-CLI | `AlfredHelp.App` |

**Empfohlener Technikstapel:** .NET 8 (oder neuer), C#, **WPF** für die
Oberfläche, WinForms-`NotifyIcon` für das Tray-Symbol, `NAudio` für Audio,
`Whisper.net` für die Spracherkennung, `System.Text.Json` und `HttpClient` ohne
weitere Abhängigkeiten für Ollama. Begründung: native Windows-Anwendung ohne
zweite Laufzeit, eine einzige selbstenthaltene EXE (siehe Abschnitt 11) und
GPU-Beschleunigung für die Erkennung.

---

## 3. Der Audioweg

### 3.1 Systemton

macOS: `ScreenCaptureKit` (`../Sources/AlfredHelpCore/Audio/ScreenCaptureAudio.swift`).
Windows: **WASAPI-Loopback** auf dem Standard-Renderendpunkt
(`NAudio.CoreAudioApi.WasapiLoopbackCapture`). Das ist der direkte Ersatz und auf
Windows der dokumentierte Weg – keine Berechtigung, kein Aggregatgerät, keine
virtuellen Kabel.

Verbindliche Eigenschaften, aus dem Original übernommen:

* Ausgabeformat an die Pipeline: **Mono, float32**. Mehrkanal wird durch
  Aufsummieren und Teilen durch die Kanalzahl gemischt (siehe `mixdown` in
  `ScreenCaptureAudio.swift:233`), nicht durch Verwerfen von Kanälen.
* Abtastrate der Erfassung: was der Endpunkt liefert (meist 48 000 Hz).
  Resampling auf die Erkennerrate passiert erst in der Transkriptionsschicht.
* Pro Block wird der **Spitzenpegel** (Maximum von `abs(sample)`) mitgeliefert.
  Er ist die Grundlage für Pegelanzeige, Stille-Gate und Finalisierung. Ohne ihn
  funktioniert die halbe Anwendung nicht.
* **Die eigene Ausgabe darf nicht mit erfasst werden.** macOS setzt
  `excludesCurrentProcessAudio = true`. AlfredHelp auf Windows spielt selbst
  keinen Ton ab; sollte das je hinzukommen, ist der eigene Prozess über
  prozess-spezifisches Loopback (`ActivateAudioInterfaceAsync` mit
  `AUDIOCLIENT_ACTIVATION_PARAMS`, Prozessausschluss) auszunehmen.
* Gerätewechsel zur Laufzeit (Kopfhörer eingesteckt, Standardgerät geändert)
  muss die Erfassung selbst neu aufbauen – `MMNotificationClient` abonnieren.

**Die wichtigste geerbte Lehre:** Stille ist kein Fehler und ein laufender Stream
ist kein Beweis. Auf macOS liefert eine fehlende Freigabe formal korrekte Puffer
voller Nullen. Auf Windows gibt es dieses Freigabeproblem nicht, aber **denselben
Effekt aus anderer Ursache**: stummgeschalteter oder auf null gedrehter Ausgang,
Exklusivmodus einer anderen Anwendung, oder schlicht: es spielt gerade nichts.
Deshalb wird der Zustand des Ausgabegeräts genauso geprüft wie in
`../Sources/AlfredHelpCore/Audio/OutputVolume.swift`:

* `MMDevice.AudioEndpointVolume.Mute` und `.MasterVolumeLevelScalar` lesen.
* Schwelle für „faktisch stumm": **Skalar < 0,001** (macOS-Begründung: der
  Gerätewert ist nicht linear zum Regler; Regler 40 % ⇒ Skalar 0,06 – eine
  großzügigere Schwelle würde leise, aber hörbare Einstellungen als stumm melden
  und damit ein echtes Problem verdecken).
* Die Meldung an den Nutzer ist die wörtlich übernommene:
  „*„GERÄT" ist stummgeschaltet – die Aufnahme bekommt dieselbe Stille wie deine
  Ohren.*" bzw. „*Die Lautstärke von „GERÄT" steht auf null – …*"
* Diese Erklärung hat **Vorrang** vor der Meldung „kein Systemton": erst prüfen,
  ob der Ausgang stumm ist, und nur wenn nicht, ein echtes Erfassungsproblem
  melden (`AppModel.apply(.audioPermissionNeeded)`, `AppModel.swift:524`).

Zu klären beim Bau (messen, nicht annehmen): ob WASAPI-Loopback auf der
Zielmaschine **vor oder nach** dem Endpunktregler abgreift. Auf macOS ist es
danach, was die ganze Stumm-Erklärung nötig macht. Falls Windows davor abgreift,
bleibt die Prüfung trotzdem drin – sie meldet dann nur seltener an.

### 3.2 Mikrofon

Optional, standardmäßig an. Entspricht
`../Sources/AlfredHelpCore/Audio/MicrophoneCapture.swift`:

* `WasapiCapture` auf dem Standard-Aufnahmegerät, Konvertierung nach Mono float32.
* Blockgröße rund **100 ms** (`max(1024, Abtastrate / 10)` Rahmen).
* Kein Zugriff ⇒ kein Fehlerabbruch, sondern der Hinweis: „*Ohne Mikrofonzugriff
  wird nur die Gegenseite transkribiert.*" (`SessionCoordinator.swift:136`).
  Windows-Äquivalent zur Berechtigung: Einstellungen › Datenschutz › Mikrofon.
* **Auf eigene Fragen wird nie geantwortet** (Einstellung
  `answerOnlySystemAudio`, Standard `true`). Das Mikrofon liefert nur
  Gesprächskontext.

### 3.3 Pegelmessung und Anzeige

Aus `../Sources/AlfredHelpCore/Pipeline/SessionCoordinator.swift:359`:

* Pegel-Timer alle **80 ms**. Der seit dem letzten Tick gesehene Spitzenwert
  wird ausgegeben und anschließend mit **Faktor 0,55** abgeklungen, damit die
  Anzeige weich fällt statt zu springen.
* Die Anzeige selbst skaliert **in Dezibel**, nicht linear
  (`Theme.swift:59`): `dB = 20·log10(pegel)`, dargestellter Anteil
  `min(1, max(0, (dB + 60) / 60))`, unter Pegel 0,0005 wird 0 gezeigt.

---

## 4. Spracherkennung

Das ist die **einzige Stelle mit einer echten technischen Abweichung** – und
gleichzeitig die Stelle, an der die gefühlte Qualität der Anwendung entschieden
wird. Bitte diesen Abschnitt vollständig lesen, bevor Code entsteht.

### 4.1 Was macOS tut, und warum das so gebaut ist

macOS nutzt `SpeechAnalyzer` + `SpeechTranscriber` (on-device, ab macOS 26),
je Quelle eine eigene Instanz, mit den Optionen `volatileResults` (Wörter,
während noch gesprochen wird) und `fastResults`
(`../Sources/AlfredHelpCore/Transcription/SpeechAssets.swift:56`).

Der teuer erkaufte Kern des Ganzen steht in
`../Sources/AlfredHelpCore/Pipeline/SessionCoordinator.swift:317`:

> `SpeechAnalyzer` finalisiert ein Segment erst, wenn er sich sicher fühlt –
> gemessen 4,5 bis 7,0 Sekunden nach Sprechende, oft erst mit der *nächsten*
> Äußerung. Da die Pipeline nur auf finalen Text reagiert, wirkte das so, als
> würde eine Frage erst mit der übernächsten beantwortet.

Die Lösung: **Finalisierung erzwingen, sobald der Sprecher 600 ms lang im Audio
still ist.** Ausdrücklich **nicht** anhand der Textstabilität – das wurde zuerst
gebaut und verworfen, weil eine Hypothese auch zwischen zwei Wörtern stillsteht
und eine gesprochene Frage dadurch in drei finalisierte Bruchstücke zerfiel.

Gemessen (`--recognition-latency`, README-Tabelle):

| Äußerung | vorher | nachher |
|---|---:|---:|
| „Wie lange dauert eine vollständige Neuindizierung …?" | 4 451 ms | **782 ms** |
| „Und was kostet uns das im Monat?" | 6 991 ms | **1 048 ms** |
| Langer Satz mit drei Binnenpausen | – | **1 178 ms**, ungeteilt |

### 4.2 Was Windows tun soll

Es gibt auf Windows kein Gegenstück zu `SpeechAnalyzer`.
`Windows.Media.SpeechRecognition` ist an installierte Systemsprachpakete
gebunden, diktatorientiert und qualitativ deutlich schwächer – **nicht
verwenden**, außer als optionaler Notnagel.

**Empfehlung: `Whisper.net` (whisper.cpp-Bindung) mit GPU-Beschleunigung
(CUDA/Vulkan), Fallback CPU.** Modell: `ggml-large-v3-turbo` wenn genug VRAM
neben Ollama frei ist, sonst `ggml-medium` oder `ggml-small`. Mehrsprachig
zwingend – die Gegenseite spricht laut Standardeinstellung `en-US`, der Nutzer
`de-DE`, und beide Quellen laufen in **getrennten Instanzen mit getrennter
Sprache**.

Whisper arbeitet blockweise, nicht als Endlosstrom. Die vorläufigen/finalen
Ergebnisse müssen deshalb selbst erzeugt werden. Verbindlicher Entwurf:

1. **Ringpuffer** je Quelle, 16 kHz Mono float32 (Whispers Eingangsformat), Länge
   30 s.
2. **Sprachaktivität** über den bereits vorhandenen Spitzenpegel je Block:
   Ein Block gilt als Sprache ab **Pegel ≥ 0,01** (≈ −40 dBFS,
   `SessionCoordinator.speechLevelThreshold`, `SessionCoordinator.swift:343`).
   Wer es besser will, nimmt zusätzlich WebRTC-VAD – die Schwelle bleibt trotzdem
   die Rückfallebene.
3. **Segmentstart:** erster Sprachblock nach Stille. Der Vorlauf aus dem
   Stille-Gate (Abschnitt 4.3) gehört mit ins Segment.
4. **Vorläufiges Ergebnis:** alle **500 ms** das laufende Segment einmal
   greedy dekodieren (kein Beam, keine Temperatur-Fallbacks, `no_context`), das
   Ergebnis als *volatile* melden. Diese Ausgabe geht **nur** in die Anzeige, nie
   in die Pipeline.
5. **Finales Ergebnis:** sobald **600 ms** ununterbrochen kein Sprachblock mehr
   kam (`SessionCoordinator.speechPauseSeconds = 0.6`), das Segment ein letztes
   Mal dekodieren – diesmal mit ordentlichen Parametern – und als *final* melden.
   Danach Segment schließen.
   **Mindestabstand zwischen zwei erzwungenen Finalisierungen derselben Quelle:
   1,0 s** (`SessionCoordinator.swift:328`).
6. **Notbremse:** Ein Segment, das **15 s** ununterbrochen läuft, wird an der
   leisesten Stelle der letzten Sekunde geschnitten und finalisiert. Sonst wartet
   die Antwort auf einen Monolog.
7. Whisper liefert je Segment `avg_logprob`. Daraus eine Konfidenz 0…1 ableiten
   (z. B. `exp(avg_logprob)`, gekappt) und als `confidence` mitgeben – im
   Original wird sie gemittelt und mitgeführt, aber nirgends als Schwelle benutzt.

**Erwartetes Ergebnis:** Dieser Aufbau ist strukturell **schneller** als der
macOS-Weg, weil dort erst gegen die Trägheit von `SpeechAnalyzer` angekämpft
werden musste. Zielwert: **Satzende bis finaler Text unter 900 ms.** Das ist
messbar und muss gemessen werden (Abschnitt 12, `--recognition-latency`).

**Erstmaliger Modell-Download:** Das Whisper-Modell muss einmalig geladen werden
(Hugging Face, `ggerganov/whisper.cpp`). Das ist das Gegenstück zu Apples
Sprachasset-Download (`SpeechAssets.ensureModel`) und die **einzige** weitere
Netzverbindung neben `ollama pull`. Fortschritt anzeigen wie im Original:
„*Sprachmodell wird geladen … NN %*" (`SessionCoordinator.swift:110`). Danach
läuft alles offline. In der Datenschutz-Tafel der Einstellungen ist dieser
einmalige Download ehrlich zu benennen.

### 4.3 Stille-Gate („Stromsparmodus")

Aus `../Sources/AlfredHelpCore/Transcription/TranscriptionEngine.swift:41`
wörtlich zu übernehmen:

| Parameter | Wert | Bedeutung |
|---|---|---|
| `threshold` | **0,0018** (≈ −55 dBFS) | darunter gilt Audio als Stille |
| `holdSeconds` | **1,5 s** | so lange nach dem letzten Sprachblock wird weiter gefüttert |
| `prerollSeconds` | **0,5 s** | Vorlauf, damit kein Wortanfang abgeschnitten wird |
| `enabled` | = Einstellung `powerSaving` (Standard **an**) | |

Verhalten: Solange geschlossen, werden Blöcke in einem Vorlaufpuffer gehalten
(maximal 0,5 s, älteste fallen heraus). Öffnet das Gate, wird **erst der
komplette Vorlauf** und dann der aktuelle Block weitergereicht. Ohne diesen
Vorlauf fehlt regelmäßig die erste Silbe.

Man beachte die **zwei verschiedenen Schwellen**: 0,0018 fürs Gate (was ist
überhaupt Signal), 0,01 für „hier spricht jemand" (was beendet einen Satz). Sie
sind absichtlich verschieden und dürfen nicht zusammengelegt werden.

---

## 5. Vom Erkennertext zur Äußerung

`../Sources/AlfredHelpCore/Intelligence/Conversation.swift:49` (`UtteranceAssembler`).
Eine Instanz je Quelle. Nimmt **ausschließlich finale** Erkennerergebnisse.

| Parameter | Wert |
|---|---|
| `silenceFlushSeconds` | **1,1 s** – Ausgabe eines Fragments ohne Satzzeichen nach dieser Pause |
| `continuationFlushSeconds` | **2,6 s** – stattdessen, wenn das Fragment erkennbar mitten im Gedanken abbricht |
| `maxPendingCharacters` | **320** – ab dieser Länge wird bedingungslos ausgegeben |
| `minimumCharacters` | **2** – kürzeres gilt als Erkennerrauschen und wird verworfen |

Ablauf: Neuer finaler Text wird an den offenen Rest angehängt (mit Leerzeichen).
Anschließend wird in **vollständige Sätze plus Rest** zerlegt; jeder vollständige
Satz wird sofort als Äußerung ausgegeben. Genau das macht den Assistenten
schnell: die Frage geht in dem Moment weiter, in dem das Fragezeichen fällt, und
nicht, wenn der Sprecher irgendwann aufhört.

Ein Leerlauf-Timer alle **250 ms** prüft, ob ein offener Rest fällig ist
(`SessionCoordinator.startTimers`, `SessionCoordinator.swift:348`), und stößt im
selben Tick die erzwungene Finalisierung an.

### 5.1 Satzzerlegung (`TextUtilities.splitSentences`)

Aus `../Sources/AlfredHelpCore/Intelligence/TextUtilities.swift:48`. Regeln:

* Satzende bei `.`, `?`, `!`, `…` – **nur**, wenn danach Leerraum oder Textende
  folgt. Schließende Zeichen `"`, `”`, `“`, `'`, `)` werden vorher noch
  eingesammelt.
* **Abkürzungen beenden keinen Satz.** Liste (unverändert übernehmen):
  `z.b., u.a., d.h., bzw., ca., usw., evtl., ggf., inkl., dr., prof., mr., mrs.,
  ms., st., nr., abb., vgl., e.g., i.e., etc., vs., approx., fig., no.`
* Ein Punkt direkt nach einer Ziffer („3.") beendet keinen Satz.

---

## 6. Frageerkennung – der Kern der Anwendung

Drei Klassen, zwei Stufen. Gemessen über 123 gelabelte DE/EN-Beispiele in
`../Benchmarks/frageerkennung.json`: **Precision 1,000 · Recall 1,000 · 0 False
Positives von 41 Nicht-Fragen · 0 False Negatives von 72 Fragen · Median 0 ms ·
p90 492 ms · 45 von 72 Fragen ohne jeden Modellaufruf.**

Diese Zahlen sind das Abnahmekriterium der Portierung (Abschnitt 12). Der
Datensatz liegt bereits im Repository und wird unverändert weiterverwendet.

### 6.1 Stufe 1 – Heuristik, 0 ms

`TextUtilities.assessQuestion` (`../Sources/AlfredHelpCore/Intelligence/TextUtilities.swift:288`).
Rückgabe ist dreiwertig:

```
notQuestion            → nichts tun
incomplete             → auf die Fortsetzung warten
question(confidence)   → Konfidenz 0…1
```

**Die Wortlisten sind Daten, kein Code.** Sie umfassen Deutsch, Englisch,
Französisch, Spanisch, Italienisch und Niederländisch und sind
`TextUtilities.swift:95–256` **vollständig und unverändert** zu übernehmen:

| Liste | Zeile in `TextUtilities.swift` | Zweck |
|---|---|---|
| `interrogativeOpeners` | 95 | Frageworte und Verb-Erst-Stellung, 6 Sprachen |
| `continuationEndings` | 153 | Wörter, auf die ein fertiger Satz nicht endet |
| `shortQuestionWhitelist` | 177 | vollständige Kurzfragen („Warum?", „Und dann?") |
| `reportedSpeechMarkers` | 186 | berichtete/eingebettete Fragen, Meta-Sätze |
| `rhetoricalMarkers` | 204 | rhetorische Fragen |
| `anchoredRequests` | 214 | Bitten, die **nur am Satzanfang** zählen |
| `anywhereRequests` | 224 | Bitten, die überall zählen |
| `repeatRequests` | 238 | Bitten um Wiederholung |
| `tagEndings` | 251 | Bestätigungs-Endungen („…, oder?", „…, right?") |

Der Entscheidungsbaum je Satz (`assessSentence`, Zeile 328) in exakter
Reihenfolge – die Reihenfolge ist Teil der Korrektheit:

1. Kurzfragen-Whitelist trifft → **0,95**
2. Bitte um Wiederholung enthalten → **0,95**
3. Rhetorik-Marker enthalten → **keine Frage**
4. Marker für berichtete Rede enthalten → mit Fragezeichen **0,5**, ohne
   **keine Frage**
5. **Mit Fragezeichen:**
   * endet auf Bestätigungs-Endung → 0,95
   * ≤ 3 Wörter → 0,95 wenn erstes Wort ein Frageerkennungswort ist, sonst 0,60
   * erstes oder zweites Wort ist Frageerkennungswort → 0,95
   * sonst → 0,90 wenn irgendwo ein Frageerkennungswort steht, sonst 0,80
6. **Ohne Fragezeichen:**
   * Nachlaufendes Fragment, das abbricht → **unvollständig**
   * beginnt mit verankerter Bitte → 0,75
   * enthält freie Bitte → 0,80
   * endet ohne Satzzeichen auf einem Fortsetzungswort → **unvollständig**
   * ≤ 2 Wörter → keine Frage (Rückkanal: „Okay", „Mhm")
   * erstes Wort Frageerkennungswort, oder zweites bei ≥ 4 Wörtern → 0,75 bei
     ≥ 4 Wörtern, sonst 0,55
   * sonst → keine Frage

Bei **mehreren Sätzen** in einer Äußerung wird jeder Satz einzeln bewertet und
die höchste Konfidenz genommen – **außer** der Sprecher beantwortet die Frage im
selben Atemzug selbst: Beginnt der Folgesatz mit `weil`, `because`, `na weil`
oder `denn `, zählt die Frage nicht (`TextUtilities.swift:312`).

`endsIncomplete` (Zeile 267) entscheidet zusätzlich, ob der Assembler länger
warten soll: Endet auf Komma → unvollständig; endet auf ein Fortsetzungswort →
unvollständig; **außer** der ganze Text ist mit ≤ 3 Wörtern selbst eine
Kurzfrage („Und dann").

### 6.2 Stufe 2 – lokales Modell, nur im Graubereich

`../Sources/AlfredHelpCore/Intelligence/QuestionClassifier.swift`.

* Konfidenz **≥ 0,95** (`questionCertaintyShortcut`): **sofort antworten**, der
  Klassifikator läuft nur noch parallel als Veto.
* Konfidenz **≥ 0,3** (`questionHeuristicThreshold`, einstellbar 0,1–0,8) und
  **< 0,95**: Klassifikator entscheidet.
* Darunter: nichts.

Aufruf: Schnellmodell, `temperature 0`, `num_predict 220`, `num_ctx 4096`,
JSON-Schema erzwungen, Kontext = letzte **6** Wortmeldungen mit Token-Budget
**400** (`AssistantPipeline.swift:384`).

**Die frühe Entscheidung ist der Trick** (`QuestionClassifier.earlyDecision`,
Zeile 21): Im Teilstrom wird nach `"status"` gesucht, dann Doppelpunkt, dann
Anführungszeichen – und der **erste Buchstabe des Werts** entscheidet:
`f` → Frage, `k`/`u` → keine Antwort, alles andere → weiter warten. Das fällt
nach etwa einem Dutzend Token statt nach sechzig. Diese Funktion ist
zeichenweise 1:1 zu portieren; sie hat eigene Tests.

Bricht der Strom nach dem frühen Signal ab, gilt das Signal
(`QuestionClassifier.parse`, Zeile 87).

### 6.3 Schutzmechanismen im Betrieb

Alle aus `../Sources/AlfredHelpCore/Pipeline/AssistantPipeline.swift`:

| Mechanismus | Wert | Zeile |
|---|---|---|
| Selbstbeantwortete Rhetorik über Äußerungsgrenzen (`weil`/`because`/`na weil`/`denn ` nach begonnener Antwort) | Fenster **4 s** | 223 |
| Fragment mit Fortsetzung verketten | Fenster **8 s** | 233 |
| Duplikaterkennung: Jaccard-Ähnlichkeit normalisierter Wortmengen | **≥ 0,72**, Fenster **120 s**, letzte **12** Fragen | 272–296 |
| Schnelle Folgefrage wird mit der laufenden zusammengeführt statt sie zu verwerfen | **< 5 s** | 444 |
| Klassifikator hängt (VRAM, Modell lädt): Heuristik antwortet trotzdem | nach **8 s**, ab Konfidenz **0,6** | 332 |
| Klassifikator fällt ganz aus (Modell fehlt) | antworten **und** einmal melden | 366 |
| Fehlermeldungen entprellen | höchstens alle **60 s** | 128 |

Grundsatz, der hinter allen steht und den die Portierung nicht aufweichen darf:
**Ein Infrastrukturfehler darf eine Frage verzögern, aber niemals stumm
verschlucken.**

Wortmengen-Fingerabdruck: kleinschreiben, an allem trennen, was weder Buchstabe
noch Ziffer ist, Wörter mit ≤ 1 Zeichen verwerfen, als Menge halten.

---

## 7. Ollama-Anbindung, Prompts und Antwortformat

### 7.1 Client

`../Sources/AlfredHelpCore/Ollama/OllamaClient.swift`. Auf Windows mit
`HttpClient` und `IAsyncEnumerable<StreamChunk>`.

* Basis **ausschließlich** `http://127.0.0.1:11434`. Es darf in der ganzen
  Anwendung keinen zweiten Netzwerkpfad für Gesprächsdaten geben.
* **Kein Proxy** (`HttpClientHandler.UseProxy = false`) – auf macOS ausdrücklich
  gesetzt, damit kein Unternehmens-Proxy den Verkehr sieht. Auf Windows umso
  wichtiger, weil dort systemweite Proxys der Normalfall sind.
* Zeitlimits: Anfrage **120 s**, Ressource **3600 s**, maximal **6** Verbindungen
  pro Host.
* Endpunkte: `GET /api/version`, `GET /api/tags`, `GET /api/ps`,
  `POST /api/chat` (NDJSON-Strom), `POST /api/pull` (NDJSON-Fortschritt).
* Aufwärmen: `POST /api/chat` mit **leerem** `messages`-Array und `keep_alive`
  lädt das Modell, ohne zu generieren.
* Aus dem Schlusspaket werden `prompt_eval_count`, `eval_count`,
  `prompt_eval_duration`, `eval_duration`, `load_duration`, `total_duration`
  gelesen (Nanosekunden → Millisekunden). Tokenrate =
  `eval_count / (eval_duration/1000)`.
* **Abbruch muss durchschlagen:** Wird der Task abgebrochen, muss die
  HTTP-Verbindung fallen, damit Ollama die Generierung stoppt. Nur so kann eine
  neue Frage eine laufende Antwort verdrängen. (`CancellationToken` an
  `SendAsync` **und** an das Lesen des Strombodys.)
* `think: false` wird **nur** an Modelle geschickt, die es kennen – sonst lehnt
  Ollama die ganze Anfrage ab. Erkennung über den Namen
  (`OllamaTypes.swift:163`): enthält `qwen3`, `gpt-oss`, `deepseek-r1` oder
  `magistral`.

### 7.2 Supervisor

`../Sources/AlfredHelpCore/Ollama/OllamaSupervisor.swift`. **Ollama startet die
Anwendung selbst; der Nutzer soll nie ein Terminal öffnen müssen.** Siehe
Abschnitt 1.1 – das ist Teil der Anforderung, nicht optional.

`ensureRunning` wird als **allererster Schritt beim Programmstart** gerufen,
noch vor Modellliste, Berechtigungen und Oberfläche
(`../Sources/AlfredHelpApp/AppModel.swift:108`), und blockiert den Start nicht:
die Anwendung erscheint sofort, der Dienst kommt im Hintergrund hoch.

Windows-Umsetzung:

1. Erreichbar? (`GET /api/version`) Dann fertig.
2. Sonst Ollama-Anwendung starten, falls vorhanden:
   `%LOCALAPPDATA%\Programs\Ollama\ollama app.exe` – **ohne Fenster**
   (`ProcessWindowStyle.Hidden`, `CreateNoWindow = true`) und ohne den
   Vordergrund zu stehlen; der Nutzer sitzt in einem Call.
3. Sonst `ollama.exe serve` als Kindprozess, ohne Fenster, Ausgabe verworfen.
   Suchpfade: `%LOCALAPPDATA%\Programs\Ollama\ollama.exe`,
   `%ProgramFiles%\Ollama\ollama.exe`, danach `where ollama`.
4. Danach alle **400 ms** neu prüfen, bis zu **30 s**.
5. Antwortet der Dienst, geht es ohne weiteres Zutun weiter mit: Modellliste
   holen → Modell wählen bzw. gespeichertes übernehmen → aufwärmen → zuhören.

Der so gestartete Dienst wird beim Beenden von AlfredHelp **nicht** wieder
gestoppt.

Fehlerfälle, jeweils mit der vorgesehenen Meldung:

* Nicht installiert ⇒ „*Ollama ist nicht installiert. Ohne Ollama gibt es keine
  lokalen Antworten.*"
* Installiert, startet aber nicht bzw. antwortet nicht binnen 30 s ⇒ „*Ollama
  konnte nicht gestartet werden.*"

### 7.3 Die Prompts

**Wörtlich zu übernehmen aus
`../Sources/AlfredHelpCore/Intelligence/Prompts.swift`.** Kein Umformulieren,
kein Eindeutschen, kein „Verbessern". Diese Strings sind exakt die, die der
Benchmark bewertet hat – jede Änderung entwertet die gemessenen Zahlen.

Betroffen sind:

* `translateSystem` / `translateUser(context:utterance:languageHint:)` (Zeile 11)
* `classifySystem` / `classifySchema` / `classifyUser(context:utterance:)` (Zeile 34)
* `answerSystem(language:conversationLanguage:profile:)` (Zeile 86) inklusive der
  drei Sprachregel-Varianten
* `summarySystem` / `summarySchema` / `summaryUser(previous:transcript:)` (Zeile 141)

Die JSON-Schemata werden als **flaches Objekt mit allen Feldern in `required`**
gebaut (`ResponseFormat.object`, `OllamaTypes.swift:94`) – das ist der Grund,
warum die kleinen Modelle sie zuverlässig füllen.

Aufrufparameter je Aufgabe:

| Aufgabe | Modell | temperature | top_p | num_predict | num_ctx | Format |
|---|---|---:|---:|---:|---:|---|
| Übersetzung | fastModel | 0,1 | – | 320 | `min(contextTokens, 4096)` | frei |
| Frageerkennung | fastModel | 0 | – | 220 | 4096 | Schema |
| Antwort | qualityModel | 0,35 | 0,9 | `maxAnswerTokens` (320) | `contextTokens` (8192) | frei |
| Zusammenfassung | fastModel | 0,1 | – | 600 | 8192 | Schema |

`keep_alive` überall **„30m"**.

> **Verworfene Optimierung, dokumentiert statt vergessen** (`AssistantPipeline.swift:118`):
> `num_ctx` passend zum Prompt zu verkleinern sah nach freiem VRAM aus. Gemessen
> am echten Antwortmodell blieb die Abdeckung bei 100 %, aber das erste Token kam
> 654 → 777 ms später und der Durchsatz fiel von 13,7 auf 12,4 Tok/s – für
> 0,4 GB. **Nicht wiederholen.**

### 7.4 Das zweiteilige Antwortformat

Jede Antwort besteht aus zwei Teilen, getrennt durch die Marke **`---MEHR---`**
(`Prompts.answerDetailMarker`). Teil 1: höchstens drei kurze Sätze, zusammen
unter 45 Wörtern, gesprochene Sprache in der ersten Person, keine Aufzählungen,
keine Sternchen. Teil 2: Hintergrund, Zahlen, Randfälle, mögliche Rückfragen.

`TextUtilities.splitAnswer` (`TextUtilities.swift:421`) teilt **streaming-sicher**:

* Erkannt werden zuerst die dekorierten Formen `**---MEHR---**`, `*---MEHR---*`,
  `__---MEHR---__`, dann die nackte Marke, dann `[[MEHR]]` und `TEIL 2` – in
  **dieser** Reihenfolge, damit die Dekoration nicht als Rest hängenbleibt.
* Solange noch keine Marke da ist: Jedes Suffix, das ein **Präfix der Marke**
  sein könnte, wird zurückgehalten. Sonst blitzt beim Streamen kurz `---ME` auf.
* `clean` entfernt zusätzlich Etiketten, die Modelle trotz Verbot setzen:
  eine erste Zeile, die (auch mit `#`, `*`, `_`, `–`, `:` verziert) mit
  „teil 1/2" oder „part 1/2" beginnt, und dieselben Etiketten inline.

Sechs Tests sichern das ab – sie sind mit zu portieren.

Gemessen (`Benchmarks/antwort_ab.py`, acht Fachfragen, gemma3:12b):
Abdeckung der Kernpunkte 95,8 % unverändert, Wartezeit erstes Wort 547 → 543 ms,
Vorlese-Teil 59,1 → **28,6 Wörter**, tatsächlich vorlesbar 25 % → **100 %**,
Langfassung vorhanden 0 % → **100 %**.

Zusätzlich wird `<think>…</think>` immer entfernt (`stripThinking`), und bei
Übersetzungen zusätzlich führende Etiketten („Übersetzung:", „Translation:",
„Deutsch:", „German:", „Antwort:", „Answer:", „Auf Deutsch:") sowie umschließende
Anführungszeichen (`"`, `„…"`, `»…«`, `'`) – `cleanModelText`, Zeile 26.

### 7.5 Gesprächsgedächtnis

`../Sources/AlfredHelpCore/Intelligence/ConversationMemory.swift`.

* Alle **14** Wortmeldungen (`summarizeEveryUtterances`) wird im Hintergrund
  zusammengefasst, wobei die letzten **12** (`verbatimTurns`) wörtlich erhalten
  bleiben und nie in die Zusammenfassung wandern.
* Ergebnis: `zusammenfassung` (3–6 Sätze), `kernpunkte` (max. **14**),
  `offene_punkte` (max. **10**). Beim Zusammenführen gilt die neue Liste, alte
  Einträge füllen nur auf, wenn die neue dünn ist.
* Immer nur **eine** Zusammenfassung gleichzeitig.
* Übersetzungskontext: letzte **4** Äußerungen, höchstens **400 Zeichen**.
* Antwortkontext: letzte `verbatimTurns` Wortmeldungen, Budget
  `max(600, contextTokens/3)` Token, von hinten nach vorn gefüllt.
* Token-Schätzung bewusst konservativ: `zeichen / 3,4`, mindestens 1.
* `extractJSON` (Zeile 188) holt das erste **balancierte** JSON-Objekt aus einer
  Modellantwort – zeichenweise, mit String- und Escape-Behandlung. Ebenfalls 1:1
  portieren, es hat eigene Tests.

---

## 8. Was auf Windows anders sein muss – und sonst nichts

| Bereich | macOS | Windows | Anmerkung |
|---|---|---|---|
| Systemton | ScreenCaptureKit | **WASAPI-Loopback** | keine Berechtigung nötig |
| Spracherkennung | `SpeechAnalyzer` | **Whisper.net** + eigene Segmentierung | Abschnitt 4 |
| Berechtigungen | TCC-Freigabe „Bildschirm- & Systemaudioaufnahme" | **entfällt** für Systemton; Mikrofon über Windows-Datenschutz | Onboarding-Schritt 1 wird zur Geräte- und Pegelprüfung |
| Code-Signatur | Freigabe an Prüfsumme gebunden | **entfällt** vollständig | der gesamte `verifiedCodeHash`-Mechanismus fällt weg |
| Fenster aus Bildschirmfreigabe | `NSWindow.sharingType = .none` | **`SetWindowDisplayAffinity(hwnd, WDA_EXCLUDEFROMCAPTURE)`** | Win10 2004+; für **jedes** Fenster, auch später erzeugte |
| Schwebendes Fenster ohne Fokus | `NSPanel`, `nonactivatingPanel` | WPF: `Topmost=true`, `ShowActivated=false`, `WS_EX_NOACTIVATE`, `ToolWindow` (nicht in Alt-Tab) | |
| Menüleiste | `MenuBarExtra` | **Tray-Symbol** (`NotifyIcon`) mit Kontextmenü gleichen Inhalts | |
| Globale Hotkeys | Carbon `RegisterEventHotKey` | **`RegisterHotKey`** | ⌥⌘ → **Strg+Alt**: `Strg+Alt+L`, `Strg+Alt+O`, `Strg+Alt+A` |
| Einstellungen | `UserDefaults`, JSON unter einem Schlüssel | **`%APPDATA%\AlfredHelp\settings.json`** | gleiche Feldnamen, gleiche Standardwerte |
| Protokolle | `~/Library/Application Support/AlfredHelp/Protokolle` | **`%APPDATA%\AlfredHelp\Protokolle`** | gleiches JSON-Schema, gleicher Dateiname `Gespräch_yyyy-MM-dd_HH-mm.json` |
| Diagnoseberichte | `…/AlfredHelp/selbsttest.txt` | `%APPDATA%\AlfredHelp\selbsttest.txt` | |
| Ollama starten | `open -a`/`ollama serve` | `ollama app.exe` / `ollama.exe serve` | Abschnitt 7.2 |
| Migration alter Einstellungen | `LegacyMigration` aus „Simultan" | **entfällt** | es gibt keine Windows-Vorgängerfassung |

**Alles andere bleibt gleich.** Insbesondere: alle deutschen Texte, alle
Schwellenwerte, alle Prompts, das Antwortformat, die Fenstermaße, die
Farbschwellen, die Modellliste, die Reihenfolge der Bedienelemente.

---

## 9. Oberfläche

### 9.1 Overlay-Fenster

`../Sources/AlfredHelpApp/OverlayWindowController.swift` und `Views/OverlayView.swift`.

* Standardgröße **860 × 460**, Mindestgröße **560 × 280** (darunter beschneidet
  das zweispaltige Layout).
* Startposition: **unten rechts** auf dem Hauptbildschirm, **24 px** Abstand zu
  beiden Rändern. Die zuletzt genutzte Position wird gespeichert und wieder
  hergestellt.
* Immer im Vordergrund, verschiebbar am Hintergrund, kein Minimieren/Maximieren,
  transparenter Hintergrund, abgerundete Ecken **14 px** (Karten **11 px**),
  dünner heller Rand (weiß, 8 % Deckkraft).
* Hintergrund: durchscheinendes Material **plus** eine deckende Fläche mit 80 %
  Deckkraft darunter – ein Live-Transkript muss über jedem Call-Fenster lesbar
  bleiben. Auf Windows: `AcrylicBrush`/Mica plus deckende Grundfläche.
* Deckkraft des ganzen Fensters einstellbar **0,5 … 1,0**.

Aufbau von oben nach unten: Kopfzeile, Trennlinie, zweispaltiger Bereich
(Transkript | Antworten, per Splitter verstellbar), optionale Download-Fortschritts­zeile,
optionales Warnband, Hinweiszeile.

**Kopfzeile** (in dieser Reihenfolge): Start/Stopp-Knopf (rot beim Laufen) ·
Pegelanzeige Systemton (Türkis) · Pegelanzeige Mikrofon (Violett) · Abstand ·
Wasserzeichen · Median-Latenz mit Blitzsymbol · Modellname mit Prozessorsymbol ·
Funkel-Knopf „Jetzt antworten" · Menü mit den drei Punkten.

Farbschwellen für die Latenzanzeige (`Theme.swift:15`):
**< 1200 ms grün · < 2500 ms gelb · sonst orange.**

Quellenfarben: Systemton **Türkis**, Mikrofon **Violett**.

### 9.2 Transkriptspalte

Je Zeile: farbiger Punkt (6 px) · Sprecheretikett (**„Gegenüber"** bzw. **„Ich"**)
· Uhrzeit · Ladeanzeige während der Übersetzung. Darunter die deutsche Fassung in
**14 pt**, darunter optional das Original in **11 pt** grau. Automatisches
Scrollen ans Ende. Höchstens **500** Zeilen im Speicher.

Leerzustand: Symbol Wellenform, „**Noch nichts gehört**", darunter je nach
Zustand „Sobald jemand spricht, erscheint hier die Transkription." oder „Auf
Start drücken, dann läuft alles mit – egal aus welcher App der Ton kommt."

### 9.3 Antwortspalte

Höchstens **40** Karten, neueste oben. Aufbau einer Karte
(`Views/AnswerPane.swift`):

1. Kopfzeile: Symbol (Handzeichen bei manueller Auslösung, sonst Fragezeichen-Blase)
   · die aufgelöste Frage in 12 pt halbfett · rechts die Latenz in ms, eingefärbt.
2. Solange nichts da ist: Ladeanzeige mit „**denkt nach …**".
3. Der Vorlese-Satz in **15 pt medium** – bewusst größer als alles andere auf der
   Karte, weil er im Gespräch abgelesen wird.
4. Aufklappbereich „**Ausführlich**" / „**Weniger**" mit Teil 2 in 12 pt grau.
5. Fußzeile: Knopf „Kopieren" (wird 1,5 s lang zu „Kopiert") · Tok/s ·
   rechts der Originalwortlaut einzeilig, in der Mitte gekürzt.

**Der Kopieren-Knopf nimmt ausdrücklich nur den Vorlese-Teil**, nicht den
Hintergrund (`AnswerPane.swift:99`).

Darüber, sobald vorhanden, die Karte „**Gesprächsgedächtnis**" – eingeklappt
zeigt sie nur „N offene Punkte", ausgeklappt Zusammenfassung, Kernpunkte, Offen.

Leerzustand: „**Keine Frage erkannt** – Stellt die Gegenseite eine Frage,
erscheint hier automatisch eine Antwort. Mit Strg+Alt+A jederzeit selbst
auslösen."

### 9.4 Tray-Menü

`../Sources/AlfredHelpApp/Views/MenuBarContent.swift`, gleiche Reihenfolge:

Mithören starten/stoppen (Strg+Alt+L) · Overlay ein-/ausblenden (Strg+Alt+O) ·
Jetzt antworten (Strg+Alt+A) — Trenner — Untermenü „Sprache der Gegenseite"
(`en-US, en-GB, de-DE, fr-FR, es-ES, it-IT, pt-BR, nl-NL`, aktuelle mit Haken) ·
Untermenü „Sprachmodell" (**nur installierte Modelle** – ein Menüeintrag darf nie
heimlich einen Gigabyte-Download auslösen; darunter „Weitere laden …") ·
Umschalter „Automatisch antworten" und „Ins Deutsche übersetzen" — Trenner —
Statuszeile · Antwortlatenz (Median) — Trenner — Gespräch zurücksetzen ·
Protokoll kopieren · Einstellungen … — Trenner — „AlfredHelp 1.0 · GitHub-FVulcan" ·
AlfredHelp beenden.

### 9.5 Einstellungen

Fenster **560 × 460**, fünf Reiter (`Views/SettingsView.swift`):

* **Audio** – Systemaudio mithören, Eigenes Mikrofon mithören, Sprache der
  Gegenseite, eigene Sprache, Stromsparmodus, „Erfassung neu starten".
* **Modelle** – Modellauswahl (Abschnitt 10), Dienststatus mit Ollama-Version,
  „Beim Programmstart sofort zuhören", aufklappbare Feineinstellungen
  (Kontextfenster 4 096 / 8 192 / 16 384; maximale Antwortlänge 120–800 in
  20er-Schritten).
* **Antworten** – Fragen automatisch beantworten, nur auf Fragen der Gegenseite
  reagieren, Antwortsprache (Deutsch / Gesprächssprache / Deutsch + Gesprächs­sprache),
  Auslöseschwelle als Schieberegler **0,1–0,8**, Zusammenfassen alle 6–40
  Wortmeldungen, wörtlicher Kontext 4–30 Wortmeldungen, Freitextfeld
  „Hintergrund".
* **Darstellung** – Vor Bildschirmfreigabe verbergen, Originaltext zeigen,
  Overlay beim Start einblenden, Deckkraft, Protokolle sichern + „Im Explorer
  zeigen", Tabelle der Tastenkürzel.
* **Datenschutz** – die Aufzählung aus `SettingsView.swift:275`, angepasst an
  Windows (WASAPI statt Core-Audio-Tap, Whisper statt Apple-Modelle, einmaliger
  Modell-Download ehrlich benannt).

Die Begleittexte unter den Schaltern sind Teil der Anwendung und werden
mitübernommen.

### 9.6 Einrichtung beim ersten Start

`Views/OnboardingView.swift`, Fenster **560 × 720**. Auf Windows bleiben zwei
Blöcke:

1. **Systemton prüfen** statt freigeben: Standard-Wiedergabegerät ermitteln,
   4 Sekunden mithören, Rahmen und Spitzenpegel melden. Zustandsanzeige wie im
   Original: „ungeprüft" (grau) · „erteilt und geprüft" (grün) · „geprüft ·
   Pegel 0,42" (grün) · „fehlt" (rot). Knopf „Erneut prüfen", währenddessen
   „höre 4 Sekunden mit …".
   Ausschlaggebend ist, **dass überhaupt Rahmen ankommen** – nicht, ob gerade
   jemand spricht. Wer in einem stillen Moment prüft, darf nicht vor einem
   gesperrten „Fertig" sitzen (`AppModel.verifySystemAudio`, Zeile 365).
2. **Mikrofon (optional)** mit Verweis auf die Windows-Datenschutz­einstellungen.
3. Darunter die Modellauswahl. „Fertig" ist aktiv, sobald Ton geprüft **und** ein
   Antwortmodell gewählt ist.

Das Einrichtungsfenster ist ebenfalls aus der Bildschirmfreigabe ausgeblendet.

### 9.7 Meldungen

Höchstens **6** gleichzeitig, jüngste unten im Fenster. Probleme verschwinden
nach **12 s**, Hinweise nach **6 s** (`AppModel.push`, Zeile 544). Probleme
orange mit Warndreieck, Hinweise grau mit Info-Symbol.

---

## 10. Modellauswahl

`../Sources/AlfredHelpCore/Ollama/ModelCatalog.swift`. **Der Nutzer wählt genau
ein Modell** – das Antwortmodell. Das kleine Hilfsmodell für Übersetzung und
Frageerkennung leitet die Anwendung selbst ab: das bestbewertete kleine Modell,
das installiert **und kleiner als das gewählte** ist; sonst macht das gewählte
Modell beides.

Katalog mit gemessenen Werten (Abdeckung geforderter Kernpunkte in acht
Fachfragen, Durchsatz in Token pro Sekunde):

| Modell | GB | Abdeckung | Tok/s | Kurzbeschreibung |
|---|---:|---:|---:|---|
| gemma3:12b | 8,1 | 100 % | 14 | Beste Antworten im Test, sehr gutes Deutsch. Empfohlen. |
| qwen3:14b | 9,3 | 96 % | 9 | Fast gleichwertig, etwas langsamer beim Schreiben. |
| phi4:14b | 9,1 | 96 % | 8 | Stark bei technischen Themen, langsamste Ausgabe im Test. |
| gemma3:4b | 3,3 | 94 % | 24 | Deutlich schneller, sechs Punkte weniger Abdeckung. |
| aya-expanse:8b | 5,1 | 94 % | 14 | Mehrsprachig, kompakt. |
| qwen3:8b | 5,2 | 92 % | 14 | Guter Kompromiss bei knappem Speicher. |
| llama3.2:3b | 2,0 | 88 % | 32 | Am schnellsten, spürbar oberflächlichere Antworten. |
| mistral-nemo:12b | 7,1 | 75 % | 11 | Flüssiges Deutsch, aber lückenhafte Fachantworten. |

Sterne werden aus den Messwerten abgeleitet, nicht vergeben:
Qualität ab 95 % fünf, ab 90 % vier, ab 85 % drei, ab 75 % zwei, sonst eins.
Tempo ab 28 Tok/s fünf, ab 17 vier, ab 12 drei, ab 8 zwei, sonst eins.

Rangfolge Hilfsmodell: `gemma3:4b` (chrF2 70,7) › `qwen3:8b` › `aya-expanse:8b` ›
`llama3.2:3b` › `mistral-nemo:12b`. Bevorzugtes Hilfsmodell: **gemma3:4b, 3,3 GB.**

**Fest ausgeschlossen** (`unsuitableExact` + Namensmuster):
`qwen3:4b` (denkt laut, `think:false` wirkungslos, chrF2 18,5 bei 13,6 s/Satz),
`gpt-oss:20b` und `gpt-oss:120b` (rund 900 Zeichen Analyse vor jeder Antwort),
sowie alles mit `coder`, `embed`, `code-`, `starcoder`, `deepseek-r1` im Namen.
Parametergrenze für die automatische Auswahl: **20,5 Mrd.**

Die Auswahlliste zeigt **nur installierte** Modelle als wählbar; nicht
installierte liegen in einem eingeklappten Bereich „Weitere Modelle herunterladen
(N)" und sind klar als Download mit Größenangabe gekennzeichnet.

Fehlt das kleine Hilfsmodell, erscheint das Angebot „**Schneller mit einem
kleinen Helfer**" mit den gemessenen Werten (Frageerkennung 375 statt 881 ms, ein
Erkennungsfehler weniger) – **es wird angeboten, nie ungefragt geladen.**

> **Wichtig für die Redlichkeit der Portierung:** Die Prozent- und Tok/s-Werte
> stammen aus Messungen auf einem M5 mit 24 GB unter macOS. Die
> **Abdeckungswerte sind plattformunabhängig** (gleiche Modelle, gleiche Prompts)
> und dürfen übernommen werden. Die **Tok/s-Werte sind es nicht.** Sie sind auf
> Windows-Hardware mit `../Benchmarks/latency.py` neu zu messen; die Skripte sind
> reines Python gegen Ollamas HTTP-Schnittstelle und laufen unverändert. Bis zur
> Neumessung dürfen die alten Werte stehen bleiben, aber nicht als
> Windows-Messung ausgegeben werden.

---

## 11. Einstellungen, Persistenz, Paketierung

### 11.1 `AppSettings`

`../Sources/AlfredHelpCore/Settings/AppSettings.swift`. Feldnamen und
Standardwerte unverändert übernehmen:

| Feld | Standard |
|---|---|
| `captureSystemAudio` | true |
| `captureMicrophone` | true |
| `powerSaving` | true |
| `systemAudioLocale` | `en-US` |
| `microphoneLocale` | `de-DE` |
| `fastModel` / `qualityModel` | leer (wird ermittelt) |
| `autoStartSession` | true |
| `keepAlive` | `30m` |
| `contextTokens` | 8192 |
| `maxAnswerTokens` | 320 |
| `translationEnabled` | true |
| `autoAnswerEnabled` | true |
| `answerLanguage` | `german` |
| `answerOnlySystemAudio` | true |
| `questionHeuristicThreshold` | 0,3 |
| `questionCertaintyShortcut` | 0,95 |
| `summarizeEveryUtterances` | 14 |
| `verbatimTurns` | 12 |
| `userProfile` | leer |
| `overlayHiddenFromScreenSharing` | true |
| `overlayOpacity` | 1,0 |
| `showOriginalText` | true |
| `overlayFontSize` | 14 |
| `storeTranscripts` | true |
| `launchOverlayOnStart` | true |

Entfallen auf Windows: `systemAudioBackend`, `systemAudioVerified`,
`verifiedCodeHash` (an die macOS-Signatur gebunden).

**Das Wichtigste an dieser Klasse ist ihr Decoder** (`init(from:)`, Zeile 90):
Jedes Feld wird **einzeln und optional** gelesen, fehlende bekommen ihren
Standardwert. Grund, wörtlich aus dem Quellcode:

> Das synthetische Decoding scheitert komplett, sobald der gespeicherten Fassung
> auch nur ein Feld fehlt – und ein Update, das ein Feld ergänzt, macht damit
> stillschweigend **alle** Einstellungen des Nutzers zunichte. Genau das ist in
> der Entwicklung zweimal passiert.

Auf Windows heißt das: `JsonSerializerOptions` so konfigurieren und/oder je Feld
selbst lesen, dass **eine unbekannte, fehlende oder kaputte Eigenschaft niemals
die ganze Datei verwirft**. Dafür gibt es vier eigene Tests
(`SettingsMigrationTests`), die mitzuportieren sind.

### 11.2 Protokollarchiv

`../Sources/AlfredHelpCore/Support/SessionArchive.swift`. Beim Stoppen (nicht beim
Neustart der Erfassung!) wird – sofern aktiviert – geschrieben:
`%APPDATA%\AlfredHelp\Protokolle\Gespräch_yyyy-MM-dd_HH-mm.json` mit den Feldern
`erstelltMit` (Wasserzeichen), `startedAt`, `endedAt`, `sourceLanguage`,
`entries[{speaker, original, german, time}]`, `summary`, `keyPoints`,
`openPoints`. Datumsformat ISO 8601, hübsch formatiert, Schrägstriche nicht
escapt.

Das Menü „Protokoll kopieren" erzeugt Markdown mit Kopfzeile
„# Gesprächsprotokoll", Wasserzeichen, Zeitstempel je Zeile, Abschnitt
„## Antwortvorschläge" und Fußzeile „_Erstellt mit AlfredHelp 1.0 ·
GitHub-FVulcan – vollständig lokal._" (`AppModel.transcriptMarkdown`, Zeile 432).

### 11.3 Branding

Aus `../Sources/AlfredHelpCore/Support/Branding.swift` – an genau einer Stelle
definiert und überall referenziert:

* Anwendungsname **AlfredHelp**
* Bezeichner **`io.github.fvulcan.alfredhelp`** (Windows: als
  `AppUserModelID` verwenden)
* Wasserzeichen **`GitHub-FVulcan`** – dezent im Overlay, im
  Einrichtungsfenster, in den Einstellungen und in jedem exportierten Protokoll
* Version **1.0**
* Copyright-Zeile: „AlfredHelp · GitHub-FVulcan · Läuft vollständig lokal. Keine
  Gesprächsdaten verlassen diesen Mac." → „… verlassen diesen PC."

### 11.4 Bau und Auslieferung

Ziel ist – wie beim Windows-Werkzeug des Nutzers üblich – **eine einzige
selbstenthaltene EXE**:

```powershell
dotnet publish src/AlfredHelp.App -c Release -r win-x64 --self-contained true `
  -p:PublishSingleFile=true -p:IncludeNativeLibrariesForSelfExtract=true
```

Die nativen whisper.cpp-Bibliotheken müssen mit eingebettet werden. Ein
`build.ps1` im Wurzelverzeichnis kapselt das, analog zu `../build.sh`, und legt
das Ergebnis samt Kurzanleitung in `dist/` ab.

**Gebaut und getestet wird auf Windows.** Von macOS aus lässt sich diese
Portierung weder kompilieren noch sinnvoll prüfen; Audio-Loopback, Fenster­ausschluss
aus der Bildschirmfreigabe und globale Hotkeys sind sämtlich nur
dort verifizierbar.

---

## 12. Abnahme: woran sich die Portierung messen lassen muss

### 12.1 Testsuite (portieren, nicht neu erfinden)

`../Tests/AlfredHelpCoreTests/` enthält 28 Tests. Sie sind unverändert nach xUnit
zu übertragen:

| Datei | Was sie sichert |
|---|---|
| `TextTests.swift` | Satzzerlegung, Assembler-Verhalten, `splitAnswer` beim Streamen, Gedächtnis-Budgets |
| `OllamaTests.swift` | Parametergrößen, Optionen-Serialisierung, Schema-Erzeugung, Tokenrate, Modellauswahl, Ausschlussliste, Einstellungs-Rundreise |
| `PipelineTests.swift` | JSON-Extraktion, frühe Klassifikator-Entscheidung, Duplikaterkennung, längeres Warten bei halben Sätzen |
| `QuestionBenchmarkTests.swift` | **Konfusionsmatrix über `../Benchmarks/frageerkennung.json`** |
| `AnswerFormatBenchmarkTests.swift` | jedes wählbare Modell liefert vorlesbaren Kurzteil und Langfassung |
| `OutputVolumeTests.swift` | Stumm-Erkennung inklusive der Grenzfälle „leise, aber hörbar" und „kein Regler vorhanden" |

### 12.2 Zielwerte

| Größe | Zielwert | Messung |
|---|---|---|
| Frageerkennung Precision / Recall (Heuristik + Modell) | **1,000 / 1,000** | `../Benchmarks/frage_benchmark.sh` (Python, läuft auf Windows) |
| False Positives / Negatives | **0 / 0** | dito |
| Fragmente korrekt zurückgehalten | **10/10** | dito |
| Satzende → finaler Text | **< 900 ms** | `--recognition-latency` mit einer WAV-Datei |
| Satzende → erstes Antwortwort (Median) | **< 1 200 ms** (grüner Bereich) | Anzeige im Overlay über 20 Antworten |
| Abdeckung der Kernpunkte | **≥ 95 %** | `../Benchmarks/antwort_ab.py` |
| Vorlese-Teil tatsächlich vorlesbar | **100 %** | dito |
| Overlay in Bildschirmfreigabe sichtbar? | **nein** | Teams/Zoom-Freigabe **und** `Win+Shift+S` gegenprüfen |

Die Benchmark-Skripte in `../Benchmarks/` (`benchmark.py`, `latency.py`,
`ctx_ab.py`, `antwort_ab.py`, `frage_benchmark.sh`, `testset.py`) sprechen
ausschließlich Ollamas HTTP-Schnittstelle an und laufen unter Windows
unverändert – `frage_benchmark.sh` braucht Git Bash oder eine PowerShell-Fassung.

### 12.3 Diagnosebefehle

Die CLI-Schalter aus `../Sources/AlfredHelpApp/main.swift` sind mit gleicher
Bedeutung anzubieten (eine WPF-Anwendung braucht dafür `AttachConsole`):

| Schalter | Zweck |
|---|---|
| `--selftest` | Ollama, Antwortmodell mit echtem Aufruf, Spracherkennung, Systemton |
| `--transcribe-test [s] [sprache]` | volle Kette Systemton → PCM → Erkennung → Text, Bericht in `%APPDATA%\AlfredHelp\` |
| `--recognition-latency <wav> [sprache]` | Datei in Echtzeit durch den Erkenner, misst Satzende → finaler Text |
| `--audio-devices` | alle Audiogeräte mit Laufzustand, Standardausgabe markiert |
| `--audio-watch [s]` | Pegelverlauf, halbsekündlich |
| `--capture-probe` | Erfassung als echter GUI-Prozess, Rohpuffer-Ausgabe |

Der Selbsttest gibt `0` bei Erfolg zurück, sonst die Zahl der Beanstandungen,
und schreibt zusätzlich einen Bericht auf die Platte.

---

## 13. Nicht verhandelbare Grundsätze

1. **Vollständig lokal.** Gesprächsdaten gehen ausschließlich an `127.0.0.1`.
   Es darf keinen zweiten Netzwerkpfad geben. Der einzige ausgehende Verkehr
   überhaupt sind die einmaligen Modell-Downloads (Ollama, Whisper), und die sind
   dem Nutzer gegenüber zu benennen.
2. **Kein Ton auf die Festplatte.** Audio existiert nur im Arbeitsspeicher.
3. **Die Anwendung fragt den Nutzer genau eine Sache: welches Modell.** Alles
   andere erledigt sie selbst.
4. **Ein Start genügt.** Der Nutzer startet AlfredHelp – die Anwendung startet
   Ollama, lädt und wärmt das Modell, blendet das Overlay ein und beginnt zu
   hören. Kein Terminal, kein vorher gestarteter Dienst, kein Klick auf „Start"
   (Abschnitt 1.1).
5. **Ein Fehler darf verzögern, nie verschlucken.** Fällt der Klassifikator aus,
   antwortet die Heuristik. Fällt die Übersetzung aus, steht das Original da.
6. **Kein Messwert ohne Messung.** Sterne, Prozente und Millisekunden in der
   Oberfläche kommen aus den Benchmark-Skripten. Wo noch nicht gemessen wurde,
   steht kein geschätzter Wert.
7. **Das Overlay bleibt aus der Bildschirmfreigabe heraus** – und zwar
   **jedes** Fenster der Anwendung, auch Einstellungen und Einrichtung, auch
   später erzeugte. Auf macOS erzwingt das ein Beobachter auf jedem
   AppKit-Durchlauf (`WindowPrivacy.swift`); auf Windows braucht jedes neu
   erzeugte `HWND` denselben Aufruf.
8. **Zuerst prüfen, was da ist.** Die deutsche Oberfläche, die Prompts, die
   Schwellenwerte und die Wortlisten liegen fertig im Nachbarordner. Sie sind
   das Ergebnis mehrerer Messrunden – sie werden übernommen, nicht neu erdacht.

---

## 14. Vorgeschlagene Reihenfolge der Arbeit

1. **Gerüst:** Projektmappe, Core-Bibliothek, leere WPF-Anwendung, Tray-Symbol,
   `build.ps1` mit Einzeldatei-Ausgabe.
2. **Ollama-Schicht** (Client, Supervisor, Katalog, Typen) – vollständig ohne UI
   testbar, plus deren Tests. Erster Meilenstein: `--selftest` meldet Ollama,
   Modelle und einen echten Antworttest.
3. **Intelligenzschicht** (Prompts, `TextUtilities` mit allen Wortlisten,
   `QuestionClassifier`, `ConversationMemory`) plus **alle** Tests. Zweiter
   Meilenstein: `frage_benchmark.sh` erreicht die Zielwerte aus 12.2.
4. **Audio** (WASAPI-Loopback, Mikrofon, Pegel, Ausgabelautstärke) plus
   `--audio-devices` und `--audio-watch`. Dritter Meilenstein: echtes PCM mit
   messbarem Pegel.
5. **Spracherkennung** (Whisper.net, Stille-Gate, Segmentierung, erzwungene
   Finalisierung) plus `--transcribe-test` und `--recognition-latency`. Vierter
   Meilenstein: Satzende → finaler Text unter 900 ms.
6. **Pipeline und Sitzungssteuerung** – erst hier greift alles ineinander.
7. **Oberfläche:** Overlay, Antwortkarten, Transkript, Tray-Menü, Einstellungen,
   Einrichtung. Zuletzt der Fensterausschluss aus der Bildschirmfreigabe und die
   Hotkeys.
8. **Gegenmessen** nach Abschnitt 12, Werte in eine `Messwerte.md` schreiben –
   wie `../dist/Messwerte.md` auf macOS.

Die Schritte 2 und 3 sind reine Portierungsarbeit an plattformunabhängigem Code
und tragen den größten Teil des Verhaltens. Schritt 5 ist der einzige, der
wirklich neu entworfen werden muss.

---

<sub>AlfredHelp · GitHub-FVulcan · Vorlage erstellt aus dem macOS-Quellstand vom 2026-08-10</sub>

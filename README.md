# Dictate – Diktier-App für das iPhone

Diktier-App mit Spracherkennung **direkt auf dem iPhone** (Apple-Spracherkennung, SpeechAnalyzer). Der Text kann bearbeitet, per E-Mail versendet, in eine Nextcloud
hochgeladen oder geteilt werden.

## Aufbau der Oberfläche

- **Oben:** Symbolleiste – Akte, Datei transkribieren, E-Mail, Nextcloud, Teilen, Kopieren, Löschen, Einstellungen
- **Mitte:** Textfeld; neuer Text wird an der Cursorposition eingefügt
- **Unten:** Aufnahmeknopf, Aufnahmedauer, Pegelanzeige, Status

**Fortlaufende Erkennung:** Der Text erscheint schon während des Diktats; Apple erkennt Satzgrenzen selbst.
Abschaltbar in den Einstellungen – dann wird der Text nach dem Beenden der Aufnahme in einem Durchgang erkannt. „Erstens“, „zweitens“ … am Zeilenanfang werden zu „1.“, „2.“ …

**Buchstabieren und Zeichen:** „Leerzeichen“/„Leertaste“, „Schrägstrich“ und „Bindestrich“ funktionieren immer.
Für Aktenzeichen und Namen: „Buchstabieren“ … „Ende Buchstabieren“. Dazwischen wird alles ohne Leerzeichen
zusammengesetzt; Zahlwörter werden zu Ziffern, die Buchstabiertafel (Anton, Berta … und DIN 5009: Aachen, Berlin …)
zu Buchstaben, „klein“ schreibt den nächsten Buchstaben klein. Beispiel: „Buchstabieren vier Leerzeichen Konrad
Leerzeichen eins zwei drei vier Schrägstrich zwei fünf Ende Buchstabieren“ → „4 K 1234/25“.

**Dateien transkribieren:** In einer anderen App (Dateien, Sprachmemos, Mail, WhatsApp …) eine Datei teilen und
„Dictate“ wählen – oder in Dictate oben auf das Symbol mit dem Dokument tippen („Datei auswählen“, „Foto oder Video“ oder „Kamera verwenden“).
Audio und Video werden mit der Spracherkennung umgewandelt (Diktierbefehle gelten wie beim Diktat), Bilder und PDFs
mit der Texterkennung (gescannte PDF-Seiten werden automatisch erkannt). Ist schon Text vorhanden,
fragt die App nach: **Text ersetzen** oder **Text anfügen** (nach einer Leerzeile darunter). Alles läuft auf dem iPhone, ohne Internet. Lange Aufnahmen
brauchen einige Minuten – die App dabei geöffnet lassen.

Die Aufnahme läuft auch bei gesperrtem Bildschirm weiter. Bei abgeschalteter fortlaufender Erkennung bleibt die Aufnahme gespeichert,
bis sie erfolgreich in Text umgewandelt wurde.

## App bauen

Bei jeder Änderung auf `main` baut GitHub Actions die App automatisch auf einem Mac in der Cloud
(Workflow „App bauen“). Ergebnis ist eine unsignierte Datei `Dictate.ipa`.

**Herunterladen:** Repository → **Actions** → oberster grüner Lauf „App bauen“ → unten unter
**Artifacts** auf **Dictate-ipa** klicken. Es wird eine ZIP-Datei geladen, darin liegt `Dictate.ipa`.

## Installation mit Sideloadly (kostenlose Apple-ID)

Einmalig auf dem Windows-PC:

1. **iTunes** von apple.com installieren (nicht aus dem Microsoft Store).
2. **Sideloadly** von sideloadly.io installieren.

Installation:

1. iPhone per USB anschließen und am iPhone „Diesem Computer vertrauen“ bestätigen.
2. Sideloadly starten, `Dictate.ipa` in das Fenster ziehen.
3. Apple-ID eintragen und **Start** klicken, dann das Passwort eingeben.
4. Auf dem iPhone: **Einstellungen → Allgemein → VPN und Geräteverwaltung** → Apple-ID antippen → **Vertrauen**.
5. Falls verlangt: **Einstellungen → Datenschutz & Sicherheit → Entwicklermodus** einschalten und das iPhone neu starten.

Einschränkungen einer kostenlosen Apple-ID:

- Die App läuft **7 Tage**. Danach mit Sideloadly erneut installieren (App vorher **nicht** löschen, sonst gehen Text und Einstellungen verloren).
- Höchstens 3 so installierte Apps gleichzeitig.

Für den dauerhaften Einsatz in der Kanzlei: Apple Developer Program (99 €/Jahr) und Verteilung über TestFlight.

## Spracherkennung

Die App nutzt ausschließlich die Apple-Spracherkennung (SpeechAnalyzer, ab iOS 26) – vollständig auf dem iPhone,
ohne eigenen Modell-Download. Fachbegriffe aus den Einstellungen werden als Zusatzvokabular übergeben.

## Projektstruktur

- `project.yml` – Projektbeschreibung für XcodeGen (das Xcode-Projekt wird beim Bauen erzeugt)
- `Sources/` – Swift-Quellcode (SwiftUI)
- `.github/workflows/build.yml` – automatischer Build

## Verteilung über TestFlight

Der Workflow **„TestFlight hochladen“** wird nur von Hand gestartet (Actions → TestFlight hochladen → Run workflow).
Er baut die App, signiert sie über den App-Store-Connect-API-Schlüssel und lädt sie zu App Store Connect hoch.
Die Build-Nummer ist die Laufnummer des Workflows.

Benötigte Secrets (Settings → Secrets and variables → Actions):
`APPLE_TEAM_ID`, `ASC_KEY_ID`, `ASC_ISSUER_ID`, `ASC_KEY_P8` (Inhalt der .p8-Datei).

Bundle-ID in App Store Connect: `com.gibbsganich.dictate`, Name auf dem Home-Bildschirm: „Dictate“.

Datenschutzerklärung: [DATENSCHUTZ.md](DATENSCHUTZ.md) – als Adresse in App Store Connect eintragen:
https://github.com/Gibbsganich/dictate-ios/blob/main/DATENSCHUTZ.md

TestFlight-Builds laufen nach 90 Tagen ab: spätestens alle zwei bis drei Monate den Workflow erneut starten.

## Versionen

Die Versionsnummer steht in `project.yml` (`MARKETING_VERSION`) und wird bei jeder Änderung hochgezählt:
neue Funktionen erhöhen die mittlere Stelle (1.1.0 → 1.2.0), kleine Korrekturen die letzte (1.2.0 → 1.2.1).
Anzeige in der App: Einstellungen → Version.

| Version | Änderungen |
|---|---|
| 1.9.0 | Text mit der Kamera erfassen („Kamera verwenden“); erkannter Text kann den bisherigen ersetzen oder angefügt werden |
| 1.8.0 | Dateien transkribieren: Audio, Video, Bilder und PDF über „Teilen“ oder das neue Menü in der Symbolleiste; ersetzt den bisherigen Text (mit Rückfrage) |
| 1.7.0 | Gemeinsame, persönliche Aktenliste über iCloud (mit MeetingNote und künftigen Apps) |
| 1.6.2 | Gebaut mit Xcode 27 / iOS-27-SDK (GitHub-Runner „xcode-27“) |
| 1.6.1 | Einstellungen: Beispiel-Link unter „Cloud“ nicht mehr doppelt; „In der Cloud gespeichert“ statt „Nextcloud“ |
| 1.6.0 | Whisper entfernt – nur noch Apple-Spracherkennung; Einstellungen: „Zusatzvokabular“, Abschnitt „Cloud“ mit kopierbarem Beispiel-Link, Copyright |
| 1.5.0 | TestFlight-Verteilung, Datenschutz-Manifest und Datenschutzerklärung; App-Name „Dictate“ |
| 1.4.1 | E-Mail-Betreff: Akte vor „Diktat“ |
| 1.4.0 | Aktenauswahl wie in der Notizen-App, Akte im Dateinamen |
| 1.3.1 | Papierkorb setzt Aufnahmedauer und Status zurück |
| 1.3.0 | Buchstabiermodus, Leerzeichen/Leertaste, Schrägstrich, Bindestrich |
| 1.2.0 | Apple-Live-Erkennung, Schalter für fortlaufende Erkennung, Fachbegriffe |
| 1.1.0 | Fortlaufende Erkennung nach Sprechpausen, neuer Aufnahmebereich, Aufzählungen |
| 1.0.x | erster Stand (Aufnahme, Apple-Erkennung und Whisper, E-Mail, Nextcloud, Teilen) |

## Gemeinsame Aktenliste (iCloud)

Die zuletzt verwendeten Akten werden über iCloud mit den anderen eigenen Apps (MeetingNote, Dictate) und allen Geräten
mit derselben Apple-ID abgeglichen. Technik: iCloud-Schlüssel-Wert-Speicher mit der gemeinsamen Kennung
`<Team-ID>.com.gibbsganich.dictate` (Datei `App.entitlements`, Code in `Sources/CaseFileCloud.swift` – in allen Apps identisch).
Funktioniert nur in Builds über TestFlight/App Store; in per Sideloadly installierten Builds bleibt die Liste lokal.
Voraussetzung: Bei jeder App-ID ist unter developer.apple.com → Identifiers die Funktion **iCloud** aktiviert.

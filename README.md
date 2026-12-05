# Diktat – iPhone-App

Diktier-App mit Spracherkennung **direkt auf dem iPhone**: Apple-Spracherkennung (SpeechAnalyzer) oder
Whisper Large v3 Turbo (WhisperKit). Der Text kann bearbeitet, per E-Mail versendet, in eine Nextcloud
hochgeladen oder geteilt werden.

## Aufbau der Oberfläche

- **Oben:** Symbolleiste – E-Mail, Nextcloud, Teilen, Kopieren, Löschen, Einstellungen
- **Mitte:** Textfeld; neuer Text wird an der Cursorposition eingefügt
- **Unten:** Aufnahmeknopf, Aufnahmedauer, Pegelanzeige, Status

**Fortlaufende Erkennung:** Während der Aufnahme wird nach jeder Sprechpause (einstellbar, Standard 0,8 s)
der bisherige Abschnitt erkannt und sofort eingefügt. „Erstens“, „zweitens“ … am Zeilenanfang werden zu „1.“, „2.“ …

**Buchstabieren und Zeichen:** „Leerzeichen“/„Leertaste“, „Schrägstrich“ und „Bindestrich“ funktionieren immer.
Für Aktenzeichen und Namen: „Buchstabieren“ … „Ende Buchstabieren“. Dazwischen wird alles ohne Leerzeichen
zusammengesetzt; Zahlwörter werden zu Ziffern, die Buchstabiertafel (Anton, Berta … und DIN 5009: Aachen, Berlin …)
zu Buchstaben, „klein“ schreibt den nächsten Buchstaben klein. Beispiel: „Buchstabieren vier Leerzeichen Konrad
Leerzeichen eins zwei drei vier Schrägstrich zwei fünf Ende Buchstabieren“ → „4 K 1234/25“.

Die Aufnahme läuft auch bei gesperrtem Bildschirm weiter. Jeder Sprachabschnitt bleibt gespeichert,
bis er erfolgreich in Text umgewandelt wurde.

## App bauen

Bei jeder Änderung auf `main` baut GitHub Actions die App automatisch auf einem Mac in der Cloud
(Workflow „App bauen“). Ergebnis ist eine unsignierte Datei `Diktat.ipa`.

**Herunterladen:** Repository → **Actions** → oberster grüner Lauf „App bauen“ → unten unter
**Artifacts** auf **Diktat-ipa** klicken. Es wird eine ZIP-Datei geladen, darin liegt `Diktat.ipa`.

## Installation mit Sideloadly (kostenlose Apple-ID)

Einmalig auf dem Windows-PC:

1. **iTunes** von apple.com installieren (nicht aus dem Microsoft Store).
2. **Sideloadly** von sideloadly.io installieren.

Installation:

1. iPhone per USB anschließen und am iPhone „Diesem Computer vertrauen“ bestätigen.
2. Sideloadly starten, `Diktat.ipa` in das Fenster ziehen.
3. Apple-ID eintragen und **Start** klicken, dann das Passwort eingeben.
4. Auf dem iPhone: **Einstellungen → Allgemein → VPN und Geräteverwaltung** → Apple-ID antippen → **Vertrauen**.
5. Falls verlangt: **Einstellungen → Datenschutz & Sicherheit → Entwicklermodus** einschalten und das iPhone neu starten.

Einschränkungen einer kostenlosen Apple-ID:

- Die App läuft **7 Tage**. Danach mit Sideloadly erneut installieren (App vorher **nicht** löschen, sonst gehen Text und Einstellungen verloren).
- Höchstens 3 so installierte Apps gleichzeitig.

Für den dauerhaften Einsatz in der Kanzlei: Apple Developer Program (99 €/Jahr) und Verteilung über TestFlight.

## Spracherkennung

| Verfahren | Vorteile | Hinweise |
|---|---|---|
| Apple-Spracherkennung | sehr schnell, kein eigener Download | Sprachmodell lädt iOS beim ersten Diktat selbst |
| Whisper Large v3 Turbo | höchste Genauigkeit | ca. 630 MB Download, erste Vorbereitung dauert einige Minuten |

## Projektstruktur

- `project.yml` – Projektbeschreibung für XcodeGen (das Xcode-Projekt wird beim Bauen erzeugt)
- `Sources/` – Swift-Quellcode (SwiftUI)
- `.github/workflows/build.yml` – automatischer Build

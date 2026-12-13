# Datenschutzerklärung für die App „Dictate“

Stand: 13. Dezember 2026

## 1. Verantwortlicher

Dr. Bernd Schieferdecker  
c/o Dolde Mayen & Partner Rechtsanwälte  
Heilbronner Straße 41  
70191 Stuttgart  
E-Mail: bs69@outlook.com

## 2. Grundsatz

Dictate ist eine Diktier-App für das iPhone. Gesprochene Diktate werden auf dem Gerät in Text umgewandelt.
Die App ist so gebaut, dass der Anbieter **keine personenbezogenen Daten** der Nutzer erhält:

- Es gibt keine Server des Anbieters, kein Benutzerkonto und keine Registrierung.
- Die App enthält keine Analyse- oder Statistikwerkzeuge, kein Tracking und keine Werbung.
- Die Spracherkennung erfolgt vollständig auf dem Gerät. Sprachaufnahmen werden nicht an den Anbieter oder an
  Dritte übertragen.

Daten verlassen das Gerät nur, wenn der Nutzer dies selbst auslöst (E-Mail, Nextcloud-Upload, Teilen, Download des
Whisper-Modells), und gehen dann ausschließlich an die in Abschnitt 5 genannten Empfänger.

## 3. Mikrofon und Sprachaufnahmen

Die App greift nur während einer vom Nutzer gestarteten Aufnahme auf das Mikrofon zu. Die Aufnahme wird in Abschnitte
zerlegt, die bis zur erfolgreichen Umwandlung in Text im Speicherbereich der App auf dem iPhone zwischengespeichert
werden. Nach der Umwandlung werden sie gelöscht. Abschnitte, deren Umwandlung nicht abgeschlossen werden konnte (z. B.
nach einem Absturz), bleiben gespeichert, bis der Nutzer sie erneut umwandeln lässt oder verwirft.

## 4. Spracherkennung auf dem Gerät

**Apple-Spracherkennung:** Die App nutzt die in iOS eingebaute Spracherkennung von Apple (SpeechAnalyzer), die
vollständig auf dem Gerät arbeitet. Das dafür nötige Sprachmodell lädt iOS bei Bedarf selbst von Apple herunter; diesen
Vorgang verwaltet Apple in eigener Verantwortung.

**Whisper:** Alternativ kann der Nutzer das Spracherkennungsmodell Whisper verwenden. Es wird mit der quelloffenen
Programmbibliothek WhisperKit (Argmax, Inc.) vollständig auf dem Gerät ausgeführt. WhisperKit überträgt keine Audio-,
Text- oder Nutzungsdaten.

**Fachbegriffe und Diktierbefehle**, die der Nutzer in den Einstellungen hinterlegt, werden nur auf dem Gerät für die
Erkennung verwendet.

## 5. Funktionen, bei denen Daten das Gerät verlassen

**Download des Whisper-Modells:** Wählt der Nutzer Whisper, lädt die App einmalig das Modell (ca. 630 MB) und die
zugehörigen Textbausteine von der Plattform Hugging Face herunter (Hugging Face, Inc., 20 Jay Street, Suite 620,
Brooklyn, New York 11201, USA). Dabei erhält Hugging Face technisch notwendige Verbindungsdaten wie die IP-Adresse,
Zeitpunkt und die angefragten Dateien. Es werden keine Aufnahmen, Texte oder sonstigen Inhalte übertragen. Hugging Face
verarbeitet diese Verbindungsdaten in eigener Verantwortung, auch in den USA; es gilt deren Datenschutzerklärung
(https://huggingface.co/privacy). Wer dies nicht möchte, verwendet die Apple-Spracherkennung.

**E-Mail-Versand:** Der Text wird an das E-Mail-Programm des Geräts übergeben. Empfänger, Betreff und Inhalt legt der
Nutzer fest; versendet wird über das E-Mail-Konto des Nutzers. Der Anbieter erhält davon keine Kenntnis.

**Upload in die Nextcloud:** Der Text wird als Textdatei direkt an den vom Nutzer in den Einstellungen eingetragenen
Nextcloud-Server übertragen (verschlüsselt per HTTPS, sofern die eingetragene Adresse dies vorsieht). Verantwortlich
für die dortige Verarbeitung ist der Betreiber dieses Servers. Der Anbieter der App hat keinen Zugriff auf den Server
oder die Zugangsdaten.

**Teilen und Kopieren:** Über das Teilen-Menü von iOS wird der Text an eine vom Nutzer gewählte App oder ein Gerät
(z. B. AirDrop) übergeben; beim Kopieren gelangt er in die Zwischenablage von iOS. Für die weitere Verarbeitung gelten
die Bestimmungen der jeweiligen App bzw. des jeweiligen Anbieters.

## 6. Speicherung auf dem Gerät

Der diktierte Text, die Aktenbezeichnungen und die Einstellungen werden ausschließlich lokal im Speicherbereich der App
auf dem iPhone gespeichert. Kennwörter für die Nextcloud werden im Schlüsselbund von iOS abgelegt.

Ob diese Daten in eine Gerätesicherung (z. B. iCloud-Backup oder Sicherung auf einem Computer) einbezogen werden,
richtet sich nach den Einstellungen des Nutzers in iOS; diese Sicherungen werden von Apple bzw. dem Nutzer verwaltet,
nicht vom Anbieter.

Beim Löschen des Textes in der App oder beim Löschen der App werden die Daten auf dem Gerät entfernt.

## 7. Bereitstellung über Apple (App Store und TestFlight)

Die App wird über den App Store bzw. das Testprogramm TestFlight der Apple Distribution International Ltd.,
Hollyhill Industrial Estate, Hollyhill, Cork, Irland, bereitgestellt. Bei Download, Installation und Nutzung verarbeitet
Apple Daten in eigener Verantwortung; es gilt die Datenschutzrichtlinie von Apple
(https://www.apple.com/de/legal/privacy/).

Hat der Nutzer in den Einstellungen von iOS zugestimmt, Analysedaten mit App-Entwicklern zu teilen, stellt Apple dem
Anbieter Absturzberichte und zusammengefasste Nutzungsstatistiken zur Verfügung, die keinen Rückschluss auf einzelne
Personen zulassen sollen.

Bei der Teilnahme an TestFlight erhält der Anbieter von Apple zusätzlich die Daten, die für den Test erforderlich sind:
Name und E-Mail-Adresse der eingeladenen Tester, Angaben zu Gerät und Betriebssystem, Installations- und
Sitzungsdaten, Absturzberichte sowie Rückmeldungen und Bildschirmfotos, die der Tester selbst über TestFlight sendet.
Diese Daten verwendet der Anbieter ausschließlich, um die App zu testen und Fehler zu beheben
(Art. 6 Abs. 1 lit. b und f DSGVO). Sie werden gelöscht, wenn die Testteilnahme endet, soweit sie nicht für die
Fehlerbehebung weiter benötigt werden.

## 8. Rechte der Betroffenen

Betroffene Personen haben nach der DSGVO das Recht auf Auskunft (Art. 15), Berichtigung (Art. 16), Löschung (Art. 17),
Einschränkung der Verarbeitung (Art. 18), Datenübertragbarkeit (Art. 20) und Widerspruch (Art. 21). Hierzu genügt eine
Nachricht an die oben genannte E-Mail-Adresse.

Außerdem besteht das Recht, sich bei einer Datenschutz-Aufsichtsbehörde zu beschweren (Art. 77 DSGVO).

## 9. Änderungen

Diese Datenschutzerklärung wird angepasst, wenn sich die Funktionen der App ändern. Es gilt die jeweils hier
veröffentlichte Fassung.

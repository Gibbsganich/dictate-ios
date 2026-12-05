import SwiftUI

struct SettingsView: View {
    @Bindable var Prefs: AppSettings
    var Transcription: TranscriptionService
    @Environment(\.dismiss) private var Dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Verfahren", selection: $Prefs.Engine) {
                        ForEach(SpeechEngineKind.allCases) { Kind in
                            Text(Kind.DisplayName).tag(Kind)
                        }
                    }
                    Picker("Sprache", selection: $Prefs.LanguageCode) {
                        Text("Deutsch").tag("de")
                        Text("Englisch").tag("en")
                        Text("Französisch").tag("fr")
                    }
                    if Prefs.Engine == .Whisper {
                        WhisperModelRow
                    }
                    Toggle("Fortlaufende Erkennung", isOn: $Prefs.ContinuousRecognition)
                    if Prefs.ContinuousRecognition && Prefs.Engine == .Whisper {
                        Stepper(value: $Prefs.SilenceSeconds, in: 0.4...3.0, step: 0.1) {
                            LabeledContent("Sprechpause", value: String(format: "%.1f s", Prefs.SilenceSeconds))
                        }
                    }
                } header: {
                    Text("Spracherkennung")
                } footer: {
                    Text(Prefs.Engine == .Apple
                         ? "In iOS eingebaut, sehr schnell. Fortlaufend: Der Text erscheint während des Diktats, Apple erkennt Satzgrenzen selbst. Sonst erscheint der Text nach dem Beenden der Aufnahme."
                         : "Höchste Genauigkeit. Das Modell (ca. 630 MB) wird einmalig heruntergeladen; die erste Vorbereitung dauert einige Minuten. Fortlaufend: Der Text erscheint nach jeder Sprechpause. Sonst nach dem Beenden der Aufnahme.")
                }

                Section {
                    TextEditor(text: $Prefs.Vocabulary)
                        .font(.callout)
                        .frame(minHeight: 150)
                        .autocorrectionDisabled()
                    Button("Standard wiederherstellen") {
                        Prefs.Vocabulary = AppSettings.DefaultVocabulary
                    }
                } header: {
                    Text("Fachbegriffe")
                } footer: {
                    Text("Begriffe, Abkürzungen und Zitierweisen, durch Komma getrennt. Whisper erhält den Text als Prompt und übernimmt Schreibweise und Stil, Apple nutzt die Begriffe als Zusatzvokabular. Kürzer ist oft besser: Whisper berücksichtigt nur etwa die ersten 600 Zeichen.")
                }

                Section {
                    TextEditor(text: $Prefs.Replacements)
                        .font(.callout.monospaced())
                        .frame(minHeight: 130)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                    Button("Standard wiederherstellen") {
                        Prefs.Replacements = AppSettings.DefaultReplacements
                    }
                    if !Transcription.LastRawText.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Zuletzt erkannt (ohne Ersetzungen):")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Text(Transcription.LastRawText.replacingOccurrences(of: "\n", with: "⏎\n"))
                                .font(.caption)
                                .textSelection(.enabled)
                        }
                    }
                } header: {
                    Text("Diktierbefehle")
                } footer: {
                    Text("Eine Regel pro Zeile: gesprochen => Ersatz. \\n steht für einen Zeilenumbruch.\n\nImmer verfügbar: „Leerzeichen“ oder „Leertaste“, „Schrägstrich“, „Bindestrich“. Zum Buchstabieren „Buchstabieren“ sagen, dann Zeichen, Ziffern oder Buchstabiertafel (Anton, Berta … oder Aachen, Berlin …), zum Schluss „Ende Buchstabieren“. „klein“ vor einem Buchstaben schreibt ihn klein.")
                }

                Section("E-Mail") {
                    TextField("Empfänger", text: $Prefs.EmailAddress)
                        .keyboardType(.emailAddress)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    TextField("Betreff (Präfix)", text: $Prefs.EmailSubject)
                }

                Section {
                    Picker("Zugang", selection: $Prefs.NextcloudMode) {
                        ForEach(NextcloudModeKind.allCases) { Kind in
                            Text(Kind.DisplayName).tag(Kind)
                        }
                    }
                    if Prefs.NextcloudMode == .Share {
                        TextField("Freigabe-Link", text: $Prefs.ShareLink)
                            .keyboardType(.URL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        SecureField("Passwort der Freigabe (falls gesetzt)", text: $Prefs.SharePassword)
                    } else {
                        TextField("Ordner-Adresse (WebDAV)", text: $Prefs.NextcloudUrl, axis: .vertical)
                            .keyboardType(.URL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        TextField("Benutzername", text: $Prefs.NextcloudUser)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        SecureField("App-Passwort", text: $Prefs.NextcloudPassword)
                    }
                    Toggle("Text nach Upload löschen", isOn: $Prefs.ClearAfterUpload)
                } header: {
                    Text("Nextcloud")
                } footer: {
                    Text(Prefs.NextcloudMode == .Share
                         ? "Ordner in Nextcloud per Link freigeben mit der Berechtigung „Dateiablage (nur Hochladen)“."
                         : "Vollständige WebDAV-Adresse des Zielordners, z. B. https://cloud.kanzlei.de/remote.php/dav/files/Name/Ordner. App-Passwort unter Nextcloud → Persönliche Einstellungen → Sicherheit erzeugen.")
                }

                Section {
                    LabeledContent("Version", value: AppInfo.Version)
                } footer: {
                    Text("Die Sprachaufnahme wird ausschließlich auf diesem iPhone verarbeitet. Passwörter liegen im Schlüsselbund.")
                }
            }
            .navigationTitle("Einstellungen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fertig") { Dismiss() }
                }
            }
        }
    }

    @ViewBuilder
    private var WhisperModelRow: some View {
        switch Transcription.WhisperState {
        case .NotLoaded:
            Button(Transcription.IsWhisperDownloaded ? "Modell laden" : "Modell herunterladen (ca. 630 MB)") {
                Task { try? await Transcription.PrepareWhisper() }
            }
        case .Downloading(let Fraction):
            VStack(alignment: .leading, spacing: 6) {
                Text("Wird heruntergeladen … \(Int(Fraction * 100)) %")
                ProgressView(value: Fraction)
            }
        case .Loading:
            HStack(spacing: 10) {
                ProgressView()
                Text("Modell wird vorbereitet – beim ersten Mal einige Minuten")
            }
        case .Ready:
            Label("Modell bereit", systemImage: "checkmark.circle.fill")
                .foregroundStyle(.green)
        case .Failed(let Message):
            VStack(alignment: .leading, spacing: 6) {
                Text("Fehler: \(Message)")
                    .foregroundStyle(.red)
                Button("Erneut versuchen") {
                    Task { try? await Transcription.PrepareWhisper() }
                }
            }
        }
    }
}

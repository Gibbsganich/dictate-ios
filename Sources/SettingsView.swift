import SwiftUI
import UIKit

struct SettingsView: View {
    @Bindable var Prefs: AppSettings
    var Transcription: TranscriptionService
    @Environment(\.dismiss) private var Dismiss
    @State private var LinkCopied = false

    /// Beispieladresse im Hinweis unter „Cloud“; Antippen kopiert sie in die Zwischenablage.
    private static let ExampleLink = "https://cloud.de/remote.php/dav/files/Name/Ordner"

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Sprache", selection: $Prefs.LanguageCode) {
                        Text("Deutsch").tag("de")
                        Text("Englisch").tag("en")
                        Text("Französisch").tag("fr")
                    }
                    Toggle("Fortlaufende Erkennung", isOn: $Prefs.ContinuousRecognition)
                } header: {
                    Text("Spracherkennung")
                } footer: {
                    Text("Apple-Spracherkennung, vollständig auf diesem iPhone. Fortlaufend: Der Text erscheint schon während des Diktats. Aus: Der Text erscheint nach dem Beenden der Aufnahme.")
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
                    Text("Zusatzvokabular")
                } footer: {
                    Text("Fachbegriffe, Namen und Abkürzungen, durch Komma getrennt. Die Apple-Spracherkennung erkennt diese Wörter bevorzugt – hilfreich vor allem bei seltenen Begriffen, Gerichts- und Mandantennamen. Feste Schreibweisen oder Zeichen wie „§“ lassen sich damit nicht erzwingen; dafür die Diktierbefehle verwenden.")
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
                    Text("Cloud")
                } footer: {
                    CloudFooter
                }

                Section {
                    LabeledContent("Version", value: AppInfo.Version)
                    Text("© 2026 Bernd Schieferdecker")
                        .foregroundStyle(.secondary)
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

    /// Hinweis unter dem Abschnitt „Cloud“. Der Beispiel-Link öffnet keinen Browser, sondern wird kopiert.
    @ViewBuilder
    private var CloudFooter: some View {
        if Prefs.NextcloudMode == .Share {
            Text("Ordner in der Cloud per Link freigeben mit der Berechtigung „Dateiablage (nur Hochladen)“.")
        } else {
            Text(CloudHint)
                .environment(\.openURL, OpenURLAction { Url in
                    UIPasteboard.general.string = Url.absoluteString
                    LinkCopied = true
                    return .handled
                })
        }
    }

    /// Hinweistext mit dem Beispiel-Link (nur einmal, als antippbarer Link).
    private var CloudHint: AttributedString {
        var Hint = AttributedString("Vollständige WebDAV-Adresse des Zielordners, z. B. ")
        var Link = AttributedString(Self.ExampleLink)
        Link.link = URL(string: Self.ExampleLink)
        Hint += Link
        Hint += AttributedString((LinkCopied ? " (kopiert)" : "") + ". App-Passwort unter Nextcloud so erzeugen: Persönliche Einstellungen → Sicherheit.")
        return Hint
    }
}

import AVFoundation
import MessageUI
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Hauptansicht: oben die Symbolleiste, in der Mitte der Text, unten der Aufnahmebereich.
struct ContentView: View {
    @Environment(AppSettings.self) private var Prefs
    @Environment(\.openURL) private var OpenUrl

    @State private var Recorder = LiveRecorder()
    @State private var AppleLive: AppleLiveTranscriber?
    @State private var SpellingActive = false
    @State private var Transcription = TranscriptionService()

    @State private var TranscriptText: String = UserDefaults.standard.string(forKey: "Draft") ?? ""
    @State private var Selection: TextSelection?
    @State private var CursorOffset: Int?
    @FocusState private var EditorFocused: Bool

    @State private var StatusText = "Bereit"
    @State private var Queue: [URL] = []
    @State private var IsProcessing = false
    @State private var IsUploading = false

    @State private var ShowSettings = false
    @State private var ShowCaseFiles = false
    @State private var ShowMail = false
    @State private var ShareFileUrl: URL?
    @State private var ShowClearConfirm = false
    @State private var PendingUrls: [URL] = []
    @State private var ShowPendingAlert = false
    @State private var ErrorMessage: String?

    // Datei transkribieren (über „Teilen“ oder das Menü in der Symbolleiste)
    @State private var IsImporting = false
    @State private var ImportProgress: Double?
    @State private var ImportStage = ""
    @State private var PendingImport: URL?
    @State private var ShowReplaceConfirm = false
    @State private var ShowFileImporter = false
    @State private var ShowPhotoPicker = false
    @State private var PickedPhoto: PhotosPickerItem?
    @State private var ShowCamera = false
    @State private var CapturedPhoto: UIImage?

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ActionBar
                if let CaseFile = Prefs.CurrentCaseFile {
                    CaseFileBanner(CaseFile)
                }
                Divider()
                Editor
                Divider()
                RecorderPanel
            }
            .toolbar(.hidden, for: .navigationBar)
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Fertig") { EditorFocused = false }
                }
            }
        }
        .sheet(isPresented: $ShowCaseFiles) {
            CaseFileView(Prefs: Prefs, Selected: Prefs.CurrentCaseFile) { Name in
                Prefs.CurrentCaseFile = Name
            }
        }
        .sheet(isPresented: $ShowSettings) {
            SettingsView(Prefs: Prefs, Transcription: Transcription)
        }
        .sheet(isPresented: $ShowMail) {
            MailComposeView(
                Recipient: Prefs.EmailAddress,
                Subject: MailSubject(),
                MessageBody: TranscriptText,
                OnFinish: { ShowMail = false }
            )
            .ignoresSafeArea()
        }
        .sheet(item: $ShareFileUrl) { Url in
            ActivityView(Items: [Url])
                .presentationDetents([.medium, .large])
        }
        .confirmationDialog("Vorhandenen Text ersetzen?", isPresented: $ShowReplaceConfirm, titleVisibility: .visible) {
            Button("Text ersetzen", role: .destructive) {
                if let Url = PendingImport { StartImport(Url, Mode: .Replace) }
                PendingImport = nil
            }
            Button("Text anfügen") {
                if let Url = PendingImport { StartImport(Url, Mode: .Append) }
                PendingImport = nil
            }
            Button("Abbrechen", role: .cancel) {
                if let Url = PendingImport { IncomingFiles.Remove(Url) }
                PendingImport = nil
            }
        } message: {
            Text("„Text ersetzen“ löscht den bisherigen Text. „Text anfügen“ setzt den erkannten Text darunter.")
        }
        .fileImporter(isPresented: $ShowFileImporter, allowedContentTypes: [.audio, .audiovisualContent, .movie, .image, .pdf]) { Result in
            switch Result {
            case .success(let Url): HandleIncoming(Url)
            case .failure(let Failure): ErrorMessage = Failure.localizedDescription
            }
        }
        .photosPicker(isPresented: $ShowPhotoPicker, selection: $PickedPhoto, matching: .any(of: [.images, .videos]))
        .onChange(of: PickedPhoto) { _, Item in
            guard let Item else { return }
            PickedPhoto = nil
            Task { await LoadPickedPhoto(Item) }
        }
        .fullScreenCover(isPresented: $ShowCamera, onDismiss: ImportCapturedPhoto) {
            CameraView { Photo in
                CapturedPhoto = Photo
                ShowCamera = false
            }
            .ignoresSafeArea()
        }
        .onOpenURL { Url in
            HandleIncoming(Url)
        }
        .confirmationDialog("Den gesamten Text löschen?", isPresented: $ShowClearConfirm, titleVisibility: .visible) {
            Button("Text löschen", role: .destructive) { ClearAll() }
        }
        .alert("Unverarbeitete Aufnahmen", isPresented: $ShowPendingAlert) {
            Button("Jetzt erkennen") { PendingUrls.forEach(Enqueue) }
            Button("Verwerfen", role: .destructive) { PendingUrls.forEach(PendingStore.Remove) }
            Button("Später", role: .cancel) { }
        } message: {
            Text(PendingUrls.count == 1
                 ? "Eine Aufnahme wurde noch nicht in Text umgewandelt."
                 : "\(PendingUrls.count) Aufnahmen wurden noch nicht in Text umgewandelt.")
        }
        .alert("Hinweis", isPresented: Binding(get: { ErrorMessage != nil }, set: { if !$0 { ErrorMessage = nil } })) {
            Button("OK", role: .cancel) { }
        } message: {
            Text(ErrorMessage ?? "")
        }
        .onChange(of: TranscriptText) { _, NewValue in
            UserDefaults.standard.set(NewValue, forKey: "Draft")
        }
        .onChange(of: Selection) { _, NewValue in
            RememberCursor(NewValue)
        }
        .task {
            let Pending = PendingStore.All()
            if !Pending.isEmpty {
                PendingUrls = Pending
                ShowPendingAlert = true
            }
        }
    }

    // MARK: Oberer Bereich – Aktionen als Symbole

    private var ActionBar: some View {
        HStack(spacing: 0) {
            ActionButton(Symbol: Prefs.CurrentCaseFile == nil ? "folder" : "folder.fill", Label: "Akte auswählen",
                         Action: { ShowCaseFiles = true })
            ImportMenu
            ActionButton(Symbol: "envelope", Label: "E-Mail senden", Action: SendEmail)
            ActionButton(Symbol: "icloud.and.arrow.up", Label: "In der Cloud speichern", Action: UploadToNextcloud)
                .disabled(IsUploading)
            ActionButton(Symbol: "square.and.arrow.up", Label: "Teilen", Action: ShareText)
            ActionButton(Symbol: "doc.on.doc", Label: "Kopieren", Action: CopyText)
            ActionButton(Symbol: "trash", Label: "Text löschen", Action: { if !TranscriptText.isEmpty { ShowClearConfirm = true } })
            ActionButton(Symbol: "gearshape", Label: "Einstellungen", Action: { ShowSettings = true })
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .background(Color(.secondarySystemBackground))
    }

    /// Menü „Datei transkribieren“: Datei aus „Dateien“, Foto/Video aus der Mediathek oder neues Foto mit der Kamera.
    private var ImportMenu: some View {
        Menu {
            Button("Datei auswählen", systemImage: "doc") { ShowFileImporter = true }
            Button("Foto oder Video", systemImage: "photo.on.rectangle") { ShowPhotoPicker = true }
            Button("Kamera verwenden", systemImage: "camera") { Task { await OpenCamera() } }
        } label: {
            Image(systemName: "doc.text.viewfinder")
                .font(.title3)
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
        }
        .disabled(IsImporting || Recorder.IsRecording)
        .accessibilityLabel("Datei transkribieren")
    }

    /// Anzeige der gewählten Akte unter der Symbolleiste; Tippen öffnet die Aktenauswahl.
    private func CaseFileBanner(_ CaseFile: String) -> some View {
        Button {
            ShowCaseFiles = true
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "folder.fill")
                Text("Akte: \(CaseFile)")
                    .lineLimit(1)
                Spacer()
            }
            .font(.subheadline)
            .foregroundStyle(.primary)
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .background(Color(.secondarySystemBackground))
        }
        .buttonStyle(.plain)
    }

    // MARK: Mitte – Text

    private var Editor: some View {
        ZStack(alignment: .topLeading) {
            TextEditor(text: $TranscriptText, selection: $Selection)
                .focused($EditorFocused)
                .font(.body)
                .scrollDismissesKeyboard(.interactively)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
            if TranscriptText.isEmpty {
                Text("Der erkannte Text erscheint hier und kann bearbeitet werden.")
                    .foregroundStyle(.tertiary)
                    .padding(.horizontal, 15)
                    .padding(.vertical, 14)
                    .allowsHitTesting(false)
            }
        }
        .frame(maxHeight: .infinity)
    }

    // MARK: Unterer Bereich – Aufnahme

    private var RecorderPanel: some View {
        VStack(spacing: 0) {
            RecordButton(IsRecording: Recorder.IsRecording, Action: ToggleRecording)
                .disabled(IsImporting)
                .opacity(IsImporting ? 0.4 : 1)
                .padding(.top, 14)

            Text(Formatting.Clock(Recorder.Elapsed))
                .font(.system(size: 26, weight: .regular, design: .rounded))
                .monospacedDigit()
                .padding(.top, 14)

            if IsImporting {
                ProgressView(value: ImportProgress ?? 0)
                    .frame(width: 180, height: 5)
                    .padding(.top, 12)
            } else {
                LevelMeter(Level: Recorder.Level)
                    .frame(width: 180, height: 5)
                    .padding(.top, 12)
            }

            Text(PanelStatus)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .frame(minHeight: 34)
                .padding(.top, 10)
                .padding(.bottom, 6)
        }
        .padding(.horizontal)
        .frame(maxWidth: .infinity)
        .background(.bar)
    }

    private var PanelStatus: String {
        if IsImporting {
            if let ImportProgress, ImportProgress > 0 {
                return "\(ImportStage) \(Int(ImportProgress * 100)) %"
            }
            return ImportStage
        }
        if SpellingActive {
            return "Buchstabiermodus aktiv – „Ende Buchstabieren“ beendet ihn"
        }
        if IsProcessing && !Recorder.IsRecording && Queue.count > 0 {
            return "Text wird erkannt … (noch \(Queue.count + 1) Aufnahmen)"
        }
        return StatusText
    }

    // MARK: Aufnahme und Erkennung

    private func ToggleRecording() {
        EditorFocused = false
        if Recorder.IsRecording {
            StopRecording()
        } else {
            Task { await StartRecording() }
        }
    }

    private func StartRecording() async {
        SpellingActive = false
        let Continuous = Prefs.ContinuousRecognition
        do {
            if Continuous {
                // Apple: Audio wird fortlaufend an die Erkennung gestreamt
                StatusText = "Spracherkennung wird vorbereitet …"
                let Live = AppleLiveTranscriber()
                Live.OnText = { Raw in HandleLiveText(Raw) }
                Live.OnError = { Message in ErrorMessage = "Erkennung: \(Message)" }
                try await Live.Start(LanguageCode: Prefs.LanguageCode, Vocabulary: AppSettings.VocabularyTerms(Prefs.Vocabulary))
                AppleLive = Live
                Recorder.SetSampleHandler { Samples in Live.Append(Samples) }
                Recorder.OnSegment = nil
            } else {
                // Erkennung erst nach dem Beenden der Aufnahme, in einem Durchgang
                Recorder.SetSampleHandler(nil)
                Recorder.OnSegment = { Samples in HandleSegment(Samples) }
            }
            try await Recorder.Start()
            UIApplication.shared.isIdleTimerDisabled = true
            StatusText = Continuous
                ? "Aufnahme läuft – der Text erscheint fortlaufend"
                : "Aufnahme läuft – der Text erscheint nach dem Beenden"
        } catch {
            if let Live = AppleLive {
                AppleLive = nil
                await Live.Finish()
            }
            StatusText = "Bereit"
            ErrorMessage = error.localizedDescription
        }
    }

    private func StopRecording() {
        Recorder.Stop()
        Recorder.SetSampleHandler(nil)
        UIApplication.shared.isIdleTimerDisabled = false
        if let Live = AppleLive {
            AppleLive = nil
            StatusText = "Letzte Wörter werden erkannt …"
            Task {
                await Live.Finish()
                StatusText = "Fertig"
            }
        } else if !IsProcessing {
            StatusText = Prefs.ContinuousRecognition ? "Aufnahme beendet" : "Text wird erkannt …"
        }
    }

    /// Fertiger Text aus der Apple-Live-Erkennung.
    private func HandleLiveText(_ Raw: String) {
        Transcription.LastRawText = Raw
        let Prepared = PrepareText(Raw)
        if !Prepared.Text.trimmingCharacters(in: .whitespaces).isEmpty {
            InsertTranscript(Prepared.Text, GlueToPrevious: Prepared.Glue)
        }
    }

    /// Buchstabiermodus, Zeichenbefehle und Diktierbefehle anwenden.
    private func PrepareText(_ Raw: String) -> (Text: String, Glue: Bool) {
        var Active = SpellingActive
        let Spelled = Spelling.Process(Raw, InSpelling: &Active)
        SpellingActive = Active
        let WithCommands = Spelling.ApplyCharacterCommands(Spelled.Text)
        let Result = TextReplacer.Apply(WithCommands, Rules: TextReplacer.Parse(Prefs.Replacements))
        return (Result, Spelled.GlueToPrevious)
    }

    /// Aufnahme beendet: sichern und zur Erkennung einreihen.
    private func HandleSegment(_ Samples: [Float]) {
        do {
            let Url = try PendingStore.SaveSegment(Samples)
            Enqueue(Url)
        } catch {
            ErrorMessage = "Aufnahme konnte nicht gespeichert werden: \(error.localizedDescription)"
        }
    }

    private func Enqueue(_ Url: URL) {
        Queue.append(Url)
        if !IsProcessing {
            Task { await ProcessQueue() }
        }
    }

    private func ProcessQueue() async {
        guard !IsProcessing else { return }
        IsProcessing = true
        while !Queue.isEmpty {
            let Url = Queue.removeFirst()
            if !Recorder.IsRecording { StatusText = "Text wird erkannt …" }
            let StartTime = Date()
            do {
                let Raw = try await Transcription.Transcribe(
                    Url: Url, LanguageCode: Prefs.LanguageCode, Vocabulary: Prefs.Vocabulary
                )
                let Prepared = PrepareText(Raw)
                if !Prepared.Text.trimmingCharacters(in: .whitespaces).isEmpty {
                    InsertTranscript(Prepared.Text, GlueToPrevious: Prepared.Glue)
                }
                PendingStore.Remove(Url)
                if !Recorder.IsRecording {
                    StatusText = String(format: "Fertig – erkannt in %.1f s", Date().timeIntervalSince(StartTime))
                }
            } catch {
                StatusText = "Fehler – die Aufnahme bleibt gespeichert"
                ErrorMessage = "Erkennung fehlgeschlagen: \(error.localizedDescription)\n\nDie Aufnahme wird beim nächsten Start erneut angeboten."
            }
        }
        IsProcessing = false
    }

    // MARK: Datei transkribieren

    /// Datei wurde über „Teilen“ / „Öffnen in“ oder über das Menü übergeben.
    private func HandleIncoming(_ Source: URL) {
        guard !IsImporting else {
            ErrorMessage = "Es wird gerade schon eine Datei umgewandelt. Bitte warten, bis sie fertig ist."
            return
        }
        guard !Recorder.IsRecording else {
            ErrorMessage = "Bitte zuerst die laufende Aufnahme beenden und die Datei dann erneut übergeben."
            return
        }
        let Url: URL
        do {
            Url = try IncomingFiles.CopyToTemp(Source)
        } catch {
            ErrorMessage = "Die Datei konnte nicht übernommen werden: \(error.localizedDescription)"
            return
        }
        guard FileKind.Detect(Url) != nil else {
            IncomingFiles.Remove(Url)
            ErrorMessage = "Dieses Dateiformat wird nicht unterstützt. Möglich sind Audio, Video, Bilder und PDF."
            return
        }
        if TranscriptText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            StartImport(Url, Mode: .Insert)
        } else {
            PendingImport = Url
            ShowReplaceConfirm = true
        }
    }

    /// Foto oder Video aus der Mediathek übernehmen.
    private func LoadPickedPhoto(_ Item: PhotosPickerItem) async {
        do {
            let Url: URL
            if Item.supportedContentTypes.contains(where: { $0.conforms(to: .movie) }) {
                guard let Movie = try await Item.loadTransferable(type: PickedMovie.self) else {
                    throw AppError.Message("Das Video konnte nicht geladen werden.")
                }
                Url = Movie.Url
            } else {
                guard let Data = try await Item.loadTransferable(type: Data.self) else {
                    throw AppError.Message("Das Foto konnte nicht geladen werden.")
                }
                let Extension = Item.supportedContentTypes.first?.preferredFilenameExtension ?? "jpg"
                Url = try IncomingFiles.Save(Data, Extension: Extension)
            }
            HandleIncoming(Url)
            IncomingFiles.Remove(Url)
        } catch {
            ErrorMessage = error.localizedDescription
        }
    }

    /// Kamera öffnen; vorher die Berechtigung prüfen (sonst bliebe das Kamerabild schwarz).
    private func OpenCamera() async {
        guard UIImagePickerController.isSourceTypeAvailable(.camera) else {
            ErrorMessage = "Auf diesem Gerät ist keine Kamera verfügbar."
            return
        }
        guard await AVCaptureDevice.requestAccess(for: .video) else {
            ErrorMessage = "Kein Zugriff auf die Kamera. Bitte in den iOS-Einstellungen unter Apps → Dictate → Kamera erlauben."
            return
        }
        EditorFocused = false
        CapturedPhoto = nil
        ShowCamera = true
    }

    /// Aufgenommenes Foto zur Texterkennung geben. Läuft erst, wenn die Kamera geschlossen ist,
    /// damit die Rückfrage „Text ersetzen / anfügen“ erscheinen kann.
    private func ImportCapturedPhoto() {
        guard let Photo = CapturedPhoto else { return }
        CapturedPhoto = nil
        do {
            guard let Data = Photo.jpegData(compressionQuality: 0.9) else {
                throw AppError.Message("Das Foto konnte nicht übernommen werden.")
            }
            let Url = try IncomingFiles.Save(Data, Extension: "jpg")
            HandleIncoming(Url)
            IncomingFiles.Remove(Url)
        } catch {
            ErrorMessage = error.localizedDescription
        }
    }

    /// Was mit dem bisherigen Text geschieht, wenn der erkannte Text eingesetzt wird.
    private enum ImportMode {
        case Insert     // es war kein Text vorhanden
        case Replace
        case Append
    }

    /// Erkennung starten und das Ergebnis je nach Mode einsetzen.
    private func StartImport(_ Url: URL, Mode: ImportMode) {
        IsImporting = true
        ImportProgress = nil
        ImportStage = "Datei wird gelesen …"
        EditorFocused = false
        UIApplication.shared.isIdleTimerDisabled = true
        // Etwas Zusatzzeit, falls die App während der Erkennung kurz in den Hintergrund geht
        let BackgroundTask = UIApplication.shared.beginBackgroundTask(withName: "Transkription")
        let FileName = Url.lastPathComponent
        let StartTime = Date()

        Task {
            defer {
                IncomingFiles.Remove(Url)
                IsImporting = false
                ImportProgress = nil
                UIApplication.shared.isIdleTimerDisabled = false
                UIApplication.shared.endBackgroundTask(BackgroundTask)
            }
            do {
                let Result = try await FileTranscriber.Transcribe(
                    Url: Url,
                    LanguageCode: Prefs.LanguageCode,
                    Vocabulary: AppSettings.VocabularyTerms(Prefs.Vocabulary),
                    OnStage: { Stage in Task { @MainActor in ImportStage = Stage } },
                    OnProgress: { Value in Task { @MainActor in ImportProgress = Value } }
                )
                var NewText = Result.Text
                if Result.Kind.IsSpeech {
                    // Diktierbefehle („neuer Absatz“ usw.) wie beim Diktat anwenden
                    Transcription.LastRawText = Result.Text
                    SpellingActive = false
                    NewText = TextReplacer.ApplyEnumerations(PrepareText(Result.Text).Text, AtLineStart: true)
                    SpellingActive = false
                }
                if Mode == .Replace {
                    // Wie beim Papierkorb: das bisherige Diktat ist abgeschlossen, auch die Akte wird zurückgesetzt
                    Prefs.CurrentCaseFile = nil
                }
                if Mode == .Append {
                    // Bisheriger Text und Akte bleiben, der neue Text folgt nach einer Leerzeile
                    let Existing = TranscriptText.trimmingCharacters(in: .whitespacesAndNewlines)
                    TranscriptText = Existing.isEmpty ? NewText : Existing + "\n\n" + NewText
                } else {
                    TranscriptText = NewText
                    Recorder.ResetElapsed()
                }
                CursorOffset = nil
                Selection = nil
                StatusText = String(format: "Fertig – „%@“ erkannt in %.0f s", FileName, Date().timeIntervalSince(StartTime))
            } catch {
                StatusText = "Datei konnte nicht umgewandelt werden"
                ErrorMessage = error.localizedDescription
            }
        }
    }

    // MARK: Text einfügen (an der Cursorposition oder am Ende)

    private func RememberCursor(_ Value: TextSelection?) {
        guard let Value, case .selection(let Range) = Value.indices else { return }
        guard Range.upperBound <= TranscriptText.endIndex else { return }
        CursorOffset = TranscriptText.distance(from: TranscriptText.startIndex, to: Range.upperBound)
    }

    private func InsertTranscript(_ NewText: String, GlueToPrevious: Bool = false) {
        let Current = TranscriptText
        let Offset = min(CursorOffset ?? Current.count, Current.count)
        let Position = Current.index(Current.startIndex, offsetBy: Offset)
        let Before = String(Current[..<Position])
        let After = String(Current[Position...])

        // „erstens“, „zweitens“ … am Zeilenanfang → „1.“, „2.“ …
        let LineStart = Before.trimmingCharacters(in: CharacterSet(charactersIn: " \t")).isEmpty
            || Before.trimmingCharacters(in: CharacterSet(charactersIn: " \t")).hasSuffix("\n")
        let Prepared = TextReplacer.ApplyEnumerations(NewText, AtLineStart: LineStart)

        let SpaceBefore = !GlueToPrevious && !Before.isEmpty && !(Before.last?.isWhitespace ?? true) && !(Prepared.first?.isNewline ?? false)
        let SpaceAfter = !After.isEmpty && !(After.first?.isWhitespace ?? true) && !(Prepared.last?.isNewline ?? false)
        let Insert = (SpaceBefore ? " " : "") + Prepared + (SpaceAfter ? " " : "")

        TranscriptText = Before + Insert + After
        let NewOffset = Offset + Insert.count
        CursorOffset = NewOffset
        let NewIndex = TranscriptText.index(TranscriptText.startIndex, offsetBy: NewOffset)
        Selection = TextSelection(insertionPoint: NewIndex)
    }

    /// Papierkorb: Text löschen und Anzeige zurücksetzen (Aufnahmedauer, Status).
    private func ClearAll() {
        ClearText()
        if !Recorder.IsRecording {
            Recorder.ResetElapsed()
            StatusText = "Bereit"
        }
    }

    /// Text löschen – damit ist das Diktat abgeschlossen, die Akte wird ebenfalls zurückgesetzt.
    private func ClearText() {
        TranscriptText = ""
        CursorOffset = nil
        Selection = nil
        Prefs.CurrentCaseFile = nil
    }

    // MARK: Versand

    private func HasText() -> Bool {
        if TranscriptText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            ErrorMessage = "Es ist noch kein Text vorhanden."
            return false
        }
        return true
    }

    private func MailSubject() -> String {
        let Prefix = Prefs.EmailSubject.isEmpty ? "Diktat" : Prefs.EmailSubject
        // Mit Akte: „10000/26 BMW Diktat 11.12.26, 08:30“
        let CaseFile = Prefs.CurrentCaseFile.map { "\($0) " } ?? ""
        return "\(CaseFile)\(Prefix) \(Date().formatted(date: .numeric, time: .shortened))"
    }

    private func SendEmail() {
        guard HasText() else { return }
        guard !Prefs.EmailAddress.isEmpty else {
            ErrorMessage = "Bitte zuerst in den Einstellungen eine E-Mail-Adresse eintragen."
            return
        }
        if MFMailComposeViewController.canSendMail() {
            ShowMail = true
        } else {
            // Kein Konto in Apple Mail: auf andere Mail-App ausweichen
            var Components = URLComponents()
            Components.scheme = "mailto"
            Components.path = Prefs.EmailAddress
            Components.queryItems = [
                URLQueryItem(name: "subject", value: MailSubject()),
                URLQueryItem(name: "body", value: TranscriptText)
            ]
            if let Url = Components.url { OpenUrl(Url) }
        }
    }

    private func UploadToNextcloud() {
        guard HasText() else { return }
        let FileName = Formatting.FileName(CaseFile: Prefs.CurrentCaseFile)
        IsUploading = true
        StatusText = "Wird hochgeladen …"
        Task {
            do {
                try await NextcloudUploader.Upload(Text: TranscriptText, FileName: FileName, Prefs: Prefs)
                StatusText = "In der Cloud gespeichert: \(FileName)"
                if Prefs.ClearAfterUpload { ClearText() }
            } catch {
                StatusText = "Upload fehlgeschlagen"
                ErrorMessage = error.localizedDescription
            }
            IsUploading = false
        }
    }

    private func ShareText() {
        guard HasText() else { return }
        let Url = FileManager.default.temporaryDirectory.appending(path: Formatting.FileName(CaseFile: Prefs.CurrentCaseFile))
        do {
            try TranscriptText.write(to: Url, atomically: true, encoding: .utf8)
            ShareFileUrl = Url
        } catch {
            ErrorMessage = "Teilen nicht möglich: \(error.localizedDescription)"
        }
    }

    private func CopyText() {
        guard HasText() else { return }
        UIPasteboard.general.string = TranscriptText
        StatusText = "Text in die Zwischenablage kopiert"
    }
}

// MARK: - Bausteine

extension URL: @retroactive Identifiable {
    public var id: String { absoluteString }
}

/// Video aus der Mediathek als Datei übernehmen (statt es komplett in den Arbeitsspeicher zu laden).
struct PickedMovie: Transferable {
    let Url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { Movie in
            SentTransferredFile(Movie.Url)
        } importing: { Received in
            let Url = try IncomingFiles.CopyToTemp(Received.file)
            return PickedMovie(Url: Url)
        }
    }
}

private struct ActionButton: View {
    let Symbol: String
    let Label: String
    let Action: () -> Void

    var body: some View {
        Button(action: Action) {
            Image(systemName: Symbol)
                .font(.title3)
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(Label)
    }
}

private struct RecordButton: View {
    let IsRecording: Bool
    let Action: () -> Void

    var body: some View {
        Button(action: Action) {
            ZStack {
                Circle()
                    .stroke(Color.red, lineWidth: 4)
                    .frame(width: 84, height: 84)
                if IsRecording {
                    RoundedRectangle(cornerRadius: 8)
                        .fill(Color.red)
                        .frame(width: 34, height: 34)
                } else {
                    Circle()
                        .fill(Color.red)
                        .frame(width: 66, height: 66)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(IsRecording ? "Aufnahme beenden" : "Aufnahme starten")
    }
}

private struct LevelMeter: View {
    let Level: Double

    var body: some View {
        GeometryReader { Geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.secondary.opacity(0.25))
                Capsule()
                    .fill(Color.green)
                    .frame(width: Geometry.size.width * Level)
                    .animation(.linear(duration: 0.1), value: Level)
            }
        }
    }
}

struct MailComposeView: UIViewControllerRepresentable {
    let Recipient: String
    let Subject: String
    let MessageBody: String
    let OnFinish: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(OnFinish: OnFinish) }

    func makeUIViewController(context: Context) -> MFMailComposeViewController {
        let Controller = MFMailComposeViewController()
        Controller.mailComposeDelegate = context.coordinator
        Controller.setToRecipients([Recipient])
        Controller.setSubject(Subject)
        Controller.setMessageBody(MessageBody, isHTML: false)
        return Controller
    }

    func updateUIViewController(_ uiViewController: MFMailComposeViewController, context: Context) { }

    final class Coordinator: NSObject, MFMailComposeViewControllerDelegate {
        let OnFinish: () -> Void

        init(OnFinish: @escaping () -> Void) {
            self.OnFinish = OnFinish
        }

        func mailComposeController(_ controller: MFMailComposeViewController, didFinishWith result: MFMailComposeResult, error: Error?) {
            OnFinish()
        }
    }
}

/// Kamera von iOS für ein einzelnes Foto. OnFinish liefert das Foto oder nil bei „Abbrechen“.
struct CameraView: UIViewControllerRepresentable {
    let OnFinish: (UIImage?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(OnFinish: OnFinish) }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let Controller = UIImagePickerController()
        Controller.sourceType = .camera
        Controller.delegate = context.coordinator
        return Controller
    }

    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) { }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let OnFinish: (UIImage?) -> Void

        init(OnFinish: @escaping (UIImage?) -> Void) {
            self.OnFinish = OnFinish
        }

        func imagePickerController(_ picker: UIImagePickerController,
                                   didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            OnFinish(info[.originalImage] as? UIImage)
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            OnFinish(nil)
        }
    }
}

struct ActivityView: UIViewControllerRepresentable {
    let Items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: Items, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) { }
}

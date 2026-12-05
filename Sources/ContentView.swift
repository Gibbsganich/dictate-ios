import MessageUI
import SwiftUI
import UIKit

/// Hauptansicht: oben die Symbolleiste, in der Mitte der Text, unten der Aufnahmebereich.
struct ContentView: View {
    @Environment(AppSettings.self) private var Prefs
    @Environment(\.openURL) private var OpenUrl

    @State private var Recorder = RecorderService()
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
    @State private var ShowMail = false
    @State private var ShareFileUrl: URL?
    @State private var ShowClearConfirm = false
    @State private var PendingUrls: [URL] = []
    @State private var ShowPendingAlert = false
    @State private var ErrorMessage: String?

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ActionBar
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
        .confirmationDialog("Den gesamten Text löschen?", isPresented: $ShowClearConfirm, titleVisibility: .visible) {
            Button("Text löschen", role: .destructive) { ClearText() }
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
            ActionButton(Symbol: "envelope", Label: "E-Mail senden", Action: SendEmail)
            ActionButton(Symbol: "icloud.and.arrow.up", Label: "In Nextcloud speichern", Action: UploadToNextcloud)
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
        VStack(spacing: 8) {
            Text(PanelStatus)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .frame(minHeight: 32)

            Text(Formatting.Clock(Recorder.Elapsed))
                .font(.system(size: 28, weight: .regular, design: .rounded))
                .monospacedDigit()

            LevelMeter(Level: Recorder.Level)
                .frame(width: 180, height: 5)

            HStack(spacing: 36) {
                Button(action: Recorder.TogglePause) {
                    Image(systemName: Recorder.Phase == .Paused ? "play.fill" : "pause.fill")
                        .font(.title2)
                        .frame(width: 56, height: 56)
                        .background(Circle().stroke(Color.secondary.opacity(0.4), lineWidth: 2))
                }
                .accessibilityLabel(Recorder.Phase == .Paused ? "Fortsetzen" : "Pause")
                .opacity(Recorder.Phase == .Idle ? 0 : 1)
                .disabled(Recorder.Phase == .Idle)

                RecordButton(Phase: Recorder.Phase, Action: ToggleRecording)

                Color.clear.frame(width: 56, height: 56)
            }
            .padding(.bottom, 4)
        }
        .padding(.top, 10)
        .padding(.horizontal)
        .frame(maxWidth: .infinity)
        .background(.bar)
    }

    private var PanelStatus: String {
        if Prefs.Engine == .Whisper {
            switch Transcription.WhisperState {
            case .Downloading(let Fraction):
                return "Whisper-Modell wird heruntergeladen … \(Int(Fraction * 100)) %"
            case .Loading:
                return "Whisper-Modell wird vorbereitet … (beim ersten Mal einige Minuten)"
            default:
                break
            }
        }
        if Queue.count > 0 && IsProcessing {
            return "\(StatusText) (weitere: \(Queue.count))"
        }
        return StatusText
    }

    // MARK: Aufnahme und Erkennung

    private func ToggleRecording() {
        EditorFocused = false
        if Recorder.Phase == .Idle {
            Task {
                do {
                    try await Recorder.Start()
                    StatusText = "Aufnahme läuft …"
                    UIApplication.shared.isIdleTimerDisabled = true
                } catch {
                    ErrorMessage = error.localizedDescription
                }
            }
        } else {
            UIApplication.shared.isIdleTimerDisabled = false
            if let Url = Recorder.Stop() {
                if Recorder.Elapsed < 0.5 {
                    PendingStore.Remove(Url)
                    StatusText = "Aufnahme zu kurz"
                } else {
                    Enqueue(Url)
                }
            }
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
            StatusText = "Text wird erkannt …"
            let StartTime = Date()
            do {
                let Raw = try await Transcription.Transcribe(Url: Url, Engine: Prefs.Engine, LanguageCode: Prefs.LanguageCode)
                let Result = TextReplacer.Apply(Raw, Rules: TextReplacer.Parse(Prefs.Replacements))
                if !Result.isEmpty { InsertTranscript(Result) }
                PendingStore.Remove(Url)
                let Seconds = Date().timeIntervalSince(StartTime)
                StatusText = Result.isEmpty
                    ? "Kein Text erkannt"
                    : String(format: "Fertig – erkannt in %.1f s", Seconds)
            } catch {
                StatusText = "Fehler – die Aufnahme bleibt gespeichert"
                ErrorMessage = "Erkennung fehlgeschlagen: \(error.localizedDescription)\n\nDie Aufnahme wird beim nächsten Start erneut angeboten."
            }
        }
        IsProcessing = false
    }

    // MARK: Text einfügen (an der Cursorposition oder am Ende)

    private func RememberCursor(_ Value: TextSelection?) {
        guard let Value, case .selection(let Range) = Value.indices else { return }
        guard Range.upperBound <= TranscriptText.endIndex else { return }
        CursorOffset = TranscriptText.distance(from: TranscriptText.startIndex, to: Range.upperBound)
    }

    private func InsertTranscript(_ NewText: String) {
        let Current = TranscriptText
        let Offset = min(CursorOffset ?? Current.count, Current.count)
        let Position = Current.index(Current.startIndex, offsetBy: Offset)
        let Before = String(Current[..<Position])
        let After = String(Current[Position...])

        let SpaceBefore = !Before.isEmpty && !(Before.last?.isWhitespace ?? true) && !(NewText.first?.isNewline ?? false)
        let SpaceAfter = !After.isEmpty && !(After.first?.isWhitespace ?? true) && !(NewText.last?.isNewline ?? false)
        let Insert = (SpaceBefore ? " " : "") + NewText + (SpaceAfter ? " " : "")

        TranscriptText = Before + Insert + After
        let NewOffset = Offset + Insert.count
        CursorOffset = NewOffset
        let NewIndex = TranscriptText.index(TranscriptText.startIndex, offsetBy: NewOffset)
        Selection = TextSelection(insertionPoint: NewIndex)
    }

    private func ClearText() {
        TranscriptText = ""
        CursorOffset = nil
        Selection = nil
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
        return "\(Prefix) \(Date().formatted(date: .numeric, time: .shortened))"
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
        let FileName = Formatting.FileName()
        IsUploading = true
        StatusText = "Wird hochgeladen …"
        Task {
            do {
                try await NextcloudUploader.Upload(Text: TranscriptText, FileName: FileName, Prefs: Prefs)
                StatusText = "In Nextcloud gespeichert: \(FileName)"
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
        let Url = FileManager.default.temporaryDirectory.appending(path: Formatting.FileName())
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
    let Phase: RecorderService.PhaseKind
    let Action: () -> Void

    var body: some View {
        Button(action: Action) {
            ZStack {
                Circle()
                    .stroke(Color.red, lineWidth: 4)
                    .frame(width: 84, height: 84)
                if Phase == .Idle {
                    Circle()
                        .fill(Color.red)
                        .frame(width: 66, height: 66)
                } else {
                    RoundedRectangle(cornerRadius: 8)
                        .fill(Color.red.opacity(Phase == .Paused ? 0.5 : 1))
                        .frame(width: 34, height: 34)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Phase == .Idle ? "Aufnahme starten" : "Aufnahme beenden")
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

struct ActivityView: UIViewControllerRepresentable {
    let Items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: Items, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) { }
}

import AVFoundation
import Foundation
import Observation
import Speech
import WhisperKit

/// Wandelt Aufnahmen in Text um – wahlweise mit Apples eingebauter Erkennung oder mit Whisper.
/// Beide Verfahren arbeiten ausschließlich auf dem iPhone.
@MainActor
@Observable
final class TranscriptionService {
    enum ModelStateKind: Equatable {
        case NotLoaded
        case Downloading(Double)
        case Loading
        case Ready
        case Failed(String)
    }

    static let WhisperVariant = "large-v3-v20240930_626MB"
    private static let FolderKey = "WhisperModelFolder"

    private(set) var WhisperState: ModelStateKind = .NotLoaded
    /// Unveränderter Text der letzten Erkennung (zur Kontrolle der Diktierbefehle)
    var LastRawText = ""
    @ObservationIgnored private var WhisperPipe: WhisperKit?
    @ObservationIgnored private var WhisperTask: Task<Void, Error>?

    var IsWhisperDownloaded: Bool {
        guard let Path = UserDefaults.standard.string(forKey: Self.FolderKey) else { return false }
        return FileManager.default.fileExists(atPath: Path)
    }

    // MARK: Erkennung

    /// Prompt: der zuletzt geschriebene Text, damit Whisper Schreibweisen und Satzzusammenhang fortführt.
    /// Vocabulary: Fachbegriffe – bei Whisper als Prompt, bei Apple als Zusatzvokabular.
    func Transcribe(Url: URL, Engine: SpeechEngineKind, LanguageCode: String, Vocabulary: String = "", Prompt: String = "") async throws -> String {
        let Raw = try await TranscribeRaw(Url: Url, Engine: Engine, LanguageCode: LanguageCode, Vocabulary: Vocabulary, Prompt: Prompt)
        LastRawText = Raw
        return Raw
    }

    private func TranscribeRaw(Url: URL, Engine: SpeechEngineKind, LanguageCode: String, Vocabulary: String, Prompt: String) async throws -> String {
        switch Engine {
        case .Apple:
            return try await AppleSpeech.Transcribe(Url: Url, LanguageCode: LanguageCode, Vocabulary: AppSettings.VocabularyTerms(Vocabulary))
        case .Whisper:
            try await PrepareWhisper()
            guard let WhisperPipe else { throw AppError.Message("Das Whisper-Modell ist nicht geladen.") }
            // Prompt für Whisper: zuerst die Fachbegriffe (höchstens 150 Token),
            // dann das Ende des bisherigen Textes (höchstens 70 Token). Whisper erlaubt insgesamt 223 Token.
            var PromptTokens: [Int]?
            if let Tokenizer = WhisperPipe.tokenizer {
                let Special = Tokenizer.specialTokens.specialTokenBegin
                var Tokens: [Int] = []
                let Terms = Vocabulary.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
                if !Terms.isEmpty {
                    Tokens += Array(Tokenizer.encode(text: " " + Terms).filter { $0 < Special }.prefix(150))
                }
                if !Prompt.isEmpty {
                    Tokens += Array(Tokenizer.encode(text: " " + Prompt).filter { $0 < Special }.suffix(70))
                }
                PromptTokens = Tokens.isEmpty ? nil : Tokens
            }
            let Options = DecodingOptions(
                task: .transcribe,
                language: LanguageCode,
                temperatureFallbackCount: 3,
                skipSpecialTokens: true,
                withoutTimestamps: true,
                promptTokens: PromptTokens,
                chunkingStrategy: .vad
            )
            let Results = try await WhisperPipe.transcribe(audioPath: Url.path, decodeOptions: Options)
            let Text = Self.RemoveHallucinations(Self.Clean(Results.map { $0.text }.joined(separator: " ")))
            // Gibt Whisper bei Stille nur den Prompt wieder, wird das verworfen.
            if Text.count > 15 && Vocabulary.contains(Text.trimmingCharacters(in: CharacterSet(charactersIn: " ."))) { return "" }
            return Text
        }
    }

    // MARK: Whisper-Modell

    /// Lädt das Whisper-Modell herunter (einmalig) und bereitet es vor. Mehrfache Aufrufe warten auf denselben Vorgang.
    func PrepareWhisper() async throws {
        if WhisperPipe != nil { return }
        if let WhisperTask {
            try await WhisperTask.value
            return
        }
        let NewTask = Task { try await LoadWhisper() }
        WhisperTask = NewTask
        defer { WhisperTask = nil }
        try await NewTask.value
    }

    private func LoadWhisper() async throws {
        do {
            var FolderPath = UserDefaults.standard.string(forKey: Self.FolderKey)
            if FolderPath == nil || !FileManager.default.fileExists(atPath: FolderPath ?? "") {
                WhisperState = .Downloading(0)
                let Folder = try await WhisperKit.download(variant: Self.WhisperVariant, progressCallback: { [weak self] Progress in
                    let Fraction = Progress.fractionCompleted
                    Task { @MainActor in
                        guard let self else { return }
                        if case .Downloading = self.WhisperState { self.WhisperState = .Downloading(Fraction) }
                    }
                })
                FolderPath = Folder.path
                UserDefaults.standard.set(Folder.path, forKey: Self.FolderKey)
            }

            WhisperState = .Loading
            let Config = WhisperKitConfig(
                model: Self.WhisperVariant,
                modelFolder: FolderPath,
                verbose: false,
                prewarm: true,
                load: true,
                download: false
            )
            WhisperPipe = try await WhisperKit(Config)
            WhisperState = .Ready
        } catch {
            WhisperState = .Failed(error.localizedDescription)
            throw error
        }
    }

    /// Whisper erfindet bei Geräuschen gelegentlich typische Untertitel-Sätze – diese werden verworfen.
    private static func RemoveHallucinations(_ Value: String) -> String {
        let Lower = Value.lowercased()
        let Markers = ["untertitel", "amara.org", "copyright", "www.", "für funk"]
        return Markers.contains(where: { Lower.contains($0) }) ? "" : Value
    }

    private static func Clean(_ Value: String) -> String {
        var Output = Value
        while Output.contains("  ") { Output = Output.replacingOccurrences(of: "  ", with: " ") }
        return Output.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// Apples Spracherkennung ab iOS 26 (SpeechAnalyzer). Das Sprachmodell verwaltet iOS selbst.
enum AppleSpeech {
    static func ResolveLocale(_ LanguageCode: String) async throws -> Locale {
        let Identifier: String
        switch LanguageCode {
        case "en": Identifier = "en-US"
        case "fr": Identifier = "fr-FR"
        default: Identifier = "de-DE"
        }
        guard let SupportedLocale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: Identifier)) else {
            throw AppError.Message("Diese Sprache wird von der Apple-Spracherkennung nicht unterstützt.")
        }
        return SupportedLocale
    }

    /// Sprachmodell bei Bedarf einmalig von Apple installieren lassen.
    static func EnsureAssets(_ Module: SpeechTranscriber) async throws {
        if let Request = try await AssetInventory.assetInstallationRequest(supporting: [Module]) {
            try await Request.downloadAndInstall()
        }
    }

    /// Fachbegriffe als Zusatzvokabular übergeben, damit sie bevorzugt erkannt werden.
    static func ApplyVocabulary(_ Analyzer: SpeechAnalyzer, _ Terms: [String]) async {
        guard !Terms.isEmpty else { return }
        let Context = AnalysisContext()
        Context.contextualStrings[.general] = Terms
        try? await Analyzer.setContext(Context)
    }

    static func Transcribe(Url: URL, LanguageCode: String, Vocabulary: [String]) async throws -> String {
        let SupportedLocale = try await ResolveLocale(LanguageCode)
        let Module = SpeechTranscriber(locale: SupportedLocale, preset: .transcription)
        try await EnsureAssets(Module)

        let Analyzer = SpeechAnalyzer(modules: [Module])
        await ApplyVocabulary(Analyzer, Vocabulary)
        let AudioFile = try AVAudioFile(forReading: Url)

        let Collector = Task { () throws -> String in
            var Parts: [String] = []
            for try await Segment in Module.results {
                Parts.append(String(Segment.text.characters))
            }
            return Parts.joined(separator: " ")
        }

        if let LastSample = try await Analyzer.analyzeSequence(from: AudioFile) {
            try await Analyzer.finalizeAndFinish(through: LastSample)
        } else {
            await Analyzer.cancelAndFinishNow()
        }

        var Output = try await Collector.value
        while Output.contains("  ") { Output = Output.replacingOccurrences(of: "  ", with: " ") }
        return Output.trimmingCharacters(in: .whitespaces)
    }
}

/// Fortlaufende Apple-Erkennung: Das Audio wird während der Aufnahme direkt an SpeechAnalyzer gestreamt.
/// Apple erkennt selbst, wo ein Satzteil endet, und liefert den fertigen Text laufend – mit Satzzusammenhang über Pausen hinweg.
final class AppleLiveTranscriber: @unchecked Sendable {
    /// Fertig erkannter Text, wird auf dem Main-Thread aufgerufen.
    var OnText: ((String) -> Void)?
    var OnError: ((String) -> Void)?

    private let SourceFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16000, channels: 1, interleaved: false)!
    private var TargetFormat: AVAudioFormat?
    private var Converter: AVAudioConverter?
    private var Analyzer: SpeechAnalyzer?
    private var Continuation: AsyncStream<AnalyzerInput>.Continuation?
    private var ResultsTask: Task<Void, Never>?

    func Start(LanguageCode: String, Vocabulary: [String]) async throws {
        let SupportedLocale = try await AppleSpeech.ResolveLocale(LanguageCode)
        let Module = SpeechTranscriber(locale: SupportedLocale, preset: .transcription)
        try await AppleSpeech.EnsureAssets(Module)

        let NewAnalyzer = SpeechAnalyzer(modules: [Module])
        await AppleSpeech.ApplyVocabulary(NewAnalyzer, Vocabulary)

        let BestFormat = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [Module])
        if let BestFormat, BestFormat != SourceFormat {
            TargetFormat = BestFormat
            Converter = AVAudioConverter(from: SourceFormat, to: BestFormat)
        }

        let (Stream, NewContinuation) = AsyncStream.makeStream(of: AnalyzerInput.self)
        Continuation = NewContinuation
        Analyzer = NewAnalyzer

        ResultsTask = Task { [weak self] in
            do {
                for try await Segment in Module.results {
                    let Text = String(Segment.text.characters)
                    DispatchQueue.main.async { self?.OnText?(Text) }
                }
            } catch {
                let Message = error.localizedDescription
                DispatchQueue.main.async { self?.OnError?(Message) }
            }
        }

        try await NewAnalyzer.start(inputSequence: Stream)
    }

    /// Neue Audiodaten (16 kHz, mono) – wird von der Aufnahme fortlaufend aufgerufen.
    func Append(_ Samples: [Float]) {
        guard let Continuation, !Samples.isEmpty,
              let Buffer = AVAudioPCMBuffer(pcmFormat: SourceFormat, frameCapacity: AVAudioFrameCount(Samples.count)),
              let Channel = Buffer.floatChannelData?[0] else { return }
        Buffer.frameLength = AVAudioFrameCount(Samples.count)
        Samples.withUnsafeBufferPointer { Source in
            Channel.update(from: Source.baseAddress!, count: Samples.count)
        }

        guard let Converter, let TargetFormat else {
            Continuation.yield(AnalyzerInput(buffer: Buffer))
            return
        }
        let Capacity = AVAudioFrameCount(Double(Buffer.frameLength) * TargetFormat.sampleRate / SourceFormat.sampleRate + 64)
        guard let Output = AVAudioPCMBuffer(pcmFormat: TargetFormat, frameCapacity: Capacity) else { return }
        var Supplied = false
        var ConversionError: NSError?
        Converter.convert(to: Output, error: &ConversionError) { _, Status in
            if Supplied {
                Status.pointee = .noDataNow
                return nil
            }
            Supplied = true
            Status.pointee = .haveData
            return Buffer
        }
        if ConversionError == nil && Output.frameLength > 0 {
            Continuation.yield(AnalyzerInput(buffer: Output))
        }
    }

    /// Aufnahme beendet: restliches Audio auswerten und auf die letzten Ergebnisse warten.
    func Finish() async {
        Continuation?.finish()
        Continuation = nil
        try? await Analyzer?.finalizeAndFinishThroughEndOfInput()
        await ResultsTask?.value
        Analyzer = nil
    }
}

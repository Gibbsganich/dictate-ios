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
    func Transcribe(Url: URL, Engine: SpeechEngineKind, LanguageCode: String, Prompt: String = "") async throws -> String {
        let Raw = try await TranscribeRaw(Url: Url, Engine: Engine, LanguageCode: LanguageCode, Prompt: Prompt)
        LastRawText = Raw
        return Raw
    }

    private func TranscribeRaw(Url: URL, Engine: SpeechEngineKind, LanguageCode: String, Prompt: String) async throws -> String {
        switch Engine {
        case .Apple:
            return try await AppleSpeech.Transcribe(Url: Url, LanguageCode: LanguageCode)
        case .Whisper:
            try await PrepareWhisper()
            guard let WhisperPipe else { throw AppError.Message("Das Whisper-Modell ist nicht geladen.") }
            var PromptTokens: [Int]?
            if let Tokenizer = WhisperPipe.tokenizer, !Prompt.isEmpty {
                let Tokens = Tokenizer.encode(text: " " + Prompt)
                    .filter { $0 < Tokenizer.specialTokens.specialTokenBegin }
                PromptTokens = Array(Tokens.suffix(120))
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
            return Self.RemoveHallucinations(Self.Clean(Results.map { $0.text }.joined(separator: " ")))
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
    static func Transcribe(Url: URL, LanguageCode: String) async throws -> String {
        let Identifier: String
        switch LanguageCode {
        case "en": Identifier = "en-US"
        case "fr": Identifier = "fr-FR"
        default: Identifier = "de-DE"
        }

        guard let SupportedLocale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: Identifier)) else {
            throw AppError.Message("Diese Sprache wird von der Apple-Spracherkennung nicht unterstützt.")
        }

        let Module = SpeechTranscriber(locale: SupportedLocale, preset: .transcription)

        // Sprachmodell bei Bedarf einmalig von Apple installieren lassen
        if let Request = try await AssetInventory.assetInstallationRequest(supporting: [Module]) {
            try await Request.downloadAndInstall()
        }

        let Analyzer = SpeechAnalyzer(modules: [Module])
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

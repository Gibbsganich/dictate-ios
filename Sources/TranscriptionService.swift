import AVFoundation
import Foundation
import Observation
import Speech

/// Wandelt Aufnahmen mit der Apple-Spracherkennung in Text um – ausschließlich auf dem iPhone.
@MainActor
@Observable
final class TranscriptionService {
    /// Unveränderter Text der letzten Erkennung (zur Kontrolle der Diktierbefehle)
    var LastRawText = ""

    init() {
        Self.RemoveOldWhisperFiles()
    }

    /// Vocabulary: Fachbegriffe als Zusatzvokabular für die Apple-Spracherkennung.
    func Transcribe(Url: URL, LanguageCode: String, Vocabulary: String = "") async throws -> String {
        let Raw = try await AppleSpeech.Transcribe(
            Url: Url, LanguageCode: LanguageCode, Vocabulary: AppSettings.VocabularyTerms(Vocabulary)
        )
        LastRawText = Raw
        return Raw
    }

    /// Frühere Versionen konnten ein Whisper-Modell (ca. 630 MB) laden – das wird nicht mehr gebraucht und gelöscht.
    private static func RemoveOldWhisperFiles() {
        let Folder = URL.documentsDirectory.appending(path: "huggingface", directoryHint: .isDirectory)
        if FileManager.default.fileExists(atPath: Folder.path) {
            try? FileManager.default.removeItem(at: Folder)
        }
        UserDefaults.standard.removeObject(forKey: "WhisperModelFolder")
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

    /// Duration und OnProgress: für die Fortschrittsanzeige bei langen Dateien (0…1).
    static func Transcribe(
        Url: URL, LanguageCode: String, Vocabulary: [String],
        Duration: Double = 0, OnProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> String {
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
                if let OnProgress, Duration > 0 {
                    OnProgress(min(1, Segment.range.end.seconds / Duration))
                }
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

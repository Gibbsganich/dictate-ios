import AVFoundation
import Foundation
import ImageIO
import PDFKit
import UIKit
import UniformTypeIdentifiers
import Vision

/// Art einer übergebenen Datei.
enum FileKind {
    case Audio
    case Video
    case Image
    case Pdf

    /// Ermittelt die Art anhand der Dateiendung; nil = wird nicht unterstützt.
    static func Detect(_ Url: URL) -> FileKind? {
        guard let FileType = UTType(filenameExtension: Url.pathExtension.lowercased()) else { return nil }
        if FileType.conforms(to: .pdf) { return .Pdf }
        if FileType.conforms(to: .image) { return .Image }
        if FileType.conforms(to: .movie) || FileType.conforms(to: .video) { return .Video }
        if FileType.conforms(to: .audio) { return .Audio }
        if FileType.conforms(to: .audiovisualContent) { return .Video }
        return nil
    }

    /// Ton wird mit der Spracherkennung umgewandelt, Bilder und PDFs mit der Texterkennung.
    var IsSpeech: Bool { self == .Audio || self == .Video }
}

/// Ergebnis der Erkennung einer Datei.
struct FileTranscript {
    let Text: String
    let Kind: FileKind
}

/// Wandelt Audio, Video, Bilder und PDFs in Text um – alles auf dem iPhone, ohne Internet.
enum FileTranscriber {
    /// OnProgress: Fortschritt 0…1. OnStage: kurzer Text für die Statuszeile.
    static func Transcribe(
        Url: URL,
        LanguageCode: String,
        Vocabulary: [String],
        OnStage: @escaping @Sendable (String) -> Void,
        OnProgress: @escaping @Sendable (Double) -> Void
    ) async throws -> FileTranscript {
        guard let Kind = FileKind.Detect(Url) else {
            throw AppError.Message("Dieses Dateiformat wird nicht unterstützt („.\(Url.pathExtension)“). Möglich sind Audio, Video, Bilder und PDF.")
        }
        let Text: String
        switch Kind {
        case .Audio, .Video:
            OnStage("Tonspur wird gelesen …")
            let Extracted = try await ExtractAudio(From: Url)
            defer { try? FileManager.default.removeItem(at: Extracted.Url) }
            OnStage("Sprache wird erkannt …")
            Text = try await AppleSpeech.Transcribe(
                Url: Extracted.Url, LanguageCode: LanguageCode, Vocabulary: Vocabulary,
                Duration: Extracted.Duration, OnProgress: OnProgress
            )
        case .Image:
            OnStage("Text im Bild wird erkannt …")
            guard let Image = LoadImage(Url) else {
                throw AppError.Message("Das Bild konnte nicht geöffnet werden.")
            }
            Text = try RecognizeText(Image)
            OnProgress(1)
        case .Pdf:
            OnStage("PDF wird gelesen …")
            Text = try ReadPdf(Url, OnProgress: OnProgress)
        }
        let Trimmed = Text.trimmingCharacters(in: .whitespacesAndNewlines)
        if Trimmed.isEmpty {
            throw AppError.Message(Kind.IsSpeech
                ? "In der Datei wurde keine Sprache erkannt."
                : "In der Datei wurde kein Text gefunden.")
        }
        return FileTranscript(Text: Trimmed, Kind: Kind)
    }

    // MARK: Audio und Video

    /// Liest die Tonspur (auch aus Videos) und speichert sie als WAV-Datei (16 kHz, mono) für die Spracherkennung.
    static func ExtractAudio(From Source: URL) async throws -> (Url: URL, Duration: Double) {
        let Asset = AVURLAsset(url: Source)
        let Tracks: [AVAssetTrack]
        do {
            Tracks = try await Asset.loadTracks(withMediaType: .audio)
        } catch {
            throw AppError.Message("Die Datei konnte nicht gelesen werden. Möglicherweise wird das Format von iOS nicht unterstützt.")
        }
        guard let Track = Tracks.first else {
            throw AppError.Message("Die Datei enthält keine Tonspur.")
        }
        let Duration = (try? await Asset.load(.duration).seconds) ?? 0

        let Target = FileManager.default.temporaryDirectory.appending(path: "Ton_\(UUID().uuidString).wav")
        let Settings: [String: Any] = [
            AVFormatIDKey: Int(kAudioFormatLinearPCM),
            AVSampleRateKey: 16000,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false
        ]

        let Reader = try AVAssetReader(asset: Asset)
        let Output = AVAssetReaderTrackOutput(track: Track, outputSettings: Settings)
        Output.alwaysCopiesSampleData = false
        guard Reader.canAdd(Output) else {
            throw AppError.Message("Die Tonspur kann nicht gelesen werden.")
        }
        Reader.add(Output)
        guard Reader.startReading() else {
            throw AppError.Message("Die Tonspur kann nicht gelesen werden: \(Reader.error?.localizedDescription ?? "unbekannter Fehler")")
        }

        do {
            let File = try AVAudioFile(forWriting: Target, settings: Settings, commonFormat: .pcmFormatInt16, interleaved: true)
            while let Sample = Output.copyNextSampleBuffer() {
                guard let Block = CMSampleBufferGetDataBuffer(Sample) else { continue }
                let Length = CMBlockBufferGetDataLength(Block)
                let Frames = Length / MemoryLayout<Int16>.size
                guard Frames > 0,
                      let Buffer = AVAudioPCMBuffer(pcmFormat: File.processingFormat, frameCapacity: AVAudioFrameCount(Frames)),
                      let Channel = Buffer.int16ChannelData?[0] else { continue }
                CMBlockBufferCopyDataBytes(Block, atOffset: 0, dataLength: Frames * MemoryLayout<Int16>.size, destination: Channel)
                Buffer.frameLength = AVAudioFrameCount(Frames)
                try File.write(from: Buffer)
            }
        } catch {
            try? FileManager.default.removeItem(at: Target)
            throw error
        }

        if Reader.status == .failed {
            try? FileManager.default.removeItem(at: Target)
            throw AppError.Message("Fehler beim Lesen der Tonspur: \(Reader.error?.localizedDescription ?? "unbekannt")")
        }
        return (Target, Duration)
    }

    // MARK: Bilder

    /// Lädt ein Bild richtig gedreht und auf höchstens 4096 Pixel verkleinert (spart Speicher bei großen Fotos).
    static func LoadImage(_ Url: URL) -> CGImage? {
        guard let Source = CGImageSourceCreateWithURL(Url as CFURL, nil) else { return nil }
        let Options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 4096
        ]
        return CGImageSourceCreateThumbnailAtIndex(Source, 0, Options as CFDictionary)
    }

    /// Texterkennung (dieselbe Technik wie „Live Text“). Zeilen eines Absatzes werden zusammengefügt.
    static func RecognizeText(_ Image: CGImage) throws -> String {
        let Request = VNRecognizeTextRequest()
        Request.recognitionLevel = .accurate
        Request.usesLanguageCorrection = true
        Request.recognitionLanguages = ["de-DE", "en-US", "fr-FR"]

        let Handler = VNImageRequestHandler(cgImage: Image, options: [:])
        try Handler.perform([Request])

        let Lines: [(Text: String, Box: CGRect)] = (Request.results ?? []).compactMap { Observation in
            guard let Candidate = Observation.topCandidates(1).first else { return nil }
            return (Candidate.string, Observation.boundingBox)
        }
        return JoinLines(Lines)
    }

    /// Fügt erkannte Zeilen zu Absätzen zusammen:
    /// großer Abstand → neuer Absatz; kurze Zeile (Adresse, Aufzählung) → Zeilenumbruch; sonst Leerzeichen.
    static func JoinLines(_ Lines: [(Text: String, Box: CGRect)]) -> String {
        guard !Lines.isEmpty else { return "" }
        let WidestLine = Lines.map(\.Box.width).max() ?? 1
        var Output = Lines[0].Text
        for Index in 1..<Lines.count {
            let Previous = Lines[Index - 1]
            let Current = Lines[Index]
            // Koordinaten von Vision: Ursprung unten links, Werte 0…1
            let Gap = Previous.Box.minY - Current.Box.maxY
            let LineHeight = max(Previous.Box.height, 0.001)

            if Gap > LineHeight * 1.0 || Gap < -LineHeight {
                // großer Abstand oder Sprung (neue Spalte) → neuer Absatz
                Output += "\n\n" + Current.Text
            } else if Previous.Box.width < WidestLine * 0.6 {
                Output += "\n" + Current.Text
            } else if Output.hasSuffix("-"), let First = Current.Text.first, First.isLowercase {
                // Silbentrennung am Zeilenende entfernen: „Verwal-“ + „tungsgericht“
                Output.removeLast()
                Output += Current.Text
            } else {
                Output += " " + Current.Text
            }
        }
        return Output
    }

    // MARK: PDF

    /// Digitale PDFs: Text direkt übernehmen. Gescannte Seiten (ohne Text): Seite als Bild durch die Texterkennung.
    static func ReadPdf(_ Url: URL, OnProgress: @Sendable (Double) -> Void) throws -> String {
        guard let Document = PDFDocument(url: Url) else {
            throw AppError.Message("Das PDF konnte nicht geöffnet werden.")
        }
        if Document.isLocked {
            throw AppError.Message("Das PDF ist mit einem Kennwort geschützt.")
        }
        let PageCount = Document.pageCount
        var Pages: [String] = []
        for Index in 0..<PageCount {
            try autoreleasepool {
                guard let Page = Document.page(at: Index) else { return }
                let Embedded = Page.string ?? ""
                let Letters = Embedded.filter { $0.isLetter || $0.isNumber }.count
                if Letters >= 30 {
                    Pages.append(Embedded.trimmingCharacters(in: .whitespacesAndNewlines))
                } else {
                    // Gescannte Seite: als Bild rendern (ca. 200 dpi) und Text erkennen
                    let Bounds = Page.bounds(for: .mediaBox)
                    let Scale = min(2.8, 3000 / max(Bounds.width, Bounds.height, 1))
                    let Size = CGSize(width: Bounds.width * Scale, height: Bounds.height * Scale)
                    if let Image = Page.thumbnail(of: Size, for: .mediaBox).cgImage {
                        let Recognized = try RecognizeText(Image)
                        if !Recognized.isEmpty { Pages.append(Recognized) }
                    }
                }
            }
            OnProgress(Double(Index + 1) / Double(max(PageCount, 1)))
        }
        return Pages.joined(separator: "\n\n")
    }
}

/// Übergebene Dateien werden in einen eigenen temporären Ordner kopiert und nach der Erkennung gelöscht.
enum IncomingFiles {
    static func CopyToTemp(_ Source: URL) throws -> URL {
        let Accessing = Source.startAccessingSecurityScopedResource()
        defer { if Accessing { Source.stopAccessingSecurityScopedResource() } }

        let Folder = FileManager.default.temporaryDirectory
            .appending(path: "Import_\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: Folder, withIntermediateDirectories: true)
        let Target = Folder.appending(path: Source.lastPathComponent)
        try FileManager.default.copyItem(at: Source, to: Target)

        // Von iOS in den „Inbox“-Ordner der App gelegte Kopien gleich entfernen
        if Source.path.contains("/Documents/Inbox/") {
            try? FileManager.default.removeItem(at: Source)
        }
        return Target
    }

    /// Speichert Daten (z. B. ein Foto aus der Mediathek) als temporäre Datei.
    static func Save(_ Data: Data, Extension: String) throws -> URL {
        let Folder = FileManager.default.temporaryDirectory
            .appending(path: "Import_\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: Folder, withIntermediateDirectories: true)
        let Target = Folder.appending(path: "Foto.\(Extension)")
        try Data.write(to: Target)
        return Target
    }

    /// Löscht die temporäre Kopie samt Ordner.
    static func Remove(_ Url: URL) {
        let Folder = Url.deletingLastPathComponent()
        if Folder.lastPathComponent.hasPrefix("Import_") {
            try? FileManager.default.removeItem(at: Folder)
        } else {
            try? FileManager.default.removeItem(at: Url)
        }
    }
}

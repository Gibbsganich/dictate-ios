import AVFoundation
import Foundation
import Security

/// Fehler mit verständlicher deutscher Meldung.
enum AppError: LocalizedError {
    case Message(String)

    var errorDescription: String? {
        switch self {
        case .Message(let Text): return Text
        }
    }
}

enum AppInfo {
    static var Version: String {
        let Short = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        let Build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"
        return "\(Short) (\(Build))"
    }
}

enum Formatting {
    /// Zeitstempel für Dateinamen, z. B. 2026-12-05_14-30-12
    static func Stamp(_ Value: Date = Date()) -> String {
        let Formatter = DateFormatter()
        Formatter.locale = Locale(identifier: "en_US_POSIX")
        Formatter.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        return Formatter.string(from: Value)
    }

    /// Anzeige mm:ss
    static func Clock(_ Seconds: TimeInterval) -> String {
        let Total = max(0, Int(Seconds))
        return String(format: "%02d:%02d", Total / 60, Total % 60)
    }

    /// Dateiname für Teilen und Upload, mit Akte z. B. „Diktat_2026-12-11_08-30-12 10000-26 BMW.txt“
    static func FileName(CaseFile: String? = nil) -> String {
        guard let CaseFile, !CaseFile.trimmingCharacters(in: .whitespaces).isEmpty else {
            return "Diktat_\(Stamp()).txt"
        }
        return "Diktat_\(Stamp()) \(SafeFileName(CaseFile)).txt"
    }

    /// Entfernt Zeichen, die in Dateinamen nicht erlaubt sind (wie in der Notizen-App).
    static func SafeFileName(_ Value: String) -> String {
        let Invalid = CharacterSet(charactersIn: "/\\:?%*|\"<>")
        let Cleaned = Value.components(separatedBy: Invalid).joined(separator: "-")
            .trimmingCharacters(in: .whitespaces)
        return Cleaned.isEmpty ? "Diktat" : Cleaned
    }
}

/// Aufnahmen, die noch nicht in Text umgewandelt wurden. Sie bleiben gespeichert,
/// bis die Erkennung erfolgreich war, damit bei einem Absturz nichts verloren geht.
enum PendingStore {
    static var Folder: URL {
        let Url = URL.documentsDirectory.appending(path: "Pending", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: Url, withIntermediateDirectories: true)
        return Url
    }

    private static var Counter = 0

    /// Speichert einen Sprachabschnitt (16 kHz, mono) als WAV-Datei, bis er erkannt wurde.
    static func SaveSegment(_ Samples: [Float]) throws -> URL {
        Counter += 1
        let Url = Folder.appending(path: "Abschnitt_\(Formatting.Stamp())_\(String(format: "%04d", Counter)).wav")
        let FileSettings: [String: Any] = [
            AVFormatIDKey: Int(kAudioFormatLinearPCM),
            AVSampleRateKey: 16000,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false
        ]
        do {
            let File = try AVAudioFile(forWriting: Url, settings: FileSettings, commonFormat: .pcmFormatFloat32, interleaved: false)
            guard let Buffer = AVAudioPCMBuffer(pcmFormat: File.processingFormat, frameCapacity: AVAudioFrameCount(Samples.count)),
                  let Channel = Buffer.floatChannelData?[0] else {
                throw AppError.Message("Audiopuffer konnte nicht angelegt werden.")
            }
            Buffer.frameLength = AVAudioFrameCount(Samples.count)
            Samples.withUnsafeBufferPointer { Source in
                Channel.update(from: Source.baseAddress!, count: Samples.count)
            }
            try File.write(from: Buffer)
        }
        return Url
    }

    static func All() -> [URL] {
        let Files = (try? FileManager.default.contentsOfDirectory(at: Folder, includingPropertiesForKeys: nil)) ?? []
        return Files
            .filter { ["wav", "m4a"].contains($0.pathExtension.lowercased()) }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    static func Remove(_ Url: URL) {
        try? FileManager.default.removeItem(at: Url)
    }
}

/// Speichert Passwörter im Schlüsselbund statt in den normalen Einstellungen.
enum KeychainStore {
    private static let Service = "Dictate"

    private static func BaseQuery(_ Key: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Service,
            kSecAttrAccount as String: Key
        ]
    }

    static func Save(_ Value: String, Key: String) {
        SecItemDelete(BaseQuery(Key) as CFDictionary)
        UserDefaults.standard.removeObject(forKey: "Fallback." + Key)
        guard !Value.isEmpty else { return }
        var Query = BaseQuery(Key)
        Query[kSecValueData as String] = Data(Value.utf8)
        Query[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        if SecItemAdd(Query as CFDictionary, nil) != errSecSuccess {
            // Falls der Schlüsselbund nicht verfügbar ist (z. B. bei bestimmten Signaturen)
            UserDefaults.standard.set(Value, forKey: "Fallback." + Key)
        }
    }

    static func Load(_ Key: String) -> String {
        var Query = BaseQuery(Key)
        Query[kSecReturnData as String] = true
        Query[kSecMatchLimit as String] = kSecMatchLimitOne
        var Item: CFTypeRef?
        if SecItemCopyMatching(Query as CFDictionary, &Item) == errSecSuccess, let Data = Item as? Data {
            return String(decoding: Data, as: UTF8.self)
        }
        return UserDefaults.standard.string(forKey: "Fallback." + Key) ?? ""
    }
}

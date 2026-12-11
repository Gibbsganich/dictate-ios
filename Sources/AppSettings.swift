import Foundation
import Observation

enum SpeechEngineKind: String, CaseIterable, Identifiable {
    case Apple
    case Whisper

    var id: String { rawValue }

    var DisplayName: String {
        switch self {
        case .Apple: return "Apple-Spracherkennung"
        case .Whisper: return "Whisper Large v3 Turbo"
        }
    }
}

enum NextcloudModeKind: String, CaseIterable, Identifiable {
    case Share
    case User

    var id: String { rawValue }

    var DisplayName: String {
        switch self {
        case .Share: return "Öffentlicher Upload-Link"
        case .User: return "Benutzerkonto"
        }
    }
}

/// Alle Einstellungen der App. Werden automatisch gespeichert, Passwörter im Schlüsselbund.
@MainActor
@Observable
final class AppSettings {
    static let DefaultReplacements = """
    neuer Absatz => \\n\\n
    neue Zeile => \\n
    Doppelpunkt => :
    Semikolon => ;
    Klammer auf => (
    Klammer zu => )
    """

    static let DefaultVocabulary = """
    Verwaltungsgericht, Verwaltungsgerichtshof, Oberverwaltungsgericht, Bundesverwaltungsgericht, Bundesverfassungsgericht, \
    Normenkontrollantrag, Bebauungsplan, Flächennutzungsplan, Baugenehmigung, Planfeststellungsbeschluss, \
    Widerspruchsbescheid, Anfechtungsklage, Verpflichtungsklage, einstweiliger Rechtsschutz, aufschiebende Wirkung, \
    Antragstellerin, Antragsgegnerin, Beigeladene, Prozessbevollmächtigte, Vergabekammer, \
    VwGO, VwVfG, BauGB, BauNVO, BImSchG, UVPG, GWB, GG, \
    § 47 Abs. 1 Nr. 1 VwGO, § 80 Abs. 5 VwGO, Art. 14 Abs. 1 GG, Rn., Az., i. V. m., gem., ggf.
    """

    /// Zerlegt die Fachbegriffe (durch Komma, Semikolon oder Zeilenumbruch getrennt) für die Apple-Erkennung.
    static func VocabularyTerms(_ Source: String) -> [String] {
        Source
            .components(separatedBy: CharacterSet(charactersIn: ",;\n"))
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    @ObservationIgnored private let Store = UserDefaults.standard

    var Engine: SpeechEngineKind { didSet { Store.set(Engine.rawValue, forKey: "Engine") } }
    var LanguageCode: String { didSet { Store.set(LanguageCode, forKey: "LanguageCode") } }
    var Replacements: String { didSet { Store.set(Replacements, forKey: "Replacements") } }
    var EmailAddress: String { didSet { Store.set(EmailAddress, forKey: "EmailAddress") } }
    var EmailSubject: String { didSet { Store.set(EmailSubject, forKey: "EmailSubject") } }
    var NextcloudMode: NextcloudModeKind { didSet { Store.set(NextcloudMode.rawValue, forKey: "NextcloudMode") } }
    var ShareLink: String { didSet { Store.set(ShareLink, forKey: "ShareLink") } }
    var SharePassword: String { didSet { KeychainStore.Save(SharePassword, Key: "SharePassword") } }
    var NextcloudUrl: String { didSet { Store.set(NextcloudUrl, forKey: "NextcloudUrl") } }
    var NextcloudUser: String { didSet { Store.set(NextcloudUser, forKey: "NextcloudUser") } }
    var NextcloudPassword: String { didSet { KeychainStore.Save(NextcloudPassword, Key: "NextcloudPassword") } }
    var SilenceSeconds: Double { didSet { Store.set(SilenceSeconds, forKey: "SilenceSeconds") } }
    var ContinuousRecognition: Bool { didSet { Store.set(ContinuousRecognition, forKey: "ContinuousRecognition") } }
    var Vocabulary: String { didSet { Store.set(Vocabulary, forKey: "Vocabulary") } }
    /// Zuletzt verwendete Akten, die neueste zuerst.
    var RecentCaseFiles: [String] { didSet { Store.set(RecentCaseFiles, forKey: "RecentCaseFiles") } }
    /// Akte des aktuellen Diktats, z. B. „10000/26 BMW“
    var CurrentCaseFile: String? { didSet { Store.set(CurrentCaseFile, forKey: "CurrentCaseFile") } }
    var ClearAfterUpload: Bool { didSet { Store.set(ClearAfterUpload, forKey: "ClearAfterUpload") } }

    init() {
        let Defaults = UserDefaults.standard
        Engine = SpeechEngineKind(rawValue: Defaults.string(forKey: "Engine") ?? "") ?? .Apple
        LanguageCode = Defaults.string(forKey: "LanguageCode") ?? "de"
        Replacements = Defaults.string(forKey: "Replacements") ?? AppSettings.DefaultReplacements
        EmailAddress = Defaults.string(forKey: "EmailAddress") ?? ""
        EmailSubject = Defaults.string(forKey: "EmailSubject") ?? "Diktat"
        NextcloudMode = NextcloudModeKind(rawValue: Defaults.string(forKey: "NextcloudMode") ?? "") ?? .Share
        ShareLink = Defaults.string(forKey: "ShareLink") ?? ""
        SharePassword = KeychainStore.Load("SharePassword")
        NextcloudUrl = Defaults.string(forKey: "NextcloudUrl") ?? ""
        NextcloudUser = Defaults.string(forKey: "NextcloudUser") ?? ""
        NextcloudPassword = KeychainStore.Load("NextcloudPassword")
        SilenceSeconds = Defaults.object(forKey: "SilenceSeconds") as? Double ?? 0.8
        ContinuousRecognition = Defaults.object(forKey: "ContinuousRecognition") as? Bool ?? true
        Vocabulary = Defaults.string(forKey: "Vocabulary") ?? AppSettings.DefaultVocabulary
        RecentCaseFiles = Defaults.stringArray(forKey: "RecentCaseFiles") ?? []
        CurrentCaseFile = Defaults.string(forKey: "CurrentCaseFile")
        ClearAfterUpload = Defaults.bool(forKey: "ClearAfterUpload")
    }

    /// Setzt eine Akte an den Anfang der Liste (neu oder zuletzt verwendet).
    func UseCaseFile(_ Name: String) {
        let Trimmed = Name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !Trimmed.isEmpty else { return }
        var List = RecentCaseFiles.filter { $0.caseInsensitiveCompare(Trimmed) != .orderedSame }
        List.insert(Trimmed, at: 0)
        RecentCaseFiles = Array(List.prefix(200))
    }

    func RemoveCaseFile(_ Name: String) {
        RecentCaseFiles.removeAll { $0 == Name }
    }
}

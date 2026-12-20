import Foundation

/// Gemeinsame, persönliche Aktenliste über iCloud.
///
/// Alle Apps mit derselben iCloud-Kennung (MeetingNote, Dictate, …) lesen und schreiben dieselbe Liste
/// im iCloud-Schlüssel-Wert-Speicher. Apple gleicht sie automatisch zwischen allen Geräten mit derselben
/// Apple-ID ab. Eine Kopie liegt zusätzlich auf dem Gerät, damit die Liste auch ohne Netz funktioniert.
///
/// Diese Datei ist in allen Apps identisch – Änderungen bitte in jede App übernehmen.
@MainActor
final class CaseFileCloud {
    /// Ein Eintrag der Liste. „Used“ = zuletzt verwendet, „Deleted“ = zuletzt aus der Liste entfernt.
    struct Record: Codable {
        var Name: String
        var Used: Date
        var Deleted: Date?

        /// Ein Eintrag ist sichtbar, wenn er nach dem letzten Entfernen erneut verwendet wurde.
        var IsActive: Bool {
            guard let Deleted else { return true }
            return Used > Deleted
        }
    }

    private static let Key = "CaseFiles.v1"
    private static let MaxActive = 300
    private static let KeepDeletedDays: Double = 180

    private let Local = UserDefaults.standard
    private let Cloud = NSUbiquitousKeyValueStore.default
    private var Records: [String: Record] = [:]      // Schlüssel: Name in Kleinbuchstaben
    private var Observer: NSObjectProtocol?

    /// Wird aufgerufen, wenn sich die Liste durch ein anderes Gerät oder eine andere App geändert hat.
    var OnChange: (([String]) -> Void)?

    /// Sichtbare Akten, zuletzt verwendete zuerst.
    var Names: [String] {
        Records.values
            .filter(\.IsActive)
            .sorted { $0.Used > $1.Used }
            .map(\.Name)
    }

    /// - Parameter Legacy: bisherige Liste der App (neueste zuerst); wird beim ersten Start übernommen.
    init(Legacy: [String]) {
        if let Saved = CaseFileCloud.Decode(Local.data(forKey: CaseFileCloud.Key)) {
            Merge(Saved)
        } else {
            // Erste Verwendung: bisherige Liste übernehmen, Reihenfolge über abgestufte Zeitstempel erhalten
            let Now = Date()
            for (Index, Name) in Legacy.enumerated() {
                Merge([Record(Name: Name, Used: Now.addingTimeInterval(-Double(Index)), Deleted: nil)])
            }
        }
        if let Remote = CaseFileCloud.Decode(Cloud.data(forKey: CaseFileCloud.Key)) {
            Merge(Remote)
        }
        Save()

        Observer = NotificationCenter.default.addObserver(
            forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification,
            object: Cloud,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.CloudChanged() }
        }
        Cloud.synchronize()
    }

    /// Akte verwenden: neu anlegen oder an den Anfang der Liste setzen.
    func Use(_ Name: String) {
        let Trimmed = Name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !Trimmed.isEmpty else { return }
        let Key = Trimmed.lowercased()
        var Entry = Records[Key] ?? Record(Name: Trimmed, Used: Date(), Deleted: nil)
        Entry.Name = Trimmed
        Entry.Used = Date()
        Records[Key] = Entry
        Save()
    }

    /// Akte aus der Liste entfernen (auf allen Geräten).
    func Remove(_ Name: String) {
        let Key = Name.lowercased()
        guard var Entry = Records[Key] else { return }
        Entry.Deleted = Date()
        Records[Key] = Entry
        Save()
    }

    private func CloudChanged() {
        guard let Remote = CaseFileCloud.Decode(Cloud.data(forKey: CaseFileCloud.Key)) else { return }
        Merge(Remote)
        Save()
        OnChange?(Names)
    }

    /// Führt Einträge zusammen: jeweils der späteste Zeitpunkt für „verwendet“ und „entfernt“ gilt.
    private func Merge(_ Incoming: [Record]) {
        for Item in Incoming {
            let Key = Item.Name.lowercased()
            guard var Existing = Records[Key] else {
                Records[Key] = Item
                continue
            }
            if Item.Used > Existing.Used {
                Existing.Used = Item.Used
                Existing.Name = Item.Name
            }
            if let Deleted = Item.Deleted, Deleted > (Existing.Deleted ?? .distantPast) {
                Existing.Deleted = Deleted
            }
            Records[Key] = Existing
        }
    }

    private func Save() {
        // Lange entfernte Einträge vergessen und die Liste begrenzen
        let Limit = Date().addingTimeInterval(-CaseFileCloud.KeepDeletedDays * 86_400)
        Records = Records.filter { $0.value.IsActive || ($0.value.Deleted ?? .distantPast) > Limit }
        let Active = Records.values.filter(\.IsActive).sorted { $0.Used > $1.Used }
        for Old in Active.dropFirst(CaseFileCloud.MaxActive) {
            Records.removeValue(forKey: Old.Name.lowercased())
        }

        guard let Bytes = try? JSONEncoder().encode(Array(Records.values)) else { return }
        Local.set(Bytes, forKey: CaseFileCloud.Key)
        Cloud.set(Bytes, forKey: CaseFileCloud.Key)
    }

    private static func Decode(_ Bytes: Data?) -> [Record]? {
        guard let Bytes else { return nil }
        return try? JSONDecoder().decode([Record].self, from: Bytes)
    }
}

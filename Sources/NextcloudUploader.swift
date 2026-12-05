import Foundation

/// Lädt den Text als .txt-Datei per WebDAV in die Nextcloud.
/// Eine native App braucht – anders als die Web-App – keine CORS-Freigabe am Server.
@MainActor
enum NextcloudUploader {
    static func Upload(Text Content: String, FileName: String, Prefs: AppSettings) async throws {
        var Request: URLRequest
        var TargetFolder = ""

        switch Prefs.NextcloudMode {
        case .Share:
            guard let Share = ParseShareLink(Prefs.ShareLink),
                  let Url = URL(string: Share.Base + "/public.php/webdav/" + Encode(FileName)) else {
                throw AppError.Message("Bitte in den Einstellungen einen gültigen Freigabe-Link eintragen.")
            }
            Request = URLRequest(url: Url)
            Request.setValue(BasicAuth(Share.Token, Prefs.SharePassword), forHTTPHeaderField: "Authorization")
            Request.setValue("XMLHttpRequest", forHTTPHeaderField: "X-Requested-With")

        case .User:
            // Feld „Server“ enthält immer die vollständige WebDAV-Adresse des Zielordners,
            // z. B. https://cloud.kanzlei.de/remote.php/dav/files/Name/Ordner
            let FolderUrl = Prefs.NextcloudUrl.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            guard !FolderUrl.isEmpty, !Prefs.NextcloudUser.isEmpty, !Prefs.NextcloudPassword.isEmpty else {
                throw AppError.Message("Bitte in den Einstellungen die Ordner-Adresse, den Benutzer und das App-Passwort eintragen.")
            }
            TargetFolder = FolderUrl
            guard FolderUrl.lowercased().hasPrefix("http"), let Url = URL(string: FolderUrl + "/" + Encode(FileName)) else {
                throw AppError.Message("Die Ordner-Adresse ist ungültig. Sie muss mit https:// beginnen.")
            }
            Request = URLRequest(url: Url)
            Request.setValue(BasicAuth(Prefs.NextcloudUser, Prefs.NextcloudPassword), forHTTPHeaderField: "Authorization")
        }

        Request.httpMethod = "PUT"
        Request.setValue("text/plain; charset=utf-8", forHTTPHeaderField: "Content-Type")
        Request.httpBody = Data(Content.utf8)
        Request.timeoutInterval = 30

        let Response: URLResponse
        do {
            (_, Response) = try await URLSession.shared.data(for: Request)
        } catch {
            throw AppError.Message("Server nicht erreichbar: \(error.localizedDescription)")
        }

        guard let Http = Response as? HTTPURLResponse else {
            throw AppError.Message("Unerwartete Antwort vom Server.")
        }
        switch Http.statusCode {
        case 200..<300:
            return
        case 401, 403:
            throw AppError.Message("Zugangsdaten abgelehnt oder die Freigabe erlaubt kein Hochladen.")
        case 404, 409:
            throw AppError.Message("Zielordner nicht gefunden:\n\(TargetFolder.isEmpty ? Prefs.ShareLink : TargetFolder)")
        default:
            throw AppError.Message("Der Server meldet Fehler \(Http.statusCode).")
        }
    }

    /// Zerlegt https://cloud.example.de/s/AbCd123 in Server-Adresse und Freigabe-Token.
    static func ParseShareLink(_ Link: String) -> (Base: String, Token: String)? {
        let Trimmed = Link.trimmingCharacters(in: .whitespaces)
        let Pattern = "^(https?://.+?)(?:/index\\.php)?/s/([A-Za-z0-9]+)"
        guard let Regex = try? NSRegularExpression(pattern: Pattern),
              let Match = Regex.firstMatch(in: Trimmed, range: NSRange(Trimmed.startIndex..., in: Trimmed)),
              let BaseRange = Range(Match.range(at: 1), in: Trimmed),
              let TokenRange = Range(Match.range(at: 2), in: Trimmed) else { return nil }
        return (String(Trimmed[BaseRange]), String(Trimmed[TokenRange]))
    }

    private static func Encode(_ Value: String) -> String {
        var Allowed = CharacterSet.urlPathAllowed
        Allowed.remove(charactersIn: "/")
        return Value.addingPercentEncoding(withAllowedCharacters: Allowed) ?? Value
    }

    private static func BasicAuth(_ User: String, _ Password: String) -> String {
        "Basic " + Data("\(User):\(Password)".utf8).base64EncodedString()
    }
}

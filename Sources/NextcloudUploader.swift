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
            let Base = Prefs.NextcloudUrl.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            guard !Base.isEmpty, !Prefs.NextcloudUser.isEmpty, !Prefs.NextcloudPassword.isEmpty else {
                throw AppError.Message("Bitte in den Einstellungen Server, Benutzer und App-Passwort eintragen.")
            }
            let FolderInput = Prefs.NextcloudFolder.trimmingCharacters(in: .whitespaces)
            let FolderUrl: String
            if Base.contains("/remote.php/") {
                // Vollständige WebDAV-Adresse des Zielordners im Feld „Server“
                FolderUrl = Base
            } else if FolderInput.lowercased().hasPrefix("http") {
                // Vollständige WebDAV-Adresse im Feld „Zielordner“
                FolderUrl = FolderInput.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            } else {
                let Folder = FolderInput
                    .split(separator: "/")
                    .map { Encode(String($0)) }
                    .joined(separator: "/")
                FolderUrl = Base + "/remote.php/dav/files/" + Encode(Prefs.NextcloudUser) + (Folder.isEmpty ? "" : "/" + Folder)
            }
            TargetFolder = FolderUrl
            guard let Url = URL(string: FolderUrl + "/" + Encode(FileName)) else {
                throw AppError.Message("Die Server-Adresse ist ungültig.")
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

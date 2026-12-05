import Foundation

/// Setzt gesprochene Diktierbefehle um, z. B. „neuer Absatz“ → Leerzeile.
/// Regeln: eine pro Zeile im Format „gesprochen => Ersatz“, \n steht für einen Zeilenumbruch.
enum TextReplacer {
    struct Rule {
        let From: String
        let To: String
    }

    static func Parse(_ Source: String) -> [Rule] {
        Source.split(separator: "\n").compactMap { Line in
            let Parts = Line.components(separatedBy: "=>")
            guard Parts.count == 2 else { return nil }
            let From = Parts[0].trimmingCharacters(in: .whitespaces)
            guard !From.isEmpty else { return nil }
            let To = Parts[1].trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "\\n", with: "\n")
            return Rule(From: From, To: To)
        }
    }

    static func Apply(_ Input: String, Rules: [Rule]) -> String {
        var Output = Input
        let OpeningCharacters: Set<String> = ["(", "[", "„", "‚", "«"]

        for Item in Rules {
            // Wörter ab 4 Buchstaben dürfen eine abweichende Endung haben (z. B. „neue“/„neuer“/„neuen“)
            let Words = Item.From
                .split(separator: " ")
                .map { Part -> String in
                    let Escaped = NSRegularExpression.escapedPattern(for: String(Part))
                    guard Part.count >= 4, Part.allSatisfy({ $0.isLetter }) else { return Escaped }
                    return String(Escaped.dropLast(Part.count >= 5 ? 1 : 0)) + "\\p{L}{0,2}"
                }
                .joined(separator: "[\\s-]+")
            let Word = "(?<!\\p{L})" + Words + "(?!\\p{L})"
            var Template = NSRegularExpression.escapedTemplate(for: Item.To)
            let Pattern: String

            if Item.To.contains("\n") {
                // Absatz/Zeile: Leerzeichen und Satzzeichen um den Befehl entfernen
                // Komma davor bleibt stehen (z. B. nach der Anrede „Sehr geehrte Damen und Herren,“)
                Pattern = "\\s*" + Word + "[\\s.,;:!?]*"
            } else if OpeningCharacters.contains(Item.To) {
                // öffnende Zeichen: davor ein Leerzeichen, danach keins
                Pattern = "[\\s,]*" + Word + "[\\s.,]*"
                Template = " " + Template
            } else {
                // schließende Zeichen: direkt an das vorherige Wort anhängen
                Pattern = "[\\s,]*" + Word + "[.,]?"
            }

            guard let Regex = try? NSRegularExpression(pattern: Pattern, options: [.caseInsensitive]) else { continue }
            let FullRange = NSRange(Output.startIndex..., in: Output)
            Output = Regex.stringByReplacingMatches(in: Output, range: FullRange, withTemplate: Template)
        }

        // Nur Leerzeichen am Rand entfernen – Zeilenumbrüche am Anfang/Ende bleiben erhalten
        return CapitalizeAfterLineBreaks(Output).trimmingCharacters(in: .whitespaces)
    }

    private static let Ordinals = [
        "erstens", "zweitens", "drittens", "viertens", "fünftens",
        "sechstens", "siebtens", "achtens", "neuntens", "zehntens"
    ]

    /// „erstens“, „zweitens“ … am Zeilenanfang werden zu „1.“, „2.“ …
    /// AtLineStart gibt an, ob der Text am Anfang einer Zeile eingefügt wird.
    static func ApplyEnumerations(_ Input: String, AtLineStart: Bool) -> String {
        let Alternatives = Ordinals.joined(separator: "|")
        let Pattern = "(^|\\n)[ \\t]*(" + Alternatives + ")(?!\\p{L})[\\s,.:;]*(\\p{L})?"
        guard let Regex = try? NSRegularExpression(pattern: Pattern, options: [.caseInsensitive]) else { return Input }

        let Source = Input as NSString
        var Output = ""
        var Position = 0
        for Match in Regex.matches(in: Input, range: NSRange(location: 0, length: Source.length)) {
            let Lead = Source.substring(with: Match.range(at: 1))
            // Am Textanfang nur umwandeln, wenn auch im Dokument eine neue Zeile beginnt
            if Lead.isEmpty && !AtLineStart { continue }
            let Word = Source.substring(with: Match.range(at: 2)).lowercased()
            guard let Index = Ordinals.firstIndex(of: Word) else { continue }
            var Next = ""
            if Match.range(at: 3).location != NSNotFound {
                Next = Source.substring(with: Match.range(at: 3)).uppercased()
            }
            Output += Source.substring(with: NSRange(location: Position, length: Match.range.location - Position))
            Output += Lead + "\(Index + 1). " + Next
            Position = Match.range.location + Match.range.length
        }
        Output += Source.substring(from: Position)
        return Output
    }

    /// Nach einem Zeilenumbruch groß weiterschreiben.
    private static func CapitalizeAfterLineBreaks(_ Input: String) -> String {
        var Output = ""
        var CapitalizeNext = false
        for Letter in Input {
            if CapitalizeNext && Letter.isLetter {
                Output += Letter.uppercased()
                CapitalizeNext = false
            } else {
                Output.append(Letter)
                if Letter == "\n" {
                    CapitalizeNext = true
                } else if !Letter.isWhitespace {
                    CapitalizeNext = false
                }
            }
        }
        return Output
    }
}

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

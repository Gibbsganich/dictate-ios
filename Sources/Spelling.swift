import Foundation

/// Buchstabiermodus und Zeichenbefehle für Aktenzeichen, Namen und Kennungen.
///
/// „Buchstabieren … Ende Buchstabieren“: Alles dazwischen wird ohne Leerzeichen zusammengesetzt,
/// Zahlwörter werden zu Ziffern, Wörter der Buchstabiertafel (alt und DIN 5009) zu Buchstaben.
/// „Leerzeichen“/„Leertaste“, „Schrägstrich“ und „Bindestrich“ funktionieren überall.
enum Spelling {
    // MARK: Buchstabiermodus

    /// Verarbeitet einen erkannten Abschnitt. InSpelling merkt sich über Abschnitte hinweg, ob der Modus noch offen ist.
    /// GlueToPrevious: Der Abschnitt setzt ein Buchstabieren fort und muss ohne Leerzeichen angehängt werden.
    static func Process(_ Input: String, InSpelling: inout Bool) -> (Text: String, GlueToPrevious: Bool) {
        let GlueToPrevious = InSpelling
        var Output = ""
        var Rest = Input

        while !Rest.isEmpty {
            if InSpelling {
                if let Match = FirstMatch(EndPattern, in: Rest) {
                    Output += Spell(String(Rest[..<Match.lowerBound]))
                    Rest = String(Rest[Match.upperBound...])
                    Rest = DropLeading(Rest, Characters: ".,:;")
                    InSpelling = false
                } else {
                    Output += Spell(Rest)
                    Rest = ""
                }
            } else {
                if let Match = FirstMatch(StartPattern, in: Rest) {
                    var Before = String(Rest[..<Match.lowerBound])
                    // Satzzeichen, die die Erkennung vor dem Befehl gesetzt hat, entfernen
                    while let Last = Before.last, ",:;".contains(Last) || Last == " " { Before.removeLast() }
                    Output += Before
                    if !Output.isEmpty && !(Output.last?.isWhitespace ?? true) { Output += " " }
                    Rest = DropLeading(String(Rest[Match.upperBound...]), Characters: ".,:; ")
                    InSpelling = true
                } else {
                    Output += Rest
                    Rest = ""
                }
            }
        }
        return (Output, GlueToPrevious)
    }

    private static let StartPattern = "(?<!\\p{L})buchstabier(?:en|e)?(?!\\p{L})"
    private static let EndPattern = "(?<!\\p{L})(?:ende[\\s,.]+(?:des[\\s]+)?buchstabier\\p{L}*|buchstabieren[\\s,.]+ende)(?!\\p{L})"

    private static func FirstMatch(_ Pattern: String, in Text: String) -> Range<String.Index>? {
        guard let Regex = try? NSRegularExpression(pattern: Pattern, options: [.caseInsensitive]),
              let Match = Regex.firstMatch(in: Text, range: NSRange(Text.startIndex..., in: Text)) else { return nil }
        return Range(Match.range, in: Text)
    }

    private static func DropLeading(_ Text: String, Characters: String) -> String {
        String(Text.drop(while: { Characters.contains($0) }))
    }

    /// Setzt den buchstabierten Teil zusammen.
    private static func Spell(_ Text: String) -> String {
        guard let Regex = try? NSRegularExpression(pattern: "\\p{L}+|\\d+|[/\\-()§&+]") else { return Text }
        let Source = Text as NSString
        var Output = ""
        var NextLowercase = false

        for Match in Regex.matches(in: Text, range: NSRange(location: 0, length: Source.length)) {
            let Token = Source.substring(with: Match.range)
            let Key = Token.lowercased()

            if Key == "klein" { NextLowercase = true; continue }
            if Key == "groß" || Key == "gross" { NextLowercase = false; continue }

            var Piece: String
            if let Symbol = Symbols[Key] {
                Piece = Symbol
            } else if let Digit = Digits[Key] {
                Piece = Digit
            } else if let Letter = Letters[Key] {
                Piece = Letter
            } else if Token.count == 1, Token.first?.isLetter == true {
                Piece = Token.uppercased()
            } else {
                Piece = Token     // z. B. bereits erkannte Ziffern oder Abkürzungen wie „BvR“
            }

            if NextLowercase && Piece.first?.isLetter == true {
                Piece = Piece.lowercased()
                NextLowercase = false
            }
            Output += Piece
        }
        return Output
    }

    private static let Symbols: [String: String] = [
        "leerzeichen": " ", "leertaste": " ",
        "schrägstrich": "/", "bindestrich": "-",
        "punkt": ".", "komma": ",", "doppelpunkt": ":",
        "paragraf": "§", "paragraph": "§"
    ]

    private static let Digits: [String: String] = [
        "null": "0", "eins": "1", "ein": "1", "eine": "1", "zwei": "2", "zwo": "2", "drei": "3",
        "vier": "4", "fünf": "5", "sechs": "6", "sieben": "7", "acht": "8", "neun": "9",
        "zehn": "10", "elf": "11", "zwölf": "12"
    ]

    private static let Letters: [String: String] = [
        // Buchstabiertafel (traditionell)
        "anton": "A", "ärger": "Ä", "berta": "B", "bertha": "B", "cäsar": "C", "charlotte": "Ch",
        "dora": "D", "emil": "E", "friedrich": "F", "gustav": "G", "heinrich": "H", "ida": "I",
        "julius": "J", "kaufmann": "K", "konrad": "K", "ludwig": "L", "martha": "M", "marta": "M",
        "nordpol": "N", "otto": "O", "ökonom": "Ö", "paula": "P", "quelle": "Q", "richard": "R",
        "samuel": "S", "siegfried": "S", "schule": "Sch", "theodor": "T", "ulrich": "U", "übermut": "Ü",
        "viktor": "V", "wilhelm": "W", "xanthippe": "X", "ypsilon": "Y", "zacharias": "Z", "zeppelin": "Z",
        "eszett": "ß",
        // Buchstabiertafel DIN 5009 (Städte)
        "aachen": "A", "berlin": "B", "chemnitz": "C", "düsseldorf": "D", "essen": "E", "frankfurt": "F",
        "goslar": "G", "hamburg": "H", "ingelheim": "I", "jena": "J", "köln": "K", "leipzig": "L",
        "münchen": "M", "nürnberg": "N", "offenbach": "O", "potsdam": "P", "quickborn": "Q", "rostock": "R",
        "salzwedel": "S", "tübingen": "T", "unna": "U", "völklingen": "V", "wuppertal": "W", "xanten": "X",
        "zwickau": "Z",
        // Gesprochene Buchstabennamen
        "ah": "A", "be": "B", "ce": "C", "tse": "C", "de": "D", "eh": "E", "ef": "F", "ge": "G",
        "ha": "H", "ih": "I", "jot": "J", "ka": "K", "el": "L", "em": "M", "en": "N", "oh": "O",
        "pe": "P", "ku": "Q", "er": "R", "es": "S", "te": "T", "uh": "U", "vau": "V", "fau": "V",
        "we": "W", "ix": "X", "zett": "Z"
    ]

    // MARK: Zeichenbefehle außerhalb des Buchstabiermodus

    /// „Leerzeichen“/„Leertaste“ → genau ein Leerzeichen, „Schrägstrich“ → „/“, „Bindestrich“ → „-“ (ohne Abstand).
    static func ApplyCharacterCommands(_ Input: String) -> String {
        var Output = Input
        let Rules: [(Pattern: String, Template: String)] = [
            ("[\\s,.]*(?<!\\p{L})leer(?:zeichen|taste)(?!\\p{L})[\\s,.]*", " "),
            ("[\\s,]*(?<!\\p{L})schrägstrich(?!\\p{L})[\\s,.]*", "/"),
            ("[\\s,]*(?<!\\p{L})bindestrich(?!\\p{L})[\\s,.]*", "-")
        ]
        for Rule in Rules {
            guard let Regex = try? NSRegularExpression(pattern: Rule.Pattern, options: [.caseInsensitive]) else { continue }
            Output = Regex.stringByReplacingMatches(in: Output, range: NSRange(Output.startIndex..., in: Output), withTemplate: Rule.Template)
        }
        return Output
    }
}

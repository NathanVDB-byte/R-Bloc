import Foundation

enum LineEnding: String, CaseIterable, Codable {
    case lf, crlf, cr

    var label: String {
        switch self {
        case .lf: return "Unix (LF)"
        case .crlf: return "Windows (CRLF)"
        case .cr: return "Mac classique (CR)"
        }
    }

    var sequence: String {
        switch self {
        case .lf: return "\n"
        case .crlf: return "\r\n"
        case .cr: return "\r"
        }
    }
}

enum TextEncoding: String, CaseIterable, Codable {
    case utf8, utf8BOM, utf16LE, utf16BE, windows1252, latin1

    var label: String {
        switch self {
        case .utf8: return "UTF-8"
        case .utf8BOM: return "UTF-8 avec BOM"
        case .utf16LE: return "UTF-16 LE"
        case .utf16BE: return "UTF-16 BE"
        case .windows1252: return "Windows-1252"
        case .latin1: return "ISO Latin-1"
        }
    }

    var stringEncoding: String.Encoding {
        switch self {
        case .utf8, .utf8BOM: return .utf8
        case .utf16LE: return .utf16LittleEndian
        case .utf16BE: return .utf16BigEndian
        case .windows1252: return .windowsCP1252
        case .latin1: return .isoLatin1
        }
    }

    var bom: Data {
        switch self {
        case .utf8BOM: return Data([0xEF, 0xBB, 0xBF])
        case .utf16LE: return Data([0xFF, 0xFE])
        case .utf16BE: return Data([0xFE, 0xFF])
        default: return Data()
        }
    }
}

struct DecodedText {
    var text: String
    var encoding: TextEncoding
    var lineEnding: LineEnding
}

enum TextCodecError: Error {
    case unrepresentable(TextEncoding)
}

/// Dans l'éditeur, le texte utilise toujours "\n". L'encodage et les fins de ligne
/// d'origine sont mémorisés et rétablis à l'enregistrement, pour qu'un fichier
/// Windows reste un fichier Windows.
enum TextCodec {
    static func decode(_ data: Data) -> DecodedText {
        let (raw, encoding) = decodeBytes(data)
        return DecodedText(text: normalized(raw), encoding: encoding, lineEnding: detectLineEnding(raw))
    }

    static func encode(_ text: String, encoding: TextEncoding, lineEnding: LineEnding) throws -> Data {
        // Du texte collé peut contenir des "\r\n" : on normalise avant de convertir.
        var output = normalized(text)
        if lineEnding != .lf {
            output = output.replacingOccurrences(of: "\n", with: lineEnding.sequence)
        }
        guard let body = output.data(using: encoding.stringEncoding, allowLossyConversion: false) else {
            throw TextCodecError.unrepresentable(encoding)
        }
        return encoding.bom + body
    }

    static func normalized(_ text: String) -> String {
        guard text.contains("\r") || text.utf16.contains(0x0D) else { return text }
        return text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
    }

    private static func decodeBytes(_ data: Data) -> (String, TextEncoding) {
        for candidate in [TextEncoding.utf8BOM, .utf16LE, .utf16BE] where data.starts(with: candidate.bom) {
            if let s = String(data: data.dropFirst(candidate.bom.count), encoding: candidate.stringEncoding) {
                return (s, candidate)
            }
        }
        if let s = String(data: data, encoding: .utf8) { return (s, .utf8) }
        if let s = String(data: data, encoding: .windowsCP1252) { return (s, .windows1252) }
        // Latin-1 associe un caractère à chaque octet : ce décodage ne peut pas échouer.
        return (String(data: data, encoding: .isoLatin1) ?? "", .latin1)
    }

    private static func detectLineEnding(_ text: String) -> LineEnding {
        let units = text.utf16
        guard let index = units.firstIndex(where: { $0 == 0x0A || $0 == 0x0D }) else { return .lf }
        if units[index] == 0x0A { return .lf }
        let next = units.index(after: index)
        return next < units.endIndex && units[next] == 0x0A ? .crlf : .cr
    }
}

import CryptoKit
import Foundation

struct ImportError: LocalizedError {
    let message: String
    init(_ key: String.LocalizationValue) { message = String(localized: key) }
    init(verbatim message: String) { self.message = message }
    var errorDescription: String? { message }
}

struct OTPAccount: Identifiable {
    enum Algorithm: String { case sha1 = "SHA1", sha256 = "SHA256", sha512 = "SHA512", md5 = "MD5" }

    let id = UUID()
    var secret: Data
    var issuer: String
    var username: String
    var algorithm: Algorithm
    var digits: Int
    var isTOTP: Bool

    static let period = 30  // Google Authenticator kennt nur 30 Sekunden

    var title: String { !issuer.isEmpty ? issuer : (!username.isEmpty ? username : String(localized: "Ohne Namen")) }

    /// Grund, warum der Eintrag nicht exportiert werden kann, sonst nil.
    var unsupportedReason: String? {
        if !isTOTP { return String(localized: "Zählerbasiert (HOTP); wird nicht unterstützt") }
        if algorithm == .md5 { return String(localized: "MD5; wird nicht unterstützt") }
        if secret.isEmpty { return String(localized: "Kein Secret enthalten") }
        return nil
    }

    var base32Secret: String {
        let alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ234567")
        var out = "", buffer = 0, bits = 0
        for byte in secret {
            buffer = (buffer << 8) | Int(byte)
            bits += 8
            while bits >= 5 {
                bits -= 5
                out.append(alphabet[(buffer >> bits) & 31])
            }
            buffer &= (1 << bits) - 1
        }
        if bits > 0 { out.append(alphabet[(buffer << (5 - bits)) & 31]) }
        return out
    }

    var otpauthURI: String {
        var allowed = CharacterSet(charactersIn: "-._~")
        allowed.insert(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789")
        func enc(_ s: String) -> String { s.addingPercentEncoding(withAllowedCharacters: allowed) ?? "" }
        // Der Kontoname ist im Key-URI-Format Pflicht; KeePassXC schreibt ohne Benutzernamen ebenfalls "none".
        let account = username.isEmpty ? "none" : enc(username)
        let label = issuer.isEmpty ? account : enc(issuer) + ":" + account
        var uri = "otpauth://totp/\(label)?secret=\(base32Secret)&period=\(Self.period)&digits=\(digits)&algorithm=\(algorithm.rawValue)"
        if !issuer.isEmpty { uri += "&issuer=\(enc(issuer))" }
        return uri
    }

    func code(at date: Date) -> String {
        var counter = UInt64(date.timeIntervalSince1970 / Double(Self.period)).bigEndian
        let message = Data(bytes: &counter, count: 8)
        let key = SymmetricKey(data: secret)
        let mac: [UInt8]
        switch algorithm {
        case .sha1: mac = Array(HMAC<Insecure.SHA1>.authenticationCode(for: message, using: key))
        case .sha256: mac = Array(HMAC<SHA256>.authenticationCode(for: message, using: key))
        case .sha512: mac = Array(HMAC<SHA512>.authenticationCode(for: message, using: key))
        case .md5: return "–"
        }
        let o = Int(mac[mac.count - 1] & 15)
        let value = (UInt32(mac[o] & 127) << 24) | (UInt32(mac[o + 1]) << 16) | (UInt32(mac[o + 2]) << 8) | UInt32(mac[o + 3])
        let modulus: UInt32 = digits == 8 ? 100_000_000 : 1_000_000
        let s = String(value % modulus)
        return String(repeating: "0", count: digits - s.count) + s
    }
}

/// Inhalt eines einzelnen Export-QR-Codes (otpauth-migration://offline?data=...).
struct MigrationBatch {
    var accounts: [OTPAccount] = []
    var size = 1
    var index = 0
    var batchID: UInt64 = 0

    init(uri: String) throws {
        guard let parts = URLComponents(string: uri), parts.scheme?.lowercased() == "otpauth-migration" else {
            throw ImportError("Das ist kein Export-QR-Code aus Google Authenticator.")
        }
        guard var text = parts.queryItems?.first(where: { $0.name == "data" })?.value else {
            throw ImportError("Der QR-Code enthält keine Exportdaten.")
        }
        text = text.replacingOccurrences(of: " ", with: "+")
            .replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while text.count % 4 != 0 { text += "=" }
        guard let data = Data(base64Encoded: text) else { throw ImportError("Die Exportdaten sind beschädigt.") }

        for field in try Self.fields(data) {
            switch (field.number, field.value) {
            case (1, .bytes(let d)): accounts.append(try Self.account(d))
            case (3, .varint(let v)): size = max(1, Int(truncatingIfNeeded: v))
            case (4, .varint(let v)): index = Int(truncatingIfNeeded: v)
            case (5, .varint(let v)): batchID = v
            default: break
            }
        }
        guard !accounts.isEmpty else { throw ImportError("Der QR-Code enthält keine Konten.") }
        guard size <= 1000, (0..<size).contains(index) else { throw ImportError("Die Exportdaten sind beschädigt.") }
    }

    private static func account(_ data: Data) throws -> OTPAccount {
        var secret = Data(), name = "", issuer = ""
        var algorithm = OTPAccount.Algorithm.sha1, digits = 6, isTOTP = true
        for field in try fields(data) {
            switch (field.number, field.value) {
            case (1, .bytes(let d)): secret = d
            case (2, .bytes(let d)): name = String(decoding: d, as: UTF8.self)
            case (3, .bytes(let d)): issuer = String(decoding: d, as: UTF8.self)
            case (4, .varint(let v)):
                switch v {
                case 0, 1: algorithm = .sha1
                case 2: algorithm = .sha256
                case 3: algorithm = .sha512
                case 4: algorithm = .md5
                default: throw ImportError("Unbekannter Algorithmus in den Exportdaten.")
                }
            case (5, .varint(let v)): digits = v == 2 ? 8 : 6
            case (6, .varint(let v)): isTOTP = v != 1
            default: break
            }
        }
        // Der Name hat oft die Form "Anbieter:konto".
        if let colon = name.firstIndex(of: ":") {
            let prefix = name[..<colon].trimmingCharacters(in: .whitespaces)
            if issuer.isEmpty || prefix.caseInsensitiveCompare(issuer) == .orderedSame {
                if issuer.isEmpty { issuer = prefix }
                name = name[name.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            }
        }
        return OTPAccount(secret: secret, issuer: issuer, username: name, algorithm: algorithm, digits: digits, isTOTP: isTOTP)
    }

    // MARK: Minimaler Protobuf-Leser

    private enum Value { case varint(UInt64), bytes(Data), other }

    private static func fields(_ data: Data) throws -> [(number: Int, value: Value)] {
        let b = [UInt8](data)
        var i = 0
        let broken = ImportError("Die Exportdaten sind beschädigt.")
        func varint() throws -> UInt64 {
            var result: UInt64 = 0, shift: UInt64 = 0
            while true {
                guard i < b.count, shift < 64 else { throw broken }
                let byte = b[i]
                i += 1
                result |= UInt64(byte & 127) << shift
                if byte < 128 { return result }
                shift += 7
            }
        }
        func take(_ n: UInt64) throws -> Data {
            guard n <= UInt64(b.count - i) else { throw broken }
            defer { i += Int(n) }
            return Data(b[i..<(i + Int(n))])
        }
        var out: [(number: Int, value: Value)] = []
        while i < b.count {
            let tag = try varint()
            let number = Int(tag >> 3)
            switch tag & 7 {
            case 0: out.append((number, .varint(try varint())))
            case 1: _ = try take(8); out.append((number, .other))
            case 2: out.append((number, .bytes(try take(try varint()))))
            case 5: _ = try take(4); out.append((number, .other))
            default: throw broken
            }
        }
        return out
    }
}

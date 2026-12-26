import CommonCrypto
import CryptoKit
import Foundation

/// KDBX ist einheitlich, die TOTP-Felder darin sind es nicht.
enum TargetFormat: CaseIterable, Identifiable {
    case keePassXC, keePass2

    var id: Self { self }
    var label: String {
        self == .keePassXC ? String(localized: "KeePassXC und kompatible") : String(localized: "KeePass 2.x (ab 2.47)")
    }
    var appName: String { self == .keePassXC ? "KeePassXC" : "KeePass" }

    /// Zusätzliche Felder eines Eintrags; isSecret kennzeichnet geschützte Werte.
    func fields(for a: OTPAccount) -> [(key: String, value: String, isSecret: Bool)] {
        switch self {
        case .keePassXC:
            return [("otp", a.otpauthURI, true)]
        case .keePass2:  // https://keepass.info/help/base/placeholders.html#otp
            let algorithm = a.algorithm.rawValue.replacingOccurrences(of: "SHA", with: "HMAC-SHA-")
            return [("TimeOtp-Secret-Base32", a.base32Secret, true), ("TimeOtp-Length", "\(a.digits)", false),
                    ("TimeOtp-Period", "\(OTPAccount.period)", false), ("TimeOtp-Algorithm", algorithm, false)]
        }
    }
}

/// Schreibt eine neue KDBX-4-Datenbank (AES-256, AES-KDF, ChaCha20 für geschützte Felder).
enum KDBXWriter {
    static let kdfRounds: UInt64 = 6_000_000

    static func database(accounts: [OTPAccount], password: String, format: TargetFormat) throws -> Data {
        let masterSeed = try random(32), iv = try random(16), kdfSeed = try random(32), streamKey = try random(64)

        // Äußerer Header
        var header = Data()
        header.le(UInt32(0x9AA2_D903)); header.le(UInt32(0xB54B_FB67)); header.le(UInt32(0x0004_0000))
        func field(_ id: UInt8, _ value: Data) { header.append(id); header.le(UInt32(value.count)); header.append(value) }
        field(2, Data([0x31, 0xC1, 0xF2, 0xE6, 0xBF, 0x71, 0x43, 0x50, 0xBE, 0x58, 0x05, 0x21, 0x6A, 0xFC, 0x5A, 0xFF]))
        field(3, Data(count: 4))  // keine Kompression
        field(4, masterSeed)
        field(7, iv)
        field(11, kdfParameters(seed: kdfSeed))
        field(0, Data([13, 10, 13, 10]))

        // Schlüssel
        let composite = Data(SHA256.hash(data: Data(SHA256.hash(data: Data(password.utf8)))))
        let transformed = try transform(composite, seed: kdfSeed)
        let cipherKey = Data(SHA256.hash(data: masterSeed + transformed))
        let hmacBase = Data(SHA512.hash(data: masterSeed + transformed + Data([1])))
        func hmac(_ index: UInt64, _ message: Data) -> Data {
            var k = Data(); k.le(index); k.append(hmacBase)
            return Data(HMAC<SHA256>.authenticationCode(for: message, using: SymmetricKey(data: Data(SHA512.hash(data: k)))))
        }

        // Innerer Header und XML
        var inner = Data()
        inner.append(1); inner.le(UInt32(4)); inner.le(UInt32(3))
        inner.append(2); inner.le(UInt32(64)); inner.append(streamKey)
        inner.append(0); inner.le(UInt32(0))
        var stream = ChaCha20(streamKey: streamKey)
        inner.append(Data(xml(accounts, format, &stream).utf8))
        let encrypted = try aesCBC(inner, key: cipherKey, iv: iv)

        var out = header
        out.append(Data(SHA256.hash(data: header)))
        out.append(hmac(.max, header))
        var index: UInt64 = 0, offset = 0
        while true {  // endet mit einem leeren Block
            let block = Data(encrypted[offset..<min(offset + 1_048_576, encrypted.count)])
            var message = Data(); message.le(index); message.le(UInt32(block.count)); message.append(block)
            out.append(hmac(index, message)); out.le(UInt32(block.count)); out.append(block)
            if block.isEmpty { return out }
            offset += block.count
            index += 1
        }
    }

    private static func kdfParameters(seed: Data) -> Data {
        var d = Data([0x00, 0x01])
        func item(_ type: UInt8, _ key: String, _ value: Data) {
            d.append(type); d.le(UInt32(key.utf8.count)); d.append(Data(key.utf8)); d.le(UInt32(value.count)); d.append(value)
        }
        var rounds = Data(); rounds.le(kdfRounds)
        item(0x42, "$UUID", Data([0xC9, 0xD9, 0xF3, 0x9A, 0x62, 0x8A, 0x44, 0x60, 0xBF, 0x74, 0x0D, 0x08, 0xC1, 0x8A, 0x4F, 0xEA]))
        item(0x05, "R", rounds)
        item(0x42, "S", seed)
        d.append(0)
        return d
    }

    /// AES-KDF. CBC über Nullblöcke ist dasselbe wie wiederholtes AES-ECB, nur viel schneller.
    private static func transform(_ key: Data, seed: Data) throws -> Data {
        var result = Data()
        for half in [Data(key.prefix(16)), Data(key.suffix(16))] {
            var ref: CCCryptorRef?
            guard CCCryptorCreate(CCOperation(kCCEncrypt), CCAlgorithm(kCCAlgorithmAES), 0,
                                  [UInt8](seed), 32, [UInt8](half), &ref) == kCCSuccess, let cryptor = ref else {
                throw ImportError("Verschlüsselung fehlgeschlagen.")
            }
            defer { CCCryptorRelease(cryptor) }
            var left = Int(kdfRounds) * 16
            let zeros = [UInt8](repeating: 0, count: 1 << 20)
            var buffer = zeros, last = Data()
            while left > 0 {
                let n = min(left, zeros.count)
                var moved = 0
                guard CCCryptorUpdate(cryptor, zeros, n, &buffer, buffer.count, &moved) == kCCSuccess, moved == n else {
                    throw ImportError("Verschlüsselung fehlgeschlagen.")
                }
                last = Data(buffer[(n - 16)..<n])
                left -= n
            }
            result.append(last)
        }
        return Data(SHA256.hash(data: result))
    }

    private static func aesCBC(_ data: Data, key: Data, iv: Data) throws -> Data {
        var out = [UInt8](repeating: 0, count: data.count + 16), n = 0
        guard CCCrypt(CCOperation(kCCEncrypt), CCAlgorithm(kCCAlgorithmAES), CCOptions(kCCOptionPKCS7Padding),
                      [UInt8](key), 32, [UInt8](iv), [UInt8](data), data.count, &out, out.count, &n) == kCCSuccess else {
            throw ImportError("Verschlüsselung fehlgeschlagen.")
        }
        return Data(out[0..<n])
    }

    private static func random(_ count: Int) throws -> Data {
        var bytes = [UInt8](repeating: 0, count: count)
        guard SecRandomCopyBytes(kSecRandomDefault, count, &bytes) == errSecSuccess else {
            throw ImportError("Kein sicherer Zufall verfügbar.")
        }
        return Data(bytes)
    }

    private static func xml(_ accounts: [OTPAccount], _ format: TargetFormat, _ stream: inout ChaCha20) -> String {
        var seconds = Data(); seconds.le(UInt64(Int64(Date().timeIntervalSince1970) + 62_135_596_800))
        let now = seconds.base64EncodedString()
        let times = "<Times><LastModificationTime>\(now)</LastModificationTime><CreationTime>\(now)</CreationTime><LastAccessTime>\(now)</LastAccessTime><ExpiryTime>\(now)</ExpiryTime><Expires>False</Expires><UsageCount>0</UsageCount><LocationChanged>\(now)</LocationChanged></Times>"
        func uuid() -> String { withUnsafeBytes(of: UUID().uuid) { Data($0) }.base64EncodedString() }
        func esc(_ s: String) -> String {
            // In XML 1.0 unzulässige Zeichen entfernen, sonst wäre die Datei nicht lesbar.
            let clean = String(String.UnicodeScalarView(s.unicodeScalars.filter {
                ($0.value >= 32 || $0 == "\t" || $0 == "\n") && $0.value != 0xFFFE && $0.value != 0xFFFF
            }))
            return clean.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
                .replacingOccurrences(of: ">", with: "&gt;")
        }
        // Geschweifte Klammern leiten in KeePass und KeePassXC Platzhalter ein ({REF:…}, {CMD:…}). Namen aus dem
        // QR-Code sind fremde Daten und dürfen keine auslösen.
        func inert(_ s: String) -> String {
            s.replacingOccurrences(of: "{", with: "(").replacingOccurrences(of: "}", with: ")")
        }
        func plain(_ key: String, _ value: String) -> String { "<String><Key>\(key)</Key><Value>\(esc(value))</Value></String>" }
        // Reihenfolge der Aufrufe = Reihenfolge im Dokument, der Schlüsselstrom hängt davon ab.
        func secret(_ key: String, _ value: String) -> String {
            "<String><Key>\(key)</Key><Value Protected=\"True\">\(stream.xor(Data(value.utf8)).base64EncodedString())</Value></String>"
        }
        var s = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><KeePassFile><Meta><Generator>TOTP-Import</Generator><DatabaseName>Google Authenticator</DatabaseName><MemoryProtection><ProtectTitle>False</ProtectTitle><ProtectUserName>False</ProtectUserName><ProtectPassword>True</ProtectPassword><ProtectURL>False</ProtectURL><ProtectNotes>False</ProtectNotes></MemoryProtection></Meta><Root>"
        s += "<Group><UUID>\(uuid())</UUID><Name>Root</Name><IconID>48</IconID>\(times)<IsExpanded>True</IsExpanded>"
        s += "<Group><UUID>\(uuid())</UUID><Name>Google Authenticator</Name><IconID>48</IconID>\(times)<IsExpanded>True</IsExpanded>"
        for a in accounts {
            s += "<Entry><UUID>\(uuid())</UUID><IconID>0</IconID>\(times)"
            s += plain("Title", inert(a.title)) + plain("UserName", inert(a.username)) + secret("Password", "") + plain("URL", "") + plain("Notes", "")
            for f in format.fields(for: a) { s += f.isSecret ? secret(f.key, f.value) : plain(f.key, f.value) }
            s += "</Entry>"
        }
        return s + "</Group></Group></Root></KeePassFile>"
    }
}

/// ChaCha20 (RFC 8439, Zähler ab 0) als innerer Schlüsselstrom.
private struct ChaCha20 {
    private var state: [UInt32]
    private var block: [UInt8] = []
    private var position = 0

    init(streamKey: Data) {
        let h = [UInt8](SHA512.hash(data: streamKey))
        func word(_ i: Int) -> UInt32 { UInt32(h[i]) | UInt32(h[i + 1]) << 8 | UInt32(h[i + 2]) << 16 | UInt32(h[i + 3]) << 24 }
        state = [0x6170_7865, 0x3320_646E, 0x7962_2D32, 0x6B20_6574]
        state += (0..<8).map { word($0 * 4) }
        state.append(0)
        state += (0..<3).map { word(32 + $0 * 4) }
    }

    mutating func xor(_ data: Data) -> Data {
        Data(data.map { byte in
            if position == block.count { nextBlock() }
            defer { position += 1 }
            return byte ^ block[position]
        })
    }

    private mutating func nextBlock() {
        var x = state
        func quarter(_ a: Int, _ b: Int, _ c: Int, _ d: Int) {
            func rotl(_ v: UInt32, _ n: UInt32) -> UInt32 { v << n | v >> (32 - n) }
            x[a] &+= x[b]; x[d] = rotl(x[d] ^ x[a], 16)
            x[c] &+= x[d]; x[b] = rotl(x[b] ^ x[c], 12)
            x[a] &+= x[b]; x[d] = rotl(x[d] ^ x[a], 8)
            x[c] &+= x[d]; x[b] = rotl(x[b] ^ x[c], 7)
        }
        for _ in 0..<10 {
            quarter(0, 4, 8, 12); quarter(1, 5, 9, 13); quarter(2, 6, 10, 14); quarter(3, 7, 11, 15)
            quarter(0, 5, 10, 15); quarter(1, 6, 11, 12); quarter(2, 7, 8, 13); quarter(3, 4, 9, 14)
        }
        block = zip(x, state).flatMap { a, b -> [UInt8] in withUnsafeBytes(of: (a &+ b).littleEndian) { Array($0) } }
        state[12] &+= 1
        position = 0
    }
}

private extension Data {
    mutating func le<T: FixedWidthInteger>(_ value: T) { Swift.withUnsafeBytes(of: value.littleEndian) { append(contentsOf: $0) } }
}

extension Data {
    /// Legt eine neue, nur für den Benutzer lesbare Datei an. Vorhandene Dateien werden nie überschrieben.
    func writeNewFile(to url: URL) throws {
        let fd = open(url.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o600)
        guard fd >= 0 else {
            if errno == EEXIST {
                throw ImportError("„\(url.lastPathComponent)“ gibt es schon und wurde nicht verändert. Wähle einen anderen Namen, damit keine Datenbank verloren geht.")
            }
            throw ImportError(verbatim: String(cString: strerror(errno)))
        }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        do {
            try handle.write(contentsOf: self)
            try handle.synchronize()
            try handle.close()
        } catch {
            unlink(url.path)
            throw error
        }
    }
}

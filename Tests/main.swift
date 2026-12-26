// Testhilfe: main <Ausgabe.kdbx> <Passwort> <uri>...  Schreibt jede URI als QR-Bild, liest sie zurück, exportiert in beiden Formaten.
import AppKit
import CoreImage

let args = CommandLine.arguments
var accounts: [OTPAccount] = []
for (n, uri) in args.dropFirst(3).enumerated() {
    let filter = CIFilter(name: "CIQRCodeGenerator")!
    filter.setValue(Data(uri.utf8), forKey: "inputMessage")
    filter.setValue("L", forKey: "inputCorrectionLevel")
    let image = filter.outputImage!.transformed(by: CGAffineTransform(scaleX: 6, y: 6))
    let cg = CIContext().createCGImage(image, from: image.extent)!
    let png = NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])!
    try png.write(to: URL(fileURLWithPath: args[1] + ".qr\(n + 1).png"))
    let found = QRReader.read(imageData: png)
    precondition(found == [uri], "QR-Code nicht korrekt gelesen")
    let batch = try MigrationBatch(uri: found[0])
    precondition(batch.index == n && batch.size == args.count - 3)
    accounts += batch.accounts
}
// RFC 6238, Anhang B
func rfc(_ s: String, _ a: OTPAccount.Algorithm) -> String {
    OTPAccount(secret: Data(s.utf8), issuer: "", username: "", algorithm: a, digits: 8, isTOTP: true).code(at: Date(timeIntervalSince1970: 59))
}
let d = "1234567890"
precondition(rfc(d + d, .sha1) == "94287082")
precondition(rfc(d + d + d + "12", .sha256) == "46119246")
precondition(rfc(String(repeating: d, count: 6) + "1234", .sha512) == "90693936")
// Testwerte aus KeePassXC, tests/TestTotp.cpp
for (time, digits, code) in [(1_234_567_890, 6, "005924"), (1_111_111_109, 6, "081804"), (1_111_111_111, 8, "14050471"), (2_000_000_000, 8, "69279037")] {
    let a = OTPAccount(secret: Data((d + d).utf8), issuer: "", username: "", algorithm: .sha1, digits: digits, isTOTP: true)
    precondition(a.base32Secret == "GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ")
    precondition(a.code(at: Date(timeIntervalSince1970: Double(time))) == code)
}
for bad in ["https://example.com", "otpauth-migration://offline", "otpauth-migration://offline?data=CgUK", "otpauth-migration://offline?data=%%%"] {
    precondition((try? MigrationBatch(uri: bad)) == nil, "Ungültige Eingabe akzeptiert: \(bad)")
}
// Beschädigte Eingaben dürfen abgelehnt werden, aber nie zum Absturz führen
var rng = SystemRandomNumberGenerator()
let valid = args.dropFirst(3).map { Data(base64Encoded: URLComponents(string: $0)!.queryItems![0].value!)! }
for n in 0..<100_000 {
    var bytes = [UInt8](valid[n % valid.count])
    for _ in 0..<Int.random(in: 1...8, using: &rng) { bytes[Int.random(in: 0..<bytes.count, using: &rng)] = .random(in: 0...255, using: &rng) }
    if n % 3 == 0 { bytes.removeLast(Int.random(in: 0..<bytes.count, using: &rng)) }
    let data = Data(bytes).base64EncodedString().addingPercentEncoding(withAllowedCharacters: .alphanumerics)!
    if let batch = try? MigrationBatch(uri: "otpauth-migration://offline?data=" + data) {
        for a in batch.accounts { _ = a.otpauthURI; if a.unsupportedReason == nil { precondition(a.code(at: Date()).count == a.digits) } }
    }
}

// Vorhandene Dateien bleiben unangetastet, neue sind nur für den Benutzer lesbar
let probe = URL(fileURLWithPath: args[1] + ".probe")
try? FileManager.default.removeItem(at: probe)
try Data("alt".utf8).writeNewFile(to: probe)
precondition((try? Data("neu".utf8).writeNewFile(to: probe)) == nil, "Datei überschrieben")
let kept = try Data(contentsOf: probe)
precondition(kept == Data("alt".utf8))
let mode = try FileManager.default.attributesOfItem(atPath: probe.path)[.posixPermissions] as? Int
precondition(mode == 0o600)

// Zwischenablage (eigene, nicht die des Benutzers) und automatisches Leeren
let board = NSPasteboard.withUniqueName()
let model = Model(pasteboard: board)
args.dropFirst(3).forEach { model.add($0) }
precondition(model.isComplete && model.accounts.count == accounts.count)
model.copySecret(model.accounts[0])
precondition(board.string(forType: .string) == model.accounts[0].base32Secret)
NotificationCenter.default.post(name: NSApplication.willTerminateNotification, object: nil)
precondition(board.string(forType: .string) == nil, "Secret nach dem Beenden noch in der Zwischenablage")
model.copySecret(model.accounts[0])
board.clearContents(); board.setString("fremd", forType: .string)
model.clearCopiedSecret()
precondition(board.string(forType: .string) == "fremd", "Fremder Inhalt gelöscht")
precondition(!model.clearIfIdle(now: model.lastActivity + Model.idleLimit - 1) && !model.accounts.isEmpty)
precondition(model.clearIfIdle(now: model.lastActivity + Model.idleLimit) && model.accounts.isEmpty && model.exportable.isEmpty)
// Erzeugte Passwörter: Format, keine verwechselbaren Zeichen, keine Wiederholungen
let passwords = Set((0..<10_000).map { _ in generatePassword() })
precondition(passwords.count == 10_000)
precondition(passwords.allSatisfy { $0.range(of: "^([a-kmnp-z2-9]{5}-){4}[a-kmnp-z2-9]{5}$", options: .regularExpression) != nil })
precondition(Set(passwords.joined()).count == 33, "Nicht alle Zeichen kommen vor")
model.copy("kurz", clearAfter: 0.2)
RunLoop.main.run(until: Date().addingTimeInterval(0.6))
precondition(board.string(forType: .string) == nil, "Zwischenablage nicht automatisch geleert")
model.savedPassword = passwords.first
model.copyPassword(passwords.first!)
precondition(board.string(forType: .string) == passwords.first)
model.clearCopiedSecret()
precondition(board.string(forType: .string) == nil)
model.reset()
precondition(model.savedPassword == nil)
board.releaseGlobally()

let start = Date()
for (format, suffix) in [(TargetFormat.keePassXC, ""), (.keePass2, ".keepass2")] {
    try KDBXWriter.database(accounts: accounts.filter { $0.unsupportedReason == nil }, password: args[2], format: format)
        .write(to: URL(fileURLWithPath: args[1] + suffix))
}
print("OK, \(accounts.count) Konten, Export in \(String(format: "%.2f", Date().timeIntervalSince(start))) s")

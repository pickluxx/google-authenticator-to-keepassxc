// Testhilfe: main <Ausgabe.kdbx> <Passwort> <uri>...  Schreibt jede URI als QR-Bild, liest sie zurück, exportiert.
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
for bad in ["https://example.com", "otpauth-migration://offline", "otpauth-migration://offline?data=CgUK", "otpauth-migration://offline?data=%%%"] {
    precondition((try? MigrationBatch(uri: bad)) == nil, "Ungültige Eingabe akzeptiert: \(bad)")
}
let start = Date()
try KDBXWriter.database(accounts: accounts.filter { $0.unsupportedReason == nil }, password: args[2]).write(to: URL(fileURLWithPath: args[1]))
print("OK, \(accounts.count) Konten, Export in \(String(format: "%.2f", Date().timeIntervalSince(start))) s")

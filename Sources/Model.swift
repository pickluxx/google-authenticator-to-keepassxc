import AppKit
import Foundation

func konten(_ n: Int) -> String { n == 1 ? String(localized: "1 Konto") : String(localized: "\(n) Konten") }

final class Model: ObservableObject {
    @Published var accounts: [OTPAccount] = []
    @Published var selected: Set<UUID> = []
    @Published var message: String?
    @Published var isError = false
    @Published var choosingFiles = false
    @Published var exporting = false
    @Published var dropTargeted = false
    @Published private(set) var batchSize = 0
    @Published private(set) var readIndexes: Set<Int> = []
    private var batchID: UInt64?
    private var seen: Set<String> = []
    private var lastInvalid = ""

    static let idleLimit: TimeInterval = 5 * 60
    var lastActivity = Date()
    private let pasteboard: NSPasteboard
    private var copiedChange: Int?

    init(pasteboard: NSPasteboard = .general) {
        self.pasteboard = pasteboard
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: nil) { [weak self] _ in
            self?.clearCopiedSecret()
        }
    }

    /// Beobachtet Eingaben in der App und prüft regelmäßig, ob sie noch benutzt wird.
    func watchActivity() {
        NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .rightMouseDown, .mouseMoved, .scrollWheel]) { [weak self] event in
            self?.lastActivity = Date()
            return event
        }
        Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in self?.clearIfIdle() }
    }

    var isComplete: Bool { batchSize > 0 && readIndexes.count == batchSize }
    var missing: String { (0..<batchSize).filter { !readIndexes.contains($0) }.map { "\($0 + 1)" }.joined(separator: ", ") }
    var exportable: [OTPAccount] { accounts.filter { selected.contains($0.id) && $0.unsupportedReason == nil } }

    func show(_ key: String.LocalizationValue, error: Bool = false) { message = String(localized: key); isError = error }

    func add(_ uri: String, fromCamera: Bool = false) {
        if seen.contains(uri) {
            if !fromCamera { show("Dieser QR-Code wurde schon gelesen.") }
            return
        }
        do {
            let batch = try MigrationBatch(uri: uri)
            if let id = batchID, id != batch.batchID || batchSize != batch.size {
                if uri != lastInvalid { show("Dieser QR-Code gehört zu einem anderen Export. Klicke auf „Zurücksetzen“, um neu zu beginnen.", error: true) }
                lastInvalid = uri
                return
            }
            seen.insert(uri)
            guard !readIndexes.contains(batch.index) else { return }
            batchID = batch.batchID
            batchSize = batch.size
            readIndexes.insert(batch.index)
            accounts += batch.accounts
            lastActivity = Date()
            selected.formUnion(batch.accounts.filter { $0.unsupportedReason == nil }.map(\.id))
            NSSound(named: "Glass")?.play()
            show("QR-Code \(batch.index + 1) von \(batch.size) gelesen, \(konten(batch.accounts.count)).")
        } catch {
            if uri != lastInvalid || !fromCamera {
                message = error.localizedDescription
                isError = true
            }
            lastInvalid = uri
        }
    }

    func add(imageData: Data) {
        let codes = QRReader.read(imageData: imageData)
        if codes.isEmpty { show("Im Bild wurde kein QR-Code erkannt.", error: true) }
        codes.forEach { add($0) }
    }

    func add(file: URL) {
        let access = file.startAccessingSecurityScopedResource()
        defer { if access { file.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: file) else { return show("„\(file.lastPathComponent)“ lässt sich nicht lesen.", error: true) }
        add(imageData: data)
    }

    func reset() {
        accounts = []; selected = []; message = nil; batchSize = 0
        readIndexes = []; batchID = nil; seen = []; lastInvalid = ""
    }

    // MARK: Zwischenablage

    func copySecret(_ account: OTPAccount) {
        pasteboard.prepareForNewContents(with: .currentHostOnly)  // nicht über die allgemeine Zwischenablage an andere Geräte
        pasteboard.setString(account.base32Secret, forType: .string)
        // Zwischenablage-Manager sollen den Wert nicht speichern.
        pasteboard.setString("", forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"))
        let change = pasteboard.changeCount
        copiedChange = change
        DispatchQueue.main.asyncAfter(deadline: .now() + 30) { if self.copiedChange == change { self.clearCopiedSecret() } }
        show("Secret von „\(account.title)“ kopiert. Die Zwischenablage wird in 30 Sekunden geleert.")
    }

    /// Leert die Zwischenablage nur, wenn dort noch das von uns kopierte Secret liegt.
    func clearCopiedSecret() {
        if let change = copiedChange, pasteboard.changeCount == change { pasteboard.clearContents() }
        copiedChange = nil
    }

    // MARK: Automatisches Leeren

    /// Setzt nach längerer Zeit ohne Nutzung alles zurück. Liefert true, wenn geleert wurde.
    @discardableResult
    func clearIfIdle(now: Date = Date()) -> Bool {
        guard !accounts.isEmpty, now.timeIntervalSince(lastActivity) >= Self.idleLimit else { return false }
        exporting = false
        reset()
        clearCopiedSecret()
        show("Die Konten wurden nach 5 Minuten ohne Nutzung aus der App entfernt.")
        return true
    }
}

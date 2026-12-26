import AppKit
import SwiftUI
import UniformTypeIdentifiers

@main
struct TOTPImportApp: App {
    var body: some Scene {
        Window("TOTP-Import", id: "main") { ContentView() }
            .defaultSize(width: 900, height: 600)
    }
}

func konten(_ n: Int) -> String { n == 1 ? "1 Konto" : "\(n) Konten" }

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

    var isComplete: Bool { batchSize > 0 && readIndexes.count == batchSize }
    var missing: String { (0..<batchSize).filter { !readIndexes.contains($0) }.map { "\($0 + 1)" }.joined(separator: ", ") }
    var exportable: [OTPAccount] { accounts.filter { selected.contains($0.id) && $0.unsupportedReason == nil } }

    func show(_ text: String, error: Bool = false) { message = text; isError = error }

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
            selected.formUnion(batch.accounts.filter { $0.unsupportedReason == nil }.map(\.id))
            NSSound(named: "Glass")?.play()
            show("QR-Code \(batch.index + 1) von \(batch.size) gelesen, \(konten(batch.accounts.count)).")
        } catch {
            if uri != lastInvalid || !fromCamera { show(error.localizedDescription, error: true) }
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

    func copySecret(_ account: OTPAccount) {
        let board = NSPasteboard.general
        board.clearContents()
        board.setString(account.base32Secret, forType: .string)
        // Zwischenablage-Manager sollen den Wert nicht speichern.
        board.setString("", forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"))
        let change = board.changeCount
        DispatchQueue.main.asyncAfter(deadline: .now() + 30) { if board.changeCount == change { board.clearContents() } }
        show("Secret von „\(account.title)“ kopiert. Die Zwischenablage wird in 30 Sekunden geleert.")
    }
}

struct ContentView: View {
    @StateObject private var model = Model()
    @StateObject private var camera = Camera()

    var body: some View {
        HStack(spacing: 0) {
            source.frame(width: 340).padding(20)
            Divider()
            list.frame(minWidth: 460, maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(minHeight: 500)
        .onAppear { camera.onCode = { model.add($0, fromCamera: true) } }
        .onChange(of: model.isComplete) { _, complete in if complete { camera.stop() } }
        .fileImporter(isPresented: $model.choosingFiles, allowedContentTypes: [.image], allowsMultipleSelection: true) { result in
            if case .success(let urls) = result { urls.forEach(model.add(file:)) }
        }
        .sheet(isPresented: $model.exporting) { ExportSheet(accounts: model.exportable) { model.show($0) } }
    }

    private var source: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("QR-Codes einlesen").font(.title2.bold())
            Text("In Google Authenticator: Menü → Konten übertragen → Konten exportieren. Zeige dann jeden QR-Code nacheinander in die Kamera.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)

            ZStack {
                RoundedRectangle(cornerRadius: 10).fill(.quaternary)
                if camera.isRunning {
                    CameraPreview(session: camera.session).clipShape(RoundedRectangle(cornerRadius: 10))
                } else {
                    VStack(spacing: 10) {
                        Image(systemName: "qrcode.viewfinder").font(.system(size: 44)).foregroundStyle(.secondary)
                        Text("Bilder hierher ziehen").foregroundStyle(.secondary)
                    }
                }
                if model.dropTargeted { RoundedRectangle(cornerRadius: 10).strokeBorder(Color.accentColor, lineWidth: 3) }
            }
            .frame(height: 230)
            .onDrop(of: [.fileURL, .image], isTargeted: $model.dropTargeted, perform: drop)

            HStack {
                Button(camera.isRunning ? "Kamera stoppen" : "Kamera starten") { camera.isRunning ? camera.stop() : camera.start() }
                Button("Bilder wählen …") { model.choosingFiles = true }
            }
            if camera.isRunning && camera.devices.count > 1 {
                Picker("Kamera", selection: Binding(get: { camera.selectedID }, set: camera.select)) {
                    ForEach(camera.devices, id: \.uniqueID) { Text($0.localizedName).tag($0.uniqueID) }
                }
            }
            if let problem = camera.problem { Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(.red) }
            if let message = model.message {
                Label(message, systemImage: model.isError ? "exclamationmark.triangle" : "checkmark.circle")
                    .foregroundStyle(model.isError ? Color.red : Color.primary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
    }

    private var list: some View {
        VStack(spacing: 0) {
            HStack {
                Text(model.batchSize == 0 ? "Noch keine Konten" : konten(model.accounts.count)).font(.headline)
                if model.batchSize > 0 && !model.isComplete {
                    Text("QR-Code \(model.missing) von \(model.batchSize) fehlt noch").foregroundStyle(.orange)
                }
                Spacer()
                Button("Zurücksetzen") { model.reset() }.disabled(model.batchSize == 0)
            }
            .padding(14)
            Divider()
            if model.accounts.isEmpty {
                Text("Eingelesene Konten erscheinen hier mit ihrem aktuellen Code. So kannst du sie mit dem Handy vergleichen.")
                    .foregroundStyle(.secondary).multilineTextAlignment(.center).padding(40)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                TimelineView(.periodic(from: Date(timeIntervalSince1970: 0), by: 1)) { timeline in
                    List(model.accounts) { row($0, now: timeline.date) }
                }
            }
            Divider()
            HStack {
                Text("\(model.exportable.count) ausgewählt").foregroundStyle(.secondary)
                Spacer()
                Button("Für KeePass speichern …") { model.exporting = true }
                    .buttonStyle(.borderedProminent).disabled(model.exportable.isEmpty)
            }
            .padding(14)
        }
    }

    private func row(_ account: OTPAccount, now: Date) -> some View {
        HStack(spacing: 12) {
            Toggle("\(account.title) exportieren", isOn: Binding(
                get: { model.selected.contains(account.id) },
                set: { if $0 { model.selected.insert(account.id) } else { model.selected.remove(account.id) } }))
                .labelsHidden().disabled(account.unsupportedReason != nil)
            VStack(alignment: .leading, spacing: 2) {
                Text(account.title).lineLimit(1)
                if let reason = account.unsupportedReason {
                    Text(reason).font(.caption).foregroundStyle(.orange)
                } else if account.username != account.title {
                    Text(account.username).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer()
            if account.unsupportedReason == nil {
                Text(account.code(at: now)).font(.system(.title3, design: .monospaced))
                Text("\(30 - Int(now.timeIntervalSince1970) % 30) s").font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary).frame(width: 30, alignment: .trailing)
                Button { model.copySecret(account) } label: { Image(systemName: "key") }
                    .buttonStyle(.borderless).help("Secret kopieren").accessibilityLabel("Secret von \(account.title) kopieren")
            }
        }
        .padding(.vertical, 3)
    }

    private func drop(_ providers: [NSItemProvider]) -> Bool {
        for provider in providers {
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                _ = provider.loadObject(ofClass: URL.self) { url, _ in
                    if let url { DispatchQueue.main.async { model.add(file: url) } }
                }
            } else {
                provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, _ in
                    if let data { DispatchQueue.main.async { model.add(imageData: data) } }
                }
            }
        }
        return true
    }
}

// Kein @State: dessen Makro fehlt in den Command Line Tools ohne Xcode.
final class ExportForm: ObservableObject {
    @Published var password = ""
    @Published var repeated = ""
    @Published var problem: String?
    @Published var format = TargetFormat.keePassXC
}

struct ExportSheet: View {
    let accounts: [OTPAccount]
    let done: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @StateObject private var form = ExportForm()

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Verschlüsselte Datei erstellen").font(.title3.bold())
            Text("Wähle dein Programm und lege ein Passwort für die Übergabedatei fest. Das Programm fragt beim Übernehmen danach.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Picker("Programm", selection: $form.format) { ForEach(TargetFormat.allCases) { Text($0.rawValue).tag($0) } }
            SecureField("Passwort (mindestens 10 Zeichen)", text: $form.password)
            SecureField("Passwort wiederholen", text: $form.repeated)
            if let text = form.problem ?? (!form.repeated.isEmpty && form.password != form.repeated ? "Die Passwörter stimmen nicht überein." : nil) {
                Text(text).foregroundStyle(.red)
            }
            HStack {
                Spacer()
                Button("Abbrechen", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Speichern …", action: save).keyboardShortcut(.defaultAction)
                    .disabled(form.password.count < 10 || form.password != form.repeated)
            }
        }
        .textFieldStyle(.roundedBorder).padding(20).frame(width: 400)
    }

    private func save() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "google-authenticator.kdbx"
        panel.allowedContentTypes = [UTType(filenameExtension: "kdbx") ?? .data]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try KDBXWriter.database(accounts: accounts, password: form.password, format: form.format).write(to: url, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            done("\(konten(accounts.count)) gespeichert. Übernimm die Datei jetzt in \(form.format.appName) in deine Datenbank.")
            dismiss()
        } catch {
            form.problem = "Speichern fehlgeschlagen: \(error.localizedDescription)"
        }
    }
}

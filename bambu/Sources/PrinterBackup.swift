import Foundation
import Security
import SwiftUI
import UniformTypeIdentifiers

/// A printer the app knows. Its access code is in the keychain (PrinterCodeStore).
struct SavedPrinter: Codable, Identifiable, Equatable {
    let host: String
    let serial: String
    let model: String

    var id: String { serial.uppercased() }
    var name: String { model.isEmpty ? host : model }

    static let key = "printLANSavedPrinters"

    static var all: [SavedPrinter] {
        get {
            guard let data = UserDefaults.standard.data(forKey: key) else { return [] }
            return (try? JSONDecoder().decode([SavedPrinter].self, from: data)) ?? []
        }
        set {
            if let data = try? JSONEncoder().encode(newValue) { UserDefaults.standard.set(data, forKey: key) }
        }
    }
}

/// Everything one would have to enter again: the printers with their access codes, the app's
/// settings, and the slicer's own presets and preferences.
struct PrinterBackup: Codable {
    struct Printer: Codable {
        var host: String
        var serial: String
        var model: String
        var code: String
        var camera: String?
    }

    enum Value: Codable {
        case bool(Bool), number(Double), text(String)

        init(from decoder: Decoder) throws {
            let box = try decoder.singleValueContainer()
            if let value = try? box.decode(Bool.self) { self = .bool(value) }
            else if let value = try? box.decode(Double.self) { self = .number(value) }
            else { self = .text(try box.decode(String.self)) }
        }

        func encode(to encoder: Encoder) throws {
            var box = encoder.singleValueContainer()
            switch self {
            case .bool(let value): try box.encode(value)
            case .number(let value): try box.encode(value)
            case .text(let value): try box.encode(value)
            }
        }
    }

    enum Problem: LocalizedError {
        case notABackup, tooNew, tooLarge

        var errorDescription: String? {
            switch self {
            case .notABackup: "This file isn’t a PrintDeck backup."
            case .tooNew: "This backup comes from a newer PrintDeck. Update the app first."
            case .tooLarge: "This file is too large to be a PrintDeck backup."
            }
        }
    }

    static let format = "printdeck-backup"

    var format = Self.format
    var version = 1
    var created = Date()
    var printers: [Printer] = []
    var settings: [String: Value] = [:]
    /// The slicer's files by their path in its data folder.
    var slicer: [String: Data] = [:]

    // MARK: What goes in

    private static let switches = ["printerAutoConnect", "printerAutoPlayCamera", "printLANLiveActivity", "printLANPrintAlerts",
                                   PrintKeepAlive.enabledKey, PrintKeepAlive.locationKey, PrintKeepAlive.saverKey]
    private static let numbers = [PrintUpdates.clearKey, "printLANPrintDefaults"] + whole
    private static let whole = [PrintPlan.gapKey, PrintPlan.leaveKey, PrintPlan.backKey]
    private static let texts = ["printerHost", "printerSerial", "printerModel", PrintLANAccent.key, PrintLANAccent.hexKey, recipes]
    /// The slicer's recipes (feature/sidebar), which are of use only with the presets they name.
    private static let recipes = "printDeckRecipes"

    static func current(slicer: Bool) -> PrinterBackup {
        let defaults = UserDefaults.standard
        var backup = PrinterBackup()
        backup.printers = SavedPrinter.all.map { printer in
            let camera = PrinterCodeStore.read(serial: printer.serial, service: .camera)
            return Printer(host: printer.host, serial: printer.serial, model: printer.model,
                           code: PrinterCodeStore.read(serial: printer.serial), camera: camera.isEmpty ? nil : camera)
        }
        for key in switches { if let value = defaults.object(forKey: key) as? Bool { backup.settings[key] = .bool(value) } }
        for key in numbers { if let value = defaults.object(forKey: key) as? Double { backup.settings[key] = .number(value) } }
        for key in texts where slicer || key != recipes { if let value = defaults.string(forKey: key) { backup.settings[key] = .text(value) } }
        if slicer { backup.slicer = slicerFiles() }
        return backup
    }

    /// Presets of one's own in the slicer (user/<id>/{machine,filament,process}/<name>.json).
    var presetCount: Int { slicer.keys.filter { $0.hasPrefix("user/") && $0.hasSuffix(".json") }.count }

    // MARK: The file

    func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(self)
    }

    static func decoded(_ data: Data) throws -> PrinterBackup {
        struct Head: Decodable { let format: String; let version: Int }
        guard let head = try? JSONDecoder().decode(Head.self, from: data), head.format == format else { throw Problem.notABackup }
        guard head.version <= 1 else { throw Problem.tooNew }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        do { return try decoder.decode(PrinterBackup.self, from: data) } catch { throw Problem.notABackup }
    }

    static func read(_ url: URL) throws -> PrinterBackup {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        if let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > 60_000_000 { throw Problem.tooLarge }
        return try decoded(Data(contentsOf: url))
    }

    // MARK: Restoring

    /// Puts the printers and the settings in place. Printers the backup does not have stay.
    func apply() {
        let defaults = UserDefaults.standard
        var saved = SavedPrinter.all
        for printer in printers where !printer.serial.isEmpty {
            let entry = SavedPrinter(host: printer.host, serial: printer.serial.uppercased(), model: printer.model)
            if let index = saved.firstIndex(where: { $0.id == entry.id }) { saved[index] = entry } else { saved.append(entry) }
            if !printer.code.isEmpty { _ = PrinterCodeStore.save(printer.code, serial: printer.serial) }
            if let camera = printer.camera { _ = PrinterCodeStore.save(camera, serial: printer.serial, service: .camera) }
        }
        SavedPrinter.all = saved
        for (key, value) in settings {
            // Only the app's own settings, each of its own kind.
            switch value {
            case .bool(let value) where Self.switches.contains(key): defaults.set(value, forKey: key)
            case .number(let value) where key == "printLANPrintDefaults": defaults.set(Int(exactly: value) ?? 15, forKey: key)
            case .number(let value) where Self.whole.contains(key):
                if let value = Int(exactly: value), (0..<1440).contains(value) { defaults.set(value, forKey: key) }
            case .number(let value) where Self.numbers.contains(key): defaults.set(value, forKey: key)
            case .text(let value) where Self.texts.contains(key): defaults.set(value, forKey: key)
            default: break
            }
        }
        if !slicer.isEmpty { try? encoded().write(to: Self.pending, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]) }
    }

    // MARK: The slicer's files

    private static var support: URL {
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appending(path: "orca", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    private static var data: URL { support.appending(path: "data", directoryHint: .isDirectory) }
    private static var pending: URL { support.appending(path: "restore-pending.json") }

    private static func slicerFiles() -> [String: Data] {
        var files: [String: Data] = [:]
        let conf = data.appending(path: "OrcaSlicer.conf")
        if let bytes = try? Data(contentsOf: conf) { files["OrcaSlicer.conf"] = bytes }
        let user = data.appending(path: "user", directoryHint: .isDirectory)
        // Relative paths, whichever way the system spells the folder (/var, /private/var).
        for name in (try? FileManager.default.subpathsOfDirectory(atPath: user.path(percentEncoded: false))) ?? [] {
            guard ["json", "info"].contains((name as NSString).pathExtension),
                  let bytes = try? Data(contentsOf: user.appending(path: name)), bytes.count < 5_000_000 else { continue }
            files["user/" + name] = bytes
        }
        return files
    }

    /// The slicer holds its presets in memory and writes them back, so its files are put in place
    /// before it starts: called first thing at the app's launch.
    static func applyPending() {
        guard let bytes = try? Data(contentsOf: pending) else { return }
        try? FileManager.default.removeItem(at: pending)
        guard let backup = try? decoded(bytes) else { return }
        for (path, content) in backup.slicer {
            let parts = path.split(separator: "/", omittingEmptySubsequences: false)
            guard path == "OrcaSlicer.conf" || (parts.first == "user" && parts.count > 1),
                  !parts.contains(where: { $0.isEmpty || $0 == "." || $0 == ".." }) else { continue }
            let target = data.appending(path: path)
            try? FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? content.write(to: target, options: .atomic)
        }
    }

    // MARK: The copy on this iPhone

    // The keychain outlives the app, so a PrintDeck installed again finds its printers there.
    private static let keychain: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "com.gillsaab.printdeck.backup",
        kSecAttrAccount as String: "settings",
    ]
    private static let knownKey = "printDeckInstalled"

    static func keepOnPhone() {
        guard !SavedPrinter.all.isEmpty else {
            SecItemDelete(keychain as CFDictionary)
            return
        }
        guard let bytes = try? current(slicer: false).encoded() else { return }
        let status = SecItemUpdate(keychain as CFDictionary, [kSecValueData as String: bytes] as CFDictionary)
        guard status == errSecItemNotFound else { return }
        var item = keychain
        item[kSecValueData as String] = bytes
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(item as CFDictionary, nil)
    }

    /// At the first start of a new install alone, so that a printer one removed stays removed.
    static func restoreAfterInstall() {
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: knownKey) else { return }
        defaults.set(true, forKey: knownKey)
        guard SavedPrinter.all.isEmpty, (defaults.string(forKey: "printerHost") ?? "").isEmpty else { return }
        var request = keychain
        request[kSecReturnData as String] = true
        var item: CFTypeRef?
        guard SecItemCopyMatching(request as CFDictionary, &item) == errSecSuccess, let bytes = item as? Data,
              let backup = try? decoded(bytes) else { return }
        backup.apply()
    }
}

/// The backup as the Files app saves it.
struct PrinterBackupDocument: FileDocument {
    static let readableContentTypes: [UTType] = [.json]
    let data: Data

    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws { data = configuration.file.regularFileContents ?? Data() }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}

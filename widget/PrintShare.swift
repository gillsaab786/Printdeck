import Foundation
import Security

// Compiled into both the app and the widget extension.

/// What the Home Screen widget shows.
struct PrintSnapshot: Codable, Equatable {
    var printer: String
    /// "Printing", "Paused", "Finished" and so on.
    var status: String
    var active: Bool
    var paused: Bool
    var name: String?
    var progress: Int?
    var startedAt: Date?
    var finishAt: Date?
    var minutesLeft: Int?
    /// The next of the queue, and what is left to print in all.
    var next: String?
    var nextMinutes: Int?
    var waiting: Int
    var waitingMinutes: Int
    /// The plate has to be cleared before the queue goes on.
    var clearPlate: Bool
    var accent: String
    var updatedAt: Date
}

/// Hands the widget its data as Now Feed+ does: through the app group, whose name a sideloading
/// tool may change, and through the keychain for when the tool dropped the group.
enum PrintShare {
    private static let group = "group.com.gillsaab.printdeck"
    private static let file = "widget.json"
    private static let service = "com.gillsaab.printdeck.widget"

    // MARK: The app group

    // Read once and never changed.
    private nonisolated(unsafe) static let entitlements: [String: Any] = {
        guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
              let data = try? Data(contentsOf: url),
              let start = data.range(of: Data("<?xml".utf8)),
              let end = data.range(of: Data("</plist>".utf8), in: start.lowerBound..<data.endIndex),
              let plist = try? PropertyListSerialization.propertyList(from: data[start.lowerBound..<end.upperBound], format: nil) as? [String: Any]
        else { return [:] }
        return plist["Entitlements"] as? [String: Any] ?? [:]
    }()

    private static let folder: URL? = {
        let signed = entitlements["com.apple.security.application-groups"] as? [String] ?? []
        let ours = signed.first { $0.lowercased().contains("printdeck") }
        for name in [ours, group].compactMap({ $0 }) {
            if let url = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: name) { return url }
        }
        return nil
    }()

    // MARK: The keychain

    /// This process's own keychain group ("TEAM.bundle.id"), told by where an item of it goes.
    private static let ownGroup: String? = {
        let probe: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service + ".probe",
            kSecAttrAccount as String: "probe",
        ]
        var ask = probe
        ask[kSecReturnAttributes as String] = true
        var found: CFTypeRef?
        var status = SecItemCopyMatching(ask as CFDictionary, &found)
        if status == errSecItemNotFound {
            ask[kSecValueData as String] = Data([1])
            ask[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            status = SecItemAdd(ask as CFDictionary, &found)
        }
        guard status == errSecSuccess else { return nil }
        return (found as? [String: Any])?[kSecAttrAccessGroup as String] as? String
    }()

    /// The groups the app and the widget may share, the best first.
    private static let keychainGroups: [String] = {
        let signed = entitlements["keychain-access-groups"] as? [String] ?? []
        guard let known = ownGroup ?? signed.first, let dot = known.firstIndex(of: ".") else { return [] }
        let team = known[...dot]
        var bundle = Bundle.main.bundleIdentifier ?? "com.gillsaab.printdeck"
        if Bundle.main.bundleURL.pathExtension == "appex", let last = bundle.lastIndex(of: ".") { bundle = String(bundle[..<last]) }
        let shared = ["\(team)com.gillsaab.printdeck.shared", "\(team)\(bundle)"]
        return shared.contains(known) ? shared : shared + [known]
    }()

    private static func item(_ group: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: "data",
            kSecAttrAccessGroup as String: group,
        ]
    }

    private static func keep(_ data: Data, in group: String) -> Bool {
        let status = SecItemUpdate(item(group) as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        guard status == errSecItemNotFound else { return status == errSecSuccess }
        var new = item(group)
        new[kSecValueData as String] = data
        new[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        return SecItemAdd(new as CFDictionary, nil) == errSecSuccess
    }

    // MARK: Both

    /// False when neither way is open, so the widget cannot show anything.
    @discardableResult
    static func save(_ snapshot: PrintSnapshot) -> Bool {
        guard let data = try? JSONEncoder().encode(snapshot) else { return false }
        if let folder, (try? data.write(to: folder.appending(path: file), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])) != nil {
            return true
        }
        // Every group that takes it: which of them the widget can read is not known here.
        return keychainGroups.map { keep(data, in: $0) }.contains(true)
    }

    static func load() -> PrintSnapshot? {
        if let folder, let data = try? Data(contentsOf: folder.appending(path: file)),
           let snapshot = try? JSONDecoder().decode(PrintSnapshot.self, from: data) { return snapshot }
        for group in keychainGroups {
            var ask = item(group)
            ask[kSecReturnData as String] = true
            var found: CFTypeRef?
            if SecItemCopyMatching(ask as CFDictionary, &found) == errSecSuccess, let data = found as? Data,
               let snapshot = try? JSONDecoder().decode(PrintSnapshot.self, from: data) { return snapshot }
        }
        return nil
    }

    /// For the settings: how the widget gets its data on this install.
    static var way: String {
        folder != nil ? "Ready" : keychainGroups.isEmpty ? "Blocked by the installer" : "Ready (through the keychain)"
    }
}

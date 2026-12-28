// The app of the quick check (check-project.py): the pages of the printer module without the slicer.
#if DEBUG
@testable import BambuPrint
#else
import BambuPrint
#endif
import SwiftUI

@main struct CheckApp: App {
    init() {
        #if DEBUG
        if CommandLine.arguments.contains("-selftest") { SelfTest.run() }
        #endif
        BambuHub.shared.start()
    }

    var body: some Scene { WindowGroup { Page().preferredColorScheme(.dark) } }
}

struct Page: View {
    @State private var tab = UserDefaults.standard.integer(forKey: "page")

    var body: some View {
        #if DEBUG
        if tab == 9 { PrinterDemoView() } else { tabs }
        #else
        tabs
        #endif
    }

    private var tabs: some View {
        ZStack(alignment: .bottom) {
            Group { if tab == 4 {
                PrintDeckSettings(onOpenSlicerPreferences: {}, onOpenPrinterSetup: {}, onOpenProject: {}, onOpenAbout: {})
            } else {
                BambuPrinterTab()
            } }
            .safeAreaInset(edge: .bottom, spacing: 0) { Color.clear.frame(height: PhoneTabBar.height) }
            PhoneTabBar(items: [
                .init(id: 0, title: "Home", icon: "house"), .init(id: 1, title: "Prepare", icon: "cube"),
                .init(id: 2, title: "Preview", icon: "square.3.layers.3d"), .init(id: 3, title: "Device", icon: "printer"),
                .init(id: 4, title: "Settings", icon: "gearshape"),
            ], selected: tab) { tab = $0 }
        }
    }
}

#if DEBUG
/// Backs up, wipes and restores, as one does around a new install.
@MainActor enum SelfTest {
    static func run() {
        var failures: [String] = []
        func check(_ ok: Bool, _ what: String) { if !ok { failures.append(what) } }
        let defaults = UserDefaults.standard
        let data = URL.applicationSupportDirectory.appending(path: "orca/data")
        let preset = data.appending(path: "user/default/process/Ironing.json")
        try? FileManager.default.createDirectory(at: preset.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? Data("{\"ironing_flow\":\"20%\"}".utf8).write(to: preset)
        try? Data("conf".utf8).write(to: data.appending(path: "OrcaSlicer.conf"))
        let printer = SavedPrinter(host: "192.168.1.50", serial: "039TEST00000001", model: "Bambu Lab A1")
        SavedPrinter.all = [printer]
        check(PrinterCodeStore.save("12345678", serial: printer.serial), "keychain")
        defaults.set(printer.host, forKey: "printerHost")
        defaults.set(printer.serial, forKey: "printerSerial")
        defaults.set(printer.model, forKey: "printerModel")
        defaults.set(false, forKey: PrintKeepAlive.enabledKey)
        defaults.set(1.0, forKey: PrintUpdates.clearKey)
        defaults.set(17, forKey: "printLANPrintDefaults")
        PrinterBackup.keepOnPhone()
        let file = try! PrinterBackup.current(slicer: true).encoded()

        func wipe() {
            defaults.removePersistentDomain(forName: Bundle.main.bundleIdentifier!)
            PrinterCodeStore.delete(serial: printer.serial)
            try? FileManager.default.removeItem(at: data)
        }
        func restored(_ how: String) {
            check(SavedPrinter.all == [printer], how + ": printer")
            check(PrinterCodeStore.read(serial: printer.serial) == "12345678", how + ": access code")
            check(defaults.string(forKey: "printerHost") == printer.host, how + ": address")
            check(defaults.object(forKey: PrintKeepAlive.enabledKey) as? Bool == false, how + ": background off")
            check(defaults.object(forKey: PrintUpdates.clearKey) as? Double == 1, how + ": glass")
            check(defaults.integer(forKey: "printLANPrintDefaults") == 17, how + ": print options")
        }
        wipe()
        check(SavedPrinter.all.isEmpty, "wiped")
        do { try PrinterBackup.decoded(file).apply() } catch { failures.append("\(error)") }
        PrinterBackup.applyPending()
        restored("file")
        check((try? String(contentsOf: preset, encoding: .utf8))?.contains("20%") == true, "file: preset")
        check((try? String(contentsOf: data.appending(path: "OrcaSlicer.conf"), encoding: .utf8)) == "conf", "file: preferences")

        wipe()
        PrinterBackup.restoreAfterInstall()
        restored("new install")

        // A file that reaches outside the slicer's folder, and one that is no backup.
        var bad = PrinterBackup()
        bad.slicer = ["user/../../escaped.json": Data("x".utf8)]
        bad.apply()
        PrinterBackup.applyPending()
        check(!FileManager.default.fileExists(atPath: URL.applicationSupportDirectory.appending(path: "orca/escaped.json").path), "path outside")
        check((try? PrinterBackup.decoded(Data("{\"format\":\"other\",\"version\":1}".utf8))) == nil, "foreign file")
        let text = failures.isEmpty ? "PASSED" : "FAILED: " + failures.joined(separator: ", ")
        try? text.write(to: URL.documentsDirectory.appending(path: "selftest.txt"), atomically: true, encoding: .utf8)
        exit(0)
    }
}
#endif

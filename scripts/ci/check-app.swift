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
        if CommandLine.arguments.contains("-selftest") { Task { await SelfTest.run() } }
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
            } else if tab == 5 {
                PrintsTab {}
            } else {
                BambuPrinterTab()
            } }
            .safeAreaInset(edge: .bottom, spacing: 0) { Color.clear.frame(height: PhoneTabBar.height) }
            PhoneTabBar(items: [
                .init(id: 0, title: "Home", icon: "house"), .init(id: 1, title: "Prepare", icon: "cube"),
                .init(id: 2, title: "Preview", icon: "square.3.layers.3d"), .init(id: 3, title: "Device", icon: "printer"),
                .init(id: 5, title: "Prints", icon: "square.stack", badge: 3),
                .init(id: 4, title: "Settings", icon: "gearshape"),
            ], selected: tab) { tab = $0 }
        }
    }
}

#if DEBUG
/// Backs up, wipes and restores, as one does around a new install.
@MainActor enum SelfTest {
    static func run() async {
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
        await queue(check)
        let text = failures.isEmpty ? "PASSED" : "FAILED: " + failures.joined(separator: ", ")
        try? text.write(to: URL.documentsDirectory.appending(path: "selftest.txt"), atomically: true, encoding: .utf8)
        exit(0)
    }

    /// The queue against reports of a printer that is not there.
    private static func queue(_ check: (Bool, String) -> Void) async {
        typealias Report = PrintLibrary.Report
        let library = PrintLibrary(hub: .shared)
        for name in ["AirPods case", "Exhaust shroud", "Window vent plate"] {
            let file = Bundle.main.resourceURL!.appending(path: "prints/\(name).gcode.3mf")
            let problem = await library.add(file, name: name + ".gcode.3mf")
            check(problem == nil, "add \(name): \(problem ?? "")")
        }
        check(library.prints.map(\.minutes) == [90, 383, 260], "times \(library.prints.map(\.minutes))")
        check(library.prints.first?.name == "AirPods case" && library.prints.first?.grams == 38.2, "name and weight")
        guard library.prints.count == 3 else { return }
        let (a, b, c) = (library.prints[0].id, library.prints[1].id, library.prints[2].id)
        library.move(from: IndexSet(integer: 2), to: 0)
        check(library.remaining.map(\.id) == [c, a, b], "moved up")
        library.move(from: IndexSet(integer: 0), to: 3)
        check(library.remaining.map(\.id) == [a, b, c], "moved down")

        // Without a printer nothing is sent, and it says so.
        library.begin([a, c])
        check(library.run?.stage == .stopped && library.run?.reason?.contains("connected") == true, "no printer")
        check(library.next?.id == c, "next is the other chosen one")
        library.end()
        check(library.run == nil, "ended")

        // As if the printer had taken the first.
        library.begin([a, c])
        check(library.advance(Report(state: "IDLE", inProgress: false, startedHere: false)) == nil && library.run?.stage == .stopped, "waits for the start")
        _ = library.advance(Report(state: "PREPARE", file: "a", inProgress: true, startedHere: true))
        _ = library.advance(Report(state: "RUNNING", file: "a", inProgress: true, startedHere: true))
        check(library.run?.stage == .printing, "printing")
        let told = library.advance(Report(state: "FINISH", file: "a", inProgress: false, startedHere: false))
        check(told?.contains("Clear the plate") == true && told?.contains("Window vent plate") == true, "tells to clear the plate")
        for _ in 0..<20 { _ = library.advance(Report(state: "FINISH", file: "a", inProgress: false, startedHere: false)) }
        check(library.run?.stage == .clearPlate && library.run?.current == nil, "never goes on by itself")
        check(library.print(a)?.outcome == .printed && library.print(a)?.timesPrinted == 1, "printed once")
        check(library.remaining.map(\.id) == [b, c], "two remain")
        check(PrintLibrary(hub: .shared).run == library.run && PrintLibrary(hub: .shared).prints == library.prints, "kept over a restart")

        // The second fails; the queue stands still.
        library.startNext()
        _ = library.advance(Report(state: "RUNNING", file: "c", inProgress: true, startedHere: true))
        _ = library.advance(Report(state: "FAILED", file: "c", inProgress: false, startedHere: false))
        check(library.run == nil && library.print(c)?.outcome == .failed, "failed")

        // Skip leaves it out rather than starting it again.
        library.begin([b, c])
        library.skip()
        check(library.run?.current == c, "skipped to the other")
        library.end()

        // Another print in between: not taken for ours.
        library.begin([b])
        _ = library.advance(Report(state: "RUNNING", file: "b", inProgress: true, startedHere: true))
        _ = library.advance(Report(state: "FINISH", file: "other", inProgress: false, startedHere: false))
        check(library.print(b)?.outcome == .unknown, "someone else's print")
        library.printAgain(a)
        check(library.remaining.map(\.id) == [b, c, a] && library.print(a)?.timesPrinted == 1, "again")

        // As the screenshots show it: one printed, one waiting for the plate.
        library.markPrinted(a)
        library.begin([b, c])
        _ = library.advance(Report(state: "RUNNING", file: "b", inProgress: true, startedHere: true))
        _ = library.advance(Report(state: "FINISH", file: "b", inProgress: false, startedHere: false))
        library.printAgain(a)
    }
}
#endif

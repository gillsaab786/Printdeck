// The app of the quick check (check-project.py): the pages of the printer module without the slicer.
#if DEBUG
@testable import BambuPrint
#else
import BambuPrint
#endif
import SwiftUI
import WidgetKit

@main struct CheckApp: App {
    init() {
        #if DEBUG
        if CommandLine.arguments.contains("-selftest") { Task { await SelfTest.run() } }
        #endif
        BambuHub.shared.start()
    }

    var body: some Scene { WindowGroup { Page().preferredColorScheme(.dark) } }
}

/// A step, in the slicer's own file of triangles.
enum SelfTestMesh {
    static let picture: Data? = {
        var data = Data("OMSH".utf8)
        func add(_ value: UInt32) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        var points: [(Float, Float, Float)] = [], sides: [(UInt32, UInt32, UInt32)] = []
        for (x, y, z, w, d, h) in [(0, 0, 0, 60, 60, 10), (0, 30, 10, 60, 30, 25)] as [(Float, Float, Float, Float, Float, Float)] {
            let first = UInt32(points.count)
            for i in 0..<8 { points.append((x + (i & 4 != 0 ? w : 0), y + (i & 2 != 0 ? d : 0), z + (i & 1 != 0 ? h : 0))) }
            for (a, b, c) in [(0, 1, 3), (0, 3, 2), (4, 6, 7), (4, 7, 5), (0, 4, 5), (0, 5, 1), (2, 3, 7), (2, 7, 6), (0, 2, 6), (0, 6, 4), (1, 5, 7), (1, 7, 3)] as [(UInt32, UInt32, UInt32)] {
                sides.append((first + a, first + b, first + c))
            }
        }
        add(1)
        add(UInt32(points.count))
        add(UInt32(sides.count))
        for (x, y, z) in points { for value in [x, y, z] { add(value.bitPattern) } }
        for (a, b, c) in sides { for value in [a, b, c] { add(value) } }
        let file = URL.temporaryDirectory.appending(path: "step.mesh")
        try? data.write(to: file)
        return PartPicture.draw(mesh: file)
    }()
}

struct Page: View {
    @State private var tab = UserDefaults.standard.integer(forKey: "page")

    var body: some View {
        #if DEBUG
        if tab == 9 { PrinterDemoView() } else if tab == 6 {
            PrintPlanner(library: BambuHub.shared.library, connection: BambuHub.shared.connection, prints: BambuHub.shared.library.remaining) { _ in }
        } else if tab == 8 { PrintsTab(page: .list).environment(\.tabBarRoom, PhoneTabBar.height) } else if tab == 7 { WidgetLooks() } else { tabs }
        #else
        tabs
        #endif
    }

    private var tabs: some View {
        ZStack(alignment: .bottom) {
            Group { if tab == 4 {
                PrintDeckSettings(onOpenSlicerPreferences: {}, onOpenPrinterSetup: {}, onOpenProject: {}, onOpenAbout: {})
            } else if tab == 5 {
                PrintsTab(onOpenDevice: {}, settings: PrintSettings(printer: "A1", process: "0.20mm Standard @BBL A1", filament: "Bambu PETG Basic @BBL A1", plate: "PEI"),
                          setup: PlateSetup(filaments: [PlateSetup.Filament(name: "Bambu PLA Basic @BBL A1", color: "#FF6A13")], byObject: false),
                          bed: PlateBed(width: 256, depth: 256, height: 256, gap: 5, turns: false),
                          shape: { file in PartShape(size: file.lastPathComponent.hasPrefix("P1") ? [60, 60, 4] : [80, 40, 4], picture: SelfTestMesh.picture) }, fits: { _ in true },
                          estimate: { _, progress in
                              progress(0.4)
                              try? await Task.sleep(for: .seconds(60))
                              return .cancelled
                          })
            } else {
                BambuPrinterTab()
            } }
            .environment(\.tabBarRoom, PhoneTabBar.height)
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
/// The widget in its sizes, during a print and between two.
struct WidgetLooks: View {
    private func snapshot(active: Bool) -> PrintSnapshot {
        PrintSnapshot(printer: "Bambu Lab A1", status: active ? "Printing" : "Finished", active: active, paused: false, name: "Exhaust shroud",
                      progress: 62, startedAt: active ? Date().addingTimeInterval(-7000) : nil,
                      finishAt: active ? Date().addingTimeInterval(4300) : nil, minutesLeft: 72, next: "AirPods case", nextMinutes: 90,
                      waiting: 3, waitingMinutes: 560, clearPlate: !active, accent: "#00D4F5", updatedAt: Date())
    }

    private func look(_ family: WidgetFamily, _ active: Bool, _ width: CGFloat, _ height: CGFloat) -> some View {
        HomeView(entry: PrintEntry(date: Date(), print: snapshot(active: active)), family: family)
            .padding(16).frame(width: width, height: height)
            .background(Color(red: 0.07, green: 0.07, blue: 0.08), in: RoundedRectangle(cornerRadius: 24))
    }

    var body: some View {
        VStack(spacing: 20) {
            HStack(spacing: 20) { look(.systemSmall, true, 170, 170); look(.systemSmall, false, 170, 170) }
            look(.systemMedium, true, 364, 170)
            look(.systemMedium, false, 364, 170)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.gray)
    }
}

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
        await project(check)
        plan(check)
        together(check)
        await card(check)
        widget(check)
        let text = failures.isEmpty ? "PASSED" : "FAILED: " + failures.joined(separator: ", ")
        try? text.write(to: URL.documentsDirectory.appending(path: "selftest.txt"), atomically: true, encoding: .utf8)
        exit(0)
    }

    /// The queue against reports of a printer that is not there.
    private static func queue(_ check: (Bool, String) -> Void) async {
        typealias Report = PrintLibrary.Report
        // From nothing, however often the check is started.
        let saved = URL.applicationSupportDirectory.appending(path: "PrintDeck/Prints")
        for file in (try? FileManager.default.contentsOfDirectory(at: saved, includingPropertiesForKeys: nil)) ?? [] { try? FileManager.default.removeItem(at: file) }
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

        // Two copies: the same one comes again, only after the tap, and is printed after the second.
        library.setCopies(b, to: 2)
        library.begin([b])
        check(library.queued.count == 1, "one more copy")
        _ = library.advance(Report(state: "RUNNING", file: "b", inProgress: true, startedHere: true))
        check(library.next?.id == b, "the next is its copy")
        let copy = library.advance(Report(state: "FINISH", file: "b", inProgress: false, startedHere: false))
        check(copy?.contains("(1 of 2)") == true, "told which copy: \(copy ?? "")")
        check(library.run?.stage == .clearPlate && library.next?.id == b && library.print(b)?.remaining == true, "waits before the second copy")
        library.startNext()
        _ = library.advance(Report(state: "RUNNING", file: "b", inProgress: true, startedHere: true))
        _ = library.advance(Report(state: "FINISH", file: "b", inProgress: false, startedHere: false))
        check(library.run == nil && library.print(b)?.outcome == .printed && library.print(b)?.copiesDone == 2, "both copies")
        // "Stop after this one" leaves the other copies for later.
        library.printAgain(b)
        library.setCopies(b, to: 3)
        library.begin([b])
        _ = library.advance(Report(state: "RUNNING", file: "b", inProgress: true, startedHere: true))
        library.end()
        check(library.queued.count == 0 && library.next == nil, "nothing after it")
        _ = library.advance(Report(state: "FINISH", file: "b", inProgress: false, startedHere: false))
        check(library.run == nil && library.print(b)?.copiesLeft == 2, "two copies left")
        // A copy that fails is not counted, and the queue stands still.
        library.begin([b])
        _ = library.advance(Report(state: "RUNNING", file: "b", inProgress: true, startedHere: true))
        _ = library.advance(Report(state: "FAILED", file: "b", inProgress: false, startedHere: false))
        check(library.run?.stage == .stopped && library.print(b)?.copiesLeft == 2, "a failed copy")
        library.end()
        library.markPrinted(b)
        library.printAgain(b)

        // Folders.
        let folder = library.addFolder(" Charging station ")
        check(folder != nil && library.addFolder("charging station") == folder && library.addFolder(" ") == nil, "folder")
        library.printAgain(a)
        library.put(a, in: folder)
        library.put(b, in: folder)
        let others = library.remaining.map(\.id)
        library.move(from: IndexSet(integer: 0), to: 2, in: folder)
        let ours = library.remaining.filter { $0.folder == folder }.map(\.id)
        check(ours == others.filter { $0 != c }.reversed() && library.remaining.firstIndex { $0.id == c } == others.firstIndex(of: c), "moved within the folder")
        library.setCopies(b, to: 3)
        library.countCopy(b)
        library.markPrinted(a)
        check(library.progress(of: folder!) == (2, 4), "folder progress \(library.progress(of: folder!))")
        check(PrintLibrary(hub: .shared).folders == library.folders, "folders kept")
        library.addFolder("Exhaust shroud")
        library.markPrinted(b)
        library.printAgain(b)

        library.begin([b, c])
        _ = library.advance(Report(state: "RUNNING", file: "b", inProgress: true, startedHere: true))
        _ = library.advance(Report(state: "FINISH", file: "b", inProgress: false, startedHere: false))
        library.printAgain(a)
        library.setCopies(a, to: 4)
    }

    /// A project out of an archive, its parts sliced one by one, and an index of the version before.
    private static func project(_ check: (Bool, String) -> Void) async {
        typealias Library = PrintLibrary
        check(Library.title(ofArchive: "Vent_PETG-9.zip", paths: ["Avalon_Q_vent/P1.stl", "Avalon_Q_vent/P2.stl"]) == "Avalon Q vent", "name of its folder")
        check(Library.title(ofArchive: "Vent_PETG-9.zip", paths: ["P1.stl", "b/P2.stl"]) == "Vent PETG", "name of its file")
        check(Library.title(ofArchive: "Vent (2).zip", paths: ["P1.stl"]) == "Vent" && Library.title(ofModel: "P1_port_tile.stl") == "P1 port tile", "readable names")
        let library = Library(hub: .shared)
        let before = library.folders.count
        let files = ["P1_port_tile.stl", "P2_tile_200.stl"].map { name in
            let url = FileManager.default.temporaryDirectory.appending(path: name)
            try? Data("solid x\nendsolid x".utf8).write(to: url)
            return (url: url, name: name)
        }
        guard case .success(let saved) = await library.addModels(files, project: "Avalon Q vent"), saved.count == 2 else { return check(false, "save a project") }
        let place = saved[0].folder!
        check(library.folders.count == before + 1 && library.opening == place && saved.map(\.name) == ["P1 port tile", "P2 tile 200"], "the project")
        check(library.progress(of: place) == (0, 2), "nothing of it printed")
        check(Library(hub: .shared).models == library.models, "models kept")
        // Again: a folder of its own.
        if case .success(let again) = await library.addModels(files, project: "Avalon Q vent"), let other = again[0].folder {
            check(other != place && library.folders.last?.name == "Avalon Q vent 2", "saved again")
            library.deleteProject(other)
        }
        check(library.models.count == 2 && library.folders.count == before + 1, "a project deleted")
        // Time and filament, of the settings they were found with.
        let petg = PrintSettings(printer: "A1", process: "0.20mm Standard @BBL A1", filament: "Bambu PETG Basic @BBL A1", plate: "PEI")
        var pla = petg
        pla.filament = "Bambu PLA Basic @BBL A1"
        library.estimated(saved[0].id, .found(seconds: 4_290, grams: 34.4, meters: 11.42), with: petg)
        library.estimated(saved[1].id, .cancelled, with: petg)
        check(library.models[0].estimate?.text == "1h 12m · 34 g · 11.4 m" && library.models[1].estimate == nil, "an estimate")
        library.estimated(saved[1].id, .found(seconds: 600, grams: 5.61, meters: 1.9), with: petg)
        let total = ModelEstimate.total(library.models, petg)
        check(total.known == 2 && total.minutes == 82 && abs(total.grams - 40.01) < 0.001, "the total \(total)")
        check(ModelEstimate.total(library.models, pla).known == 0, "other settings")
        library.estimated(saved[1].id, .problem("Too big"), with: petg)
        check(library.models[1].estimate?.text == "Too big" && ModelEstimate.total(library.models, petg).known == 1, "one that does not fit")
        check(Library(hub: .shared).models == library.models && PrintSettings.short(petg.filament) == "Bambu PETG Basic", "estimates kept")
        library.forgetEstimates(saved.map(\.id))
        check(library.models.allSatisfy { $0.estimate == nil }, "estimates forgotten")
        library.estimated(saved[0].id, .found(seconds: 4_290, grams: 34.4, meters: 11.42), with: petg)
        // The plate of the first part takes its name and folder; a plate of other files does not.
        let plate = Bundle.main.resourceURL!.appending(path: "prints/Window vent plate.gcode.3mf")
        library.prepare([saved[0].id])
        check(await library.addPlate(plate, name: "Untitled") == nil && library.prints.last?.name == "P1 port tile" && library.prints.last?.folder == place, "sliced from the project")
        check(library.models.first?.sliced == 1 && library.progress(of: place) == (0, 2), "still two to print")
        library.prepare(saved.map(\.id))
        check(await library.addPlate(plate, name: "x") == nil && library.prints.last?.name == "P1 port tile + 1 more" && library.prints.last?.folder == place, "two parts together")
        if let both = library.prints.last { library.delete(both.id) }
        check(Library.title(ofPlate: "P1_port_tile_-PLA_1h22m29s.gcode.3mf") == "P1 port tile" && Library.title(ofPlate: "Cube.3mf") == "Cube", "name of a plate")
        library.prepare([])
        check(await library.addPlate(plate, name: "Cube") == nil && library.prints.last?.name == "Cube" && library.prints.last?.folder == nil, "another plate")
        if let cube = library.prints.last { library.delete(cube.id) }
        // The list of what comes next, of parts and prints from anywhere.
        let (one, two) = (saved[0].id, saved[1].id)
        let ready = library.prints.last!.id
        check(library.prints.last?.sources == [one] && library.sliced(one) && !library.sliced(two), "the print knows its part")
        library.addToList([two, one])
        check(library.list == [two, ready], "a part that is sliced goes by its print")
        library.addToList([two])
        check(library.list.count == 2 && library.place(two) == 1, "each once")
        library.moveList(from: IndexSet(integer: 1), to: 0)
        check(library.list == [ready, two] && library.remaining.first?.id == ready, "in another order, and a run goes by it")
        check(Library(hub: .shared).list == library.list, "the list kept")
        // Slicing what is listed puts the print in its place.
        library.prepare([two])
        check(await library.addPlate(plate, name: "x") == nil, "slice the second")
        let second = library.prints.first { $0.sources == [two] }!.id
        check(library.list == [ready, second], "the print for the part")
        // It is printed: counted, off the list, and the part done.
        typealias Report = PrintLibrary.Report
        library.begin([ready])
        _ = library.advance(Report(state: "RUNNING", file: "r", inProgress: true, startedHere: true))
        _ = library.advance(Report(state: "FINISH", file: "r", inProgress: false, startedHere: false))
        check(library.list == [second] && library.models.first { $0.id == one }?.done == true && library.progress(of: place) == (1, 2), "printed, one left")
        // From the SD card, started on the printer.
        library.sent(second, as: "P2-tile-200-3Jan-0712.gcode.3mf")
        _ = library.advance(Report(state: "RUNNING", file: "someone-else", inProgress: true, startedHere: false))
        check(library.run == nil, "another print is not ours")
        _ = library.advance(Report(state: "RUNNING", file: "P2-tile-200-3Jan-0712", inProgress: true, startedHere: false))
        check(library.run?.current == second && library.run?.stage == .printing, "known by its name on the card")
        _ = library.advance(Report(state: "FINISH", file: "P2-tile-200-3Jan-0712", inProgress: false, startedHere: false))
        check(library.run == nil && library.list.isEmpty && library.progress(of: place) == (2, 2), "all printed")
        for _ in 0..<5 { _ = library.advance(Report(state: "FINISH", file: "P2-tile-200-3Jan-0712", inProgress: false, startedHere: false)) }
        check(library.print(second)?.timesPrinted == 1, "counted once")
        // Again: back on the list, by the print there is, and left once more.
        library.addToList([two])
        check(library.list == [second] && library.print(second)?.remaining == true && library.progress(of: place) == (1, 2), "once more")
        for _ in 0..<5 { _ = library.advance(Report(state: "FINISH", file: "P2-tile-200-3Jan-0712", inProgress: false, startedHere: false)) }
        check(library.print(second)?.remaining == true, "the old end does not count again")
        library.takeOffList(second)
        check(library.list.isEmpty && library.print(second) != nil, "off the list only")
        library.rename(model: two, to: "  Tile ")
        library.renameFolder(place, to: "Vent")
        check(library.models.first { $0.id == two }?.name == "Tile" && library.folders.first { $0.id == place }?.name == "Vent", "renamed")
        // What slicing told is kept: for other settings, for the same file saved again, and over a restart.
        library.estimated(one, .found(seconds: 1_200, grams: 20, meters: 7), with: pla)
        library.estimated(one, .found(seconds: 4_290, grams: 34.4, meters: 11.42), with: petg)
        check(library.models.first { $0.id == one }?.estimate(with: pla)?.minutes == 20, "kept for other settings")
        library.measured(one, PartShape(size: [60, 60, 4], picture: SelfTestMesh.picture))
        check(SelfTestMesh.picture != nil && FileManager.default.fileExists(atPath: Library.picture(one).path(percentEncoded: false)), "its picture")
        if case .success(let copies) = await library.addModels(files, project: "Once more"), let extra = copies[0].folder {
            check(library.models.first { $0.id == copies[0].id }?.estimate(with: petg)?.minutes == 72 && copies[0].drawn == true, "known from before")
            library.fitting([one, two, copies[0].id], true, context: "c")
            library.fitting([two, copies[1].id], false, context: "c")
            library.deleteProject(extra)
            check(library.answers("c").fits([one, two]) == true && Library(hub: .shared).answers("c") == library.answers("c"), "what fits is kept")
        }
        library.markLeft(model: one)
        library.addToList([two, one])
        library.addToList(library.remaining.prefix(1).map(\.id))
        // The list as version 1.2.0 wrote it.
        let index = URL.applicationSupportDirectory.appending(path: "PrintDeck/Prints/index.json")
        if let now = try? Data(contentsOf: index), var old = (try? JSONSerialization.jsonObject(with: now)) as? [String: Any] {
            old["models"] = nil
            try? JSONSerialization.data(withJSONObject: old).write(to: index)
            check(Library(hub: .shared).prints == library.prints && Library(hub: .shared).folders == library.folders, "the lists of 1.2.0")
            try? now.write(to: index)
        }
    }

    /// Names on the SD card, and a send that cannot reach a printer.
    private static func card(_ check: (Bool, String) -> Void) async {
        let date = Date(timeIntervalSince1970: 1_798_700_000)
        let first = CardSender.cardName("Window vent – P1 (port).gcode.3mf", at: date)
        check(first.hasPrefix("Window-vent-P1-port-") && first.hasSuffix(".gcode.3mf"), "the name on the card: \(first)")
        check(first.unicodeScalars.allSatisfy { $0.isASCII && (CharacterSet.alphanumerics.contains($0) || $0 == "-" || $0 == ".") }, "plain letters")
        check(CardSender.cardName("Window vent – P1 (port)", at: date, taken: [first]) != first, "none takes another's place")
        check(CardSender.cardName("印刷", at: date).hasPrefix("Print-"), "a name without letters")
        check(BambuHub.widgetTitle(first) == "Window-vent-P1-port", "the title without the time")
        let sender = BambuHub.shared.card
        let none = URL.temporaryDirectory.appending(path: "none.gcode.3mf")
        sender.send([CardSender.Item(file: none, name: "None")])
        for _ in 0..<50 where sender.active { try? await Task.sleep(for: .milliseconds(100)) }
        if case .failed = sender.stage { check(sender.items.count == 1, "kept to try again") } else { check(false, "a file that is not there") }
        check(BambuHub.shared.job == nil && BambuHub.shared.connection.uploadingJobID == nil, "nothing left to print")
        sender.dismiss()
        check(sender.stage == nil && sender.items.isEmpty, "closed")
    }

    /// Which parts share a plate, and how the colours move with the picking.
    private static func together(_ check: (Bool, String) -> Void) {
        let bed = PlateBed(width: 256, depth: 256, height: 256, gap: 5, turns: false)
        func part(_ width: Double, _ depth: Double) -> PlatePart { PlatePart(id: UUID(), width: width, depth: depth) }
        // Two halves of a plate do not leave room for the gap; a half and a little less do.
        check(!PlatePlan.packs([part(128, 250), part(128, 250)], bed) && PlatePlan.packs([part(128, 256), part(123, 256)], bed), "the gap")
        check(PlatePlan.packs((0..<9).map { _ in part(82, 82) }, bed) && !PlatePlan.packs((0..<10).map { _ in part(82, 82) }, bed), "nine in a square")
        check(!PlatePlan.packs([part(250, 100), part(100, 250)], bed), "a cross")
        // Large, large, and three small ones of which each large one takes some.
        let a = part(230, 150), b = part(230, 150), c = part(100, 90), d = part(60, 60), e = part(80, 40)
        let parts = [a, b, c, d, e]
        func plan(_ picked: [PlatePart], _ answers: FitAnswers, _ parts: [PlatePart]) -> PlatePlan {
            let ids: [UUID] = picked.map { $0.id }
            return PlatePlan(parts, picked: Set(ids), bed: bed, answers: answers)
        }
        let base: PlatePlan = plan([], FitAnswers(), parts)
        let placed: Int = base.plates.reduce(0) { $0 + $1.parts.count }
        check(base.plates.count == 2, "two plates")
        check(placed == 5 && base.plate(of: a.id) != base.plate(of: b.id), "a large one on each")
        check(base.plate(of: a.id)?.colour == 0, "the first is red")
        // b with all the small ones: a is left alone, without a colour.
        let picked = plan([b, c, d], FitAnswers(), parts)
        check(picked.plate(of: b.id)?.parts.contains(c.id) == true && picked.plate(of: b.id)?.parts.contains(d.id) == true, "the picked ones together")
        check(picked.plate(of: a.id) != picked.plate(of: b.id) && picked.plate(of: a.id)?.colour != picked.plate(of: b.id)?.colour, "the other plate has another colour")
        let alone = plan([b, c, d, e], FitAnswers(), parts)
        check(alone.plate(of: a.id)?.colour == nil && alone.plate(of: b.id)?.colour != nil, "a part alone has none")
        check(plan([a, b], FitAnswers(), parts).pickedFit != true, "two large ones")
        // The slicer has the last word.
        var answers = FitAnswers()
        check(base.question != nil && base.plates.contains { !$0.sure }, "asks the slicer")
        answers.told([a.id, c.id], false)
        let told = plan([], answers, parts)
        check(told.plate(of: a.id)?.parts.contains(c.id) == false && answers.fits([a.id, c.id, d.id]) == false, "what does not fit is parted")
        answers.told([a.id, b.id], false)
        let crowded: PlatePlan = plan([a, b], answers, parts)
        check(crowded.pickedFit == false && crowded.plate(of: a.id) != crowded.plate(of: b.id), "too many picked")
        answers = FitAnswers()
        answers.told(Set(parts.map(\.id)), true)
        let one = plan([], answers, parts)
        check(one.plates.count == 1 && one.plates[0].sure && one.question == nil, "all on one, by the slicer")
        // Asking comes to an end, whatever is answered.
        for answer in [true, false, nil] as [Bool?] {
            var answers = FitAnswers()
            var asked = 0
            while let question = plan([], answers, parts).question, asked < 200 {
                answers.told(question, answer)
                asked += 1
            }
            check(asked < 70 && plan([], answers, parts).question == nil, "the questions end after \(asked)")
        }
        let many: [PlatePart] = (0..<30).map { (index: Int) -> PlatePart in
            let step = Double(index)
            return part(40 + step * 5, 30 + step * 4)
        }
        let start = Date()
        let shared = plan([], FitAnswers(), many)
        let took = Date().timeIntervalSince(start)
        let all: [UUID] = shared.plates.flatMap { $0.parts }
        let colours: [Int] = shared.plates.compactMap { $0.colour }
        check(Set(all).count == 30 && took < 0.5, "thirty parts in \(took) s")
        check(Set(colours).count == colours.count, "a number for each plate")
    }

    private static func plan(_ check: (Bool, String) -> Void) {
        func print(_ name: String, _ minutes: Int?, copies: Int = 1) -> SavedPrint {
            var print = SavedPrint(name: name, model: "Bambu Lab A1")
            print.minutes = minutes
            print.copies = copies
            return print
        }
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        func at(_ minutes: Int) -> Date { start.addingTimeInterval(Double(minutes) * 60) }
        let prints = [print("a", 60, copies: 2), print("b", 300), print("c", 45), print("no time", nil)]
        let plan = PrintPlan(prints, gap: 10)
        check(plan.all(from: start).map(\.end) == [at(60), at(130), at(440), at(495)], "all done")
        let before = plan.fitting(from: start, by: at(190))
        check(before.map(\.title) == ["a (1 of 2)", "a (2 of 2)", "c"] && before.last?.end == at(185), "fits before leaving")
        check(plan.away(from: at(190), by: at(700), without: before)?.name == "b", "left on while away")
        check(plan.away(from: at(190), by: at(400), without: before) == nil, "nothing short enough")
        check(PrintPlan(prints, printing: prints[0].id, gap: 0).all(from: start).last?.end == at(405), "one copy is on")
        let late = PrintPlan.next(7 * 60, after: PrintPlan.next(22 * 60, after: Date()))
        check(Calendar.current.component(.hour, from: late) == 7 && late > Date(), "next morning")
    }

    private static func widget(_ check: (Bool, String) -> Void) {
        var snapshot = PrintSnapshot(
            printer: "A1", status: "Printing", active: true, paused: false, name: "Case", progress: 10, startedAt: Date(),
            finishAt: Date().addingTimeInterval(3600), minutesLeft: 60, next: nil, nextMinutes: nil, waiting: 0, waitingMinutes: 0,
            clearPlate: false, accent: "#00D4F5", updatedAt: Date(timeIntervalSince1970: 1_800_000_000)
        )
        check(PrintShare.save(snapshot) && PrintShare.load()?.name == "Case", "widget data")
        let home = HomeWidget()
        home.show(snapshot)
        snapshot.progress = 40
        snapshot.finishAt? += 60
        snapshot.updatedAt = Date()
        check(!home.needsUpdate(snapshot), "the clock alone is no news")
        snapshot.paused = true
        check(home.needsUpdate(snapshot), "a pause is")
        check(BambuHub.widgetTitle("Phone stand-1a2B3c4D.gcode.3mf") == "Phone stand", "title of an upload")
        check(BambuHub.widgetTitle("Phone stand.3mf") == "Phone stand", "title of a file")
    }
}
#endif

import Combine
import Foundation
import UserNotifications

/// A sliced plate kept in the app, to print now, later or again.
struct SavedPrint: Codable, Identifiable, Equatable {
    enum Outcome: String, Codable { case waiting, printed, failed, stopped, unknown }

    var id = UUID()
    var name: String
    var model: String
    var minutes: Int?
    var grams: Double?
    var materials: [String] = []
    var added = Date()
    var outcome = Outcome.waiting
    var finished: Date?
    var timesPrinted = 0
    /// How many are wanted, and how many of them are done.
    var copies = 1
    var copiesDone = 0
    var folder: UUID?
    /// The saved models on its plate; none for a plate of something else. Not in the lists of version 1.6.0.
    var sources: [UUID]?
    /// Its names on the printer's SD card, and those of them already counted as printed.
    var cards: [String]?
    var cardsDone: [String]?
    /// Kept because it was sent from Preview, not because one asked to save it.
    var auto: Bool?

    /// Among the ones still to print. One printed before is again, once asked for.
    var remaining: Bool { outcome != .printed }
    var copiesLeft: Int { remaining ? max(1, copies - copiesDone) : 0 }
    /// For all the copies left.
    var minutesLeft: Int? { minutes.map { $0 * copiesLeft } }
}

/// Saved prints that belong together, as the parts of one project do.
struct PrintFolder: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
}

/// A model kept as it is, to slice later: a part of a project, or a file of its own.
struct SavedModel: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    /// The file's own name, in a folder that goes by the id.
    var file: String
    var bytes: Int
    var added = Date()
    var folder: UUID?
    /// How many prints were made of it.
    var sliced = 0
    /// Not in the lists of version 1.3.0.
    var estimate: ModelEstimate?
    /// The same for other settings, so that going back to them costs nothing.
    var kept: [ModelEstimate]?
    /// How often it was printed, when last, and whether it is wanted once more.
    var printed: Int?
    var printedAt: Date?
    var again: Bool?
    /// Its picture was drawn, or could not be.
    var drawn: Bool?

    var done: Bool { (printed ?? 0) > 0 && again != true }

    func estimate(with settings: PrintSettings) -> ModelEstimate? {
        estimate?.settings == settings ? estimate : kept?.first { $0.settings == settings }
    }

    /// Width, depth and height in millimetres as it was drawn; empty for a file that could not be read.
    var size: [Double]?

    /// A 3MF project may hold several plates and its own settings, so it is not sliced by itself.
    var estimable: Bool { ["STL", "OBJ", "AMF", "STEP", "STP"].contains(kind) }

    var kind: String { (file as NSString).pathExtension.uppercased() }
}

/// One line of the list of what to print next.
enum ListItem: Identifiable, Equatable {
    case print(SavedPrint), model(SavedModel)

    var id: UUID {
        switch self {
        case .print(let print): print.id
        case .model(let model): model.id
        }
    }

    var name: String {
        switch self {
        case .print(let print): print.name
        case .model(let model): model.name
        }
    }

    var folder: UUID? {
        switch self {
        case .print(let print): print.folder
        case .model(let model): model.folder
        }
    }
}

/// The saved prints in their order, and the run through the chosen ones.
///
/// A run never starts a print by itself but right after a tap: the printer cannot take a finished
/// print off its plate, so each next one waits for "Plate is clear". A start is sent once; what
/// does not go through is shown, and never tried again unasked.
@MainActor
final class PrintLibrary: ObservableObject {
    struct Run: Codable, Equatable {
        enum Stage: String, Codable { case sending, printing, clearPlate, stopped }

        /// The chosen ones not yet printed; they go in the list's order, which can still change.
        var pending: Set<UUID>
        var current: UUID?
        var stage: Stage
        /// The printer's name for the current print, once it reports it.
        var file: String?
        /// Why it stands still.
        var reason: String?
        /// Nothing comes after the print that is on, not even its other copies.
        var ending = false
    }

    @Published private(set) var prints: [SavedPrint] = []
    @Published private(set) var folders: [PrintFolder] = []
    @Published private(set) var models: [SavedModel] = []
    @Published private(set) var run: Run?
    /// What to print next, of any folder, in this order: prints and models by their ids.
    @Published private(set) var list: [UUID] = []
    @Published var problem: String?
    /// A folder just saved, which the Prints tab opens at once.
    var opening: UUID?
    /// The saved models on the plate, whose next print goes by their name into their folder.
    private(set) var preparing: [UUID] = []

    private unowned let hub: BambuHub
    private var connection: PrinterConnection { hub.connection }
    private var watching: Set<AnyCancellable> = []
    /// The job read from the current print's file.
    private var jobID: UUID?
    private var starting: Task<Void, Never>?
    /// The print handed to the Device tab, which one starts there.
    private var direct: (print: UUID, job: UUID, file: String?)?

    init(hub: BambuHub) {
        self.hub = hub
        load()
    }

    var remaining: [SavedPrint] { prints.filter(\.remaining) }
    var printed: [SavedPrint] { prints.filter { !$0.remaining }.sorted { ($0.finished ?? .distantPast) > ($1.finished ?? .distantPast) } }
    var current: SavedPrint? { run?.current.flatMap(print) }
    /// The next of the run, in the list's order.
    var next: SavedPrint? {
        guard let run else { return nil }
        let again = run.stage == .printing || run.stage == .sending ? run.current : nil
        return prints.first { run.pending.contains($0.id) && $0.id != run.current || $0.id == again && moreCopies($0, run) }
    }

    /// The print that is on is wanted once more after this time.
    private func moreCopies(_ print: SavedPrint, _ run: Run) -> Bool { !run.ending && print.copiesLeft > 1 }

    /// What comes after the current print in the run: how many times something starts, and how long it all takes.
    var queued: (count: Int, minutes: Int) {
        guard let run else { return (0, 0) }
        var count = 0, minutes = 0
        for print in prints {
            let times = print.id == run.current ? (moreCopies(print, run) ? print.copiesLeft - 1 : 0)
                : run.pending.contains(print.id) ? print.copiesLeft : 0
            count += times
            minutes += times * (print.minutes ?? 0)
        }
        return (count, minutes)
    }

    func print(_ id: UUID) -> SavedPrint? { prints.first { $0.id == id } }

    static func minutes(_ prints: [SavedPrint]) -> Int { prints.compactMap(\.minutesLeft).reduce(0, +) }

    // MARK: Files

    private nonisolated static let folder: URL = {
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appending(path: "PrintDeck/Prints", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }()

    nonisolated static func file(_ id: UUID) -> URL { folder.appending(path: "\(id.uuidString).gcode.3mf") }

    private struct Index: Codable {
        var prints: [SavedPrint]
        var folders: [PrintFolder]
        var run: Run?
        /// Not in the lists of version 1.2.0.
        var models: [SavedModel]?
        /// Not in those of 1.6.0.
        var list: [UUID]?
    }

    private static var index: URL { folder.appending(path: "index.json") }

    private func load() {
        guard let data = try? Data(contentsOf: Self.index), let index = try? JSONDecoder().decode(Index.self, from: data) else { return }
        prints = index.prints.filter { FileManager.default.fileExists(atPath: Self.file($0.id).path(percentEncoded: false)) }
        folders = index.folders
        models = (index.models ?? []).filter { FileManager.default.fileExists(atPath: Self.file($0).path(percentEncoded: false)) }
        run = index.run
        // The app was closed before the printer took the print: nothing goes on by itself.
        if run?.stage == .sending { hold("3D Pro was closed before this print started.") }
        if let current = run?.current, print(current) == nil { run = nil }
        findSources()
        list = (index.list ?? []).filter { item($0) != nil }
        if let data = try? Data(contentsOf: Self.fits), let kept = try? JSONDecoder().decode([String: FitAnswers].self, from: data) { fitted = kept }
    }

    /// Prints of an older version know their models by the name only.
    private func findSources() {
        for index in prints.indices where prints[index].sources == nil {
            let print = prints[index]
            guard let model = models.firstIndex(where: { $0.name == print.name && $0.folder == print.folder }) else {
                prints[index].sources = []
                continue
            }
            prints[index].sources = [models[model].id]
            if print.timesPrinted > 0 || !print.remaining {
                models[model].printed = max(1, print.timesPrinted)
                models[model].printedAt = print.finished
                models[model].again = print.remaining ? true : nil
            }
        }
    }

    private func keep() {
        guard let data = try? JSONEncoder().encode(Index(prints: prints, folders: folders, run: run, models: models, list: list)) else { return }
        try? data.write(to: Self.index, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    /// Copies a sliced plate into the app. Tells what is wrong with it, or nil.
    func add(_ source: URL, name: String, folder: UUID? = nil) async -> String? {
        if case .failure(let error) = await store(source, name: name, folder: folder) { return error.localizedDescription }
        return nil
    }

    private func store(_ source: URL, name: String, folder: UUID?, sources: [UUID] = []) async -> Result<UUID, Error> {
        let id = UUID()
        let title = Self.title(name)
        let result = await Task.detached(priority: .userInitiated) { () -> Result<SavedPrint, Error> in
            Result {
                let scoped = source.startAccessingSecurityScopedResource()
                defer { if scoped { source.stopAccessingSecurityScopedResource() } }
                let target = Self.file(id)
                try FileManager.default.copyItem(at: source, to: target)
                do {
                    let job = try PrinterJob(file: target, name: title)
                    let facts = PrinterJob.sliceFacts(file: target)
                    var print = SavedPrint(id: id, name: title, model: job.model)
                    print.minutes = facts.seconds.map { max(1, ($0 + 30) / 60) }
                    let used = job.usedFilaments.compactMap { job.filamentAmounts[$0]?.grams }.reduce(0, +)
                    print.grams = facts.grams ?? (used > 0 ? used : nil)
                    print.materials = job.usedFilaments.compactMap { job.filamentTypes.indices.contains($0) ? job.filamentTypes[$0] : nil }
                    return print
                } catch {
                    try? FileManager.default.removeItem(at: target)
                    throw error
                }
            }
        }.value
        switch result {
        case .success(var print):
            print.folder = folder.flatMap { id in folders.contains { $0.id == id } ? id : nil }
            print.sources = sources
            prints.append(print)
            keep()
            return .success(id)
        case .failure(let error):
            return .failure(error)
        }
    }

    private static func title(_ name: String) -> String {
        var title = name
        for end in [".3mf", ".gcode"] where title.lowercased().hasSuffix(end) { title.removeLast(end.count) }
        return title.isEmpty ? "Print" : title
    }

    // MARK: Models

    private nonisolated static func home(_ model: UUID) -> URL { folder.appending(path: "Models/\(model.uuidString)", directoryHint: .isDirectory) }

    nonisolated static func file(_ model: SavedModel) -> URL { home(model.id).appending(path: model.file) }

    static let modelTypes = ["stl", "obj", "amf", "3mf", "step", "stp", "svg", "drc", "glb", "gltf", "fbx"]

    /// "P1_port_tile.stl" reads "P1 port tile".
    static func title(ofModel file: String) -> String {
        readable((file as NSString).deletingPathExtension)
    }

    private static func readable(_ name: String) -> String {
        let name = name.replacingOccurrences(of: "_", with: " ").trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? "Model" : name
    }

    /// The slicer names a plate "cube_PLA_19m33s"; its material and time stand beside the name here.
    static func title(ofPlate name: String) -> String {
        readable(title(name).replacingOccurrences(of: "_-?[A-Za-z0-9+-]+_(\\d+[dhms])+$", with: "", options: .regularExpression))
    }

    /// The name for the project of an archive: its one folder, or its file without the number a download got.
    static func title(ofArchive file: String, paths: [String]) -> String {
        let tops = Set(paths.map { $0.contains("/") ? String($0.prefix { $0 != "/" }) : "" })
        if let top = tops.first, tops.count == 1, !top.isEmpty { return readable(top) }
        let name = (file as NSString).deletingPathExtension
        return readable(name.replacingOccurrences(of: "(-\\d{1,2}| ?\\(\\d+\\))$", with: "", options: .regularExpression))
    }

    /// Copies models into the app, with a project's name into a new folder of that name.
    /// The ids go with the files; a file that cannot be read keeps all of them out.
    func addModels(_ files: [(url: URL, name: String)], project: String? = nil, folder: UUID? = nil) async -> Result<[SavedModel], Error> {
        var made: [(URL, SavedModel)] = []
        let known = models
        for file in files {
            made.append((file.url, SavedModel(name: Self.title(ofModel: file.name), file: (file.name as NSString).lastPathComponent, bytes: 0)))
        }
        let copies = made
        let result = await Task.detached(priority: .userInitiated) { () -> Result<[SavedModel], Error> in
            do {
                var saved: [SavedModel] = []
                for (source, model) in copies {
                    let scoped = source.startAccessingSecurityScopedResource()
                    defer { if scoped { source.stopAccessingSecurityScopedResource() } }
                    try FileManager.default.createDirectory(at: Self.home(model.id), withIntermediateDirectories: true)
                    let target = Self.file(model)
                    try FileManager.default.copyItem(at: source, to: target)
                    var model = model
                    model.bytes = try target.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
                    // The same part saved before: what slicing it told holds for this one too.
                    if let same = known.first(where: { $0.bytes == model.bytes && $0.kind == model.kind && $0.size != nil
                        && FileManager.default.contentsEqual(atPath: Self.file($0).path(percentEncoded: false), andPath: target.path(percentEncoded: false)) }) {
                        model.size = same.size
                        model.estimate = same.estimate
                        model.kept = same.kept
                        if same.drawn == true, (try? FileManager.default.copyItem(at: Self.picture(same.id), to: Self.picture(model.id))) != nil { model.drawn = true }
                    }
                    saved.append(model)
                }
                return .success(saved)
            } catch {
                for (_, model) in copies { try? FileManager.default.removeItem(at: Self.home(model.id)) }
                return .failure(error)
            }
        }.value
        guard case .success(var saved) = result else { return result }
        let place = project.map(newFolder) ?? folder.flatMap { id in folders.contains { $0.id == id } ? id : nil }
        for index in saved.indices { saved[index].folder = place }
        models += saved
        if project != nil { opening = place }
        keep()
        return .success(saved)
    }

    /// A folder of its own even when the name is taken: an older version of a project stays as it is.
    private func newFolder(_ name: String) -> UUID {
        var title = name
        var number = 2
        while folders.contains(where: { $0.name.caseInsensitiveCompare(title) == .orderedSame }) {
            title = "\(name) \(number)"
            number += 1
        }
        let folder = PrintFolder(name: title)
        folders.append(folder)
        return folder.id
    }

    private func change(model id: UUID, _ edit: (inout SavedModel) -> Void) {
        guard let index = models.firstIndex(where: { $0.id == id }) else { return }
        edit(&models[index])
        keep()
    }

    func rename(model id: UUID, to name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !name.isEmpty { change(model: id) { $0.name = name } }
    }

    /// Keeps what slicing it alone told.
    func estimated(_ id: UUID, _ result: EstimateResult, with settings: PrintSettings) {
        var estimate = ModelEstimate(settings: settings)
        switch result {
        case .cancelled: return
        case .problem(let text): estimate.problem = text
        case .found(let seconds, let grams, let meters):
            estimate.minutes = max(1, (seconds + 30) / 60)
            estimate.grams = grams
            estimate.meters = meters
        }
        change(model: id) {
            var others = ($0.kept ?? []).filter { $0.settings != settings }
            if let old = $0.estimate, old.settings != settings { others.insert(old, at: 0) }
            $0.kept = others.isEmpty ? nil : Array(others.prefix(8))
            $0.estimate = estimate
        }
    }

    nonisolated static func picture(_ model: UUID) -> URL { home(model).appending(path: "picture.png") }

    func measured(_ id: UUID, _ shape: PartShape?) {
        guard models.contains(where: { $0.id == id }) else { return }
        if let picture = shape?.picture { try? picture.write(to: Self.picture(id), options: .atomic) }
        change(model: id) {
            if let size = shape?.size { $0.size = size } else if $0.size == nil { $0.size = [] }
            $0.drawn = true
        }
    }

    /// Which parts the slicer found to fit on one plate, by what it was found with; kept over a restart.
    private var fitted: [String: FitAnswers] = [:]
    private static var fits: URL { folder.appending(path: "fits.json") }

    func answers(_ context: String) -> FitAnswers { fitted[context] ?? FitAnswers() }

    func fitting(_ parts: Set<UUID>, _ answer: Bool?, context: String) {
        objectWillChange.send()
        if fitted[context] == nil, fitted.count >= 6, let old = fitted.keys.first { fitted[old] = nil }
        fitted[context, default: FitAnswers()].told(parts, answer)
        keepFits()
    }

    private func keepFits() {
        if let data = try? JSONEncoder().encode(fitted) { try? data.write(to: Self.fits, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]) }
    }

    /// Has them worked out anew, for settings changed under the same names.
    func forgetEstimates(_ ids: [UUID]) {
        for index in models.indices where ids.contains(models[index].id) {
            models[index].estimate = nil
            models[index].kept = nil
        }
        keep()
    }

    func put(model id: UUID, in folder: UUID?) { change(model: id) { $0.folder = folder } }

    func delete(model id: UUID) {
        models.removeAll { $0.id == id }
        preparing.removeAll { $0 == id }
        list.removeAll { $0 == id }
        for context in fitted.keys { fitted[context]?.forget(id) }
        keepFits()
        try? FileManager.default.removeItem(at: Self.home(id))
        keep()
    }

    /// Which saved models are on the plate now: these alone, or these too.
    func prepare(_ ids: [UUID], adding: Bool = false) { preparing = adding ? preparing + ids : ids }

    /// Saves the plate that was sliced, by the name and in the folder of the model on it.
    func addPlate(_ source: URL, name: String) async -> String? {
        if case .failure(let error) = await savePlate(source, name: name) { return error.localizedDescription }
        return nil
    }

    /// In the list, the print takes the place of the models it is made of.
    func savePlate(_ source: URL, name: String, auto: Bool = false) async -> Result<UUID, Error> {
        let on = preparing.compactMap { id in models.first { $0.id == id } }
        let places = Set(on.map(\.folder))
        let title = on.isEmpty ? Self.title(ofPlate: name) : on.count == 1 ? on[0].name : "\(on[0].name) + \(on.count - 1) more"
        let result = await store(source, name: title, folder: places.count == 1 ? on[0].folder : nil, sources: on.map(\.id))
        guard case .success(let id) = result else { return result }
        for model in on { change(model: model.id) { $0.sliced += 1 } }
        if auto { change(id) { $0.auto = true } }
        let ids = Set(on.map(\.id))
        if let place = list.firstIndex(where: ids.contains) {
            list[place] = id
            list.removeAll(where: ids.contains)
            inOrder()
        }
        return result
    }

    // MARK: The list of what comes next

    func item(_ id: UUID) -> ListItem? { print(id).map(ListItem.print) ?? models.first { $0.id == id }.map(ListItem.model) }

    var listed: [ListItem] { list.compactMap(item) }

    func place(_ id: UUID) -> Int? { list.firstIndex(of: id).map { $0 + 1 } }

    /// A print of this model alone, which saves slicing it again.
    private func plate(of model: UUID) -> SavedPrint? { prints.last { $0.sources == [model] } }

    /// A print that waits has this model on its plate.
    func sliced(_ model: UUID) -> Bool { prints.contains { $0.remaining && $0.sources?.contains(model) == true } }

    /// Puts them at the end of the list. What was printed before is wanted once more then.
    func addToList(_ ids: [UUID]) {
        for id in ids {
            var id = id
            if let model = models.first(where: { $0.id == id }) {
                if model.done { change(model: id) { $0.again = true } }
                if let plate = plate(of: id) { id = plate.id }
            }
            if let print = print(id), !print.remaining { printAgain(id) }
            if !list.contains(id) { list.append(id) }
        }
        inOrder()
    }

    /// Off the list only; the print or model itself stays.
    func takeOffList(_ id: UUID) {
        list.removeAll { $0 == id }
        keep()
    }

    func clearList() {
        list = []
        keep()
    }

    func moveList(from source: IndexSet, to destination: Int) {
        let moved = source.map { list[$0] }
        let target = destination - source.filter { $0 < destination }.count
        for index in source.sorted(by: >) { list.remove(at: index) }
        list.insert(contentsOf: moved, at: target)
        inOrder()
    }

    /// The prints that wait go in the list's order, and before all others: so a run does too.
    private func inOrder() {
        let first = list.compactMap(print)
        let ids = Set(first.map(\.id))
        prints = first + prints.filter { !ids.contains($0.id) }
        keep()
    }

    // MARK: Printed

    /// Counts the models on the plate of a print that is done, and takes them all off the list.
    private func count(_ print: SavedPrint) {
        let ids = print.sources ?? []
        for id in ids {
            change(model: id) {
                $0.printed = ($0.printed ?? 0) + max(1, print.copies)
                $0.printedAt = Date()
                $0.again = nil
            }
        }
        list.removeAll { $0 == print.id || ids.contains($0) }
        keep()
    }

    func markPrinted(model id: UUID) {
        change(model: id) {
            $0.printed = ($0.printed ?? 0) + 1
            $0.printedAt = Date()
            $0.again = nil
        }
        list.removeAll { $0 == id }
        keep()
    }

    /// For one marked by mistake.
    func markLeft(model id: UUID) {
        change(model: id) {
            $0.printed = nil
            $0.printedAt = nil
            $0.again = nil
        }
    }

    // MARK: Prints sent from Preview

    /// The print the Device tab is to start: found in the printer's reports, so that it is counted once it is done.
    func hand(_ id: UUID, job: UUID) {
        if let old = direct?.print, old != id { dropUnused(old) }
        direct = (id, job, nil)
    }

    /// One that was kept by itself and never started makes room for the next.
    private func dropUnused(_ id: UUID) {
        guard let print = print(id), print.auto == true, print.timesPrinted == 0, print.outcome == .waiting, print.cards == nil,
              !list.contains(id), run?.current != id, connection.uploadingJobID == nil else { return }
        delete(id)
    }

    /// It lies on the SD card by this name.
    func sent(_ id: UUID, as card: String) {
        change(id) {
            $0.cards = (($0.cards ?? []) + [card]).suffix(6)
            $0.auto = nil
        }
    }

    private static func same(_ a: String, _ b: String) -> Bool { stem(a) == stem(b) }
    private static func stem(_ name: String) -> String {
        ((name as NSString).lastPathComponent).lowercased().replacingOccurrences(of: "(\\.gcode)?(\\.3mf)?$", with: "", options: .regularExpression)
    }

    /// A print that runs without the queue having started it: from the Device tab, or from the SD card on the printer.
    private func adopt(_ id: UUID, file: String?) {
        if print(id)?.remaining == false { printAgain(id) }
        var pending = run?.pending ?? []
        if run?.stage == .stopped, let current = run?.current { pending.insert(current) }
        pending.remove(id)
        run = Run(pending: pending, current: id, stage: .printing, file: file)
        change(id) { $0.auto = nil }
    }

    private func recognise(_ status: Report) {
        guard run == nil || run?.stage == .clearPlate, let file = status.file,
              let print = prints.first(where: { $0.cards?.contains { Self.same($0, file) } == true }) else { return }
        if status.inProgress {
            adopt(print.id, file: file)
        } else if status.state == "FINISH", print.remaining, print.cardsDone?.contains(where: { Self.same($0, file) }) != true {
            // It ran to its end while the app was closed.
            finish(print.id, file: file)
        }
    }

    private func finish(_ id: UUID, file: String?) {
        change(id) {
            $0.copiesDone += 1
            $0.timesPrinted += 1
            $0.finished = Date()
            $0.outcome = $0.copiesDone >= $0.copies ? .printed : .waiting
            if let card = $0.cards?.first(where: { card in file.map { Self.same(card, $0) } ?? false }) { $0.cardsDone = ($0.cardsDone ?? []) + [card] }
        }
        if let print = print(id), !print.remaining { count(print) }
    }

    // MARK: Editing

    private func change(_ id: UUID, _ edit: (inout SavedPrint) -> Void) {
        guard let index = prints.firstIndex(where: { $0.id == id }) else { return }
        edit(&prints[index])
        keep()
    }

    func rename(_ id: UUID, to name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !name.isEmpty { change(id) { $0.name = name } }
    }

    /// Puts it back among the ones to print, at the end.
    func printAgain(_ id: UUID) {
        guard let index = prints.firstIndex(where: { $0.id == id }) else { return }
        var print = prints.remove(at: index)
        print.outcome = .waiting
        print.copies = 1
        print.copiesDone = 0
        prints.append(print)
        for model in print.sources ?? [] { change(model: model) { if $0.done { $0.again = true } } }
        keep()
    }

    func markPrinted(_ id: UUID) {
        guard run?.current != id else { return }
        defer { if let print = print(id) { count(print) } }
        change(id) {
            $0.outcome = .printed
            $0.finished = Date()
            $0.copiesDone = $0.copies
        }
        run?.pending.remove(id)
        keep()
    }

    /// Counts one copy as done, for one the app lost track of.
    func countCopy(_ id: UUID) {
        guard run?.current != id, let print = print(id), print.remaining else { return }
        guard print.copiesLeft > 1 else {
            markPrinted(id)
            return
        }
        change(id) {
            $0.copiesDone += 1
            $0.timesPrinted += 1
            $0.outcome = .waiting
        }
    }

    /// How many are wanted in all; at least the ones done and one more.
    func setCopies(_ id: UUID, to copies: Int) {
        change(id) { $0.copies = min(99, max($0.copiesDone + 1, copies)) }
    }

    /// Moves within the prints shown: those of one folder keep their places among the others.
    func move(from source: IndexSet, to destination: Int, in folder: UUID? = nil) {
        var order = remaining
        let places = order.indices.filter { folder == nil || order[$0].folder == folder }
        var shown = places.map { order[$0] }
        let moved = source.map { shown[$0] }
        let target = destination - source.filter { $0 < destination }.count
        for index in source.sorted(by: >) { shown.remove(at: index) }
        shown.insert(contentsOf: moved, at: target)
        for (place, print) in zip(places, shown) { order[place] = print }
        prints = order + prints.filter { !$0.remaining }
        // The list goes along.
        let places = list.indices.filter { self.print(list[$0]) != nil }
        let listedPrints = prints.map(\.id).filter(Set(list).contains)
        for (place, id) in zip(places, listedPrints) { list[place] = id }
        keep()
    }

    // MARK: Folders

    /// The folder of that name, made when there is none; nil for an empty name.
    @discardableResult
    func addFolder(_ name: String) -> UUID? {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return nil }
        if let known = folders.first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) { return known.id }
        let folder = PrintFolder(name: name)
        folders.append(folder)
        keep()
        return folder.id
    }

    func renameFolder(_ id: UUID, to name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, let index = folders.firstIndex(where: { $0.id == id }) else { return }
        folders[index].name = name
        keep()
    }

    /// The folder goes, its prints stay.
    func deleteFolder(_ id: UUID) {
        folders.removeAll { $0.id == id }
        for index in prints.indices where prints[index].folder == id { prints[index].folder = nil }
        for index in models.indices where models[index].folder == id { models[index].folder = nil }
        keep()
    }

    /// The folder with all in it, but for a print that is on.
    func deleteProject(_ id: UUID) {
        for print in prints where print.folder == id { delete(print.id) }
        for model in models where model.folder == id { delete(model: model.id) }
        deleteFolder(id)
    }

    func put(_ id: UUID, in folder: UUID?) { change(id) { $0.folder = folder } }

    /// How far a folder, or everything, is: each model, and each copy of a print of something else.
    func progress(of folder: UUID?) -> (done: Int, total: Int) {
        let models = models.filter { folder == nil || $0.folder == folder }
        let ids = Set(models.map(\.id))
        let others = prints.filter { (folder == nil || $0.folder == folder) && ids.isDisjoint(with: $0.sources ?? []) }
        return others.reduce((models.filter(\.done).count, models.count)) { sum, print in
            let done = print.remaining ? print.copiesDone : max(print.copies, print.copiesDone)
            return (sum.0 + done, sum.1 + done + print.copiesLeft)
        }
    }

    func delete(_ id: UUID) {
        guard run?.current != id else { return }
        prints.removeAll { $0.id == id }
        list.removeAll { $0 == id }
        run?.pending.remove(id)
        try? FileManager.default.removeItem(at: Self.file(id))
        keep()
    }

    // MARK: The run

    /// Prints these, in the list's order. The tap that calls it says that the plate is clear.
    func begin(_ ids: Set<UUID>) {
        guard run == nil, !ids.isEmpty else { return }
        run = Run(pending: ids, current: nil, stage: .clearPlate)
        startNext()
    }

    /// "Plate is clear": sends the next one and starts it.
    func startNext() {
        guard run != nil, run?.stage != .sending, run?.stage != .printing else { return }
        guard let next = prints.first(where: { run?.pending.contains($0.id) == true }) else {
            end()
            return
        }
        send(next)
    }

    /// Once more the one that failed, was stopped or did not start.
    func retry() {
        guard run?.stage == .stopped, let current else { return }
        send(current)
    }

    /// Leaves the current one among those to print and goes on to the next.
    func skip() {
        guard run?.stage == .stopped else { return }
        if let id = run?.current { run?.pending.remove(id) }
        run?.current = nil
        startNext()
    }

    /// Ends the run. A print that is running goes on, and is still followed to its end.
    func end() {
        if run?.stage == .printing {
            run?.pending = []
            run?.ending = true
        } else {
            starting?.cancel()
            if let jobID, hub.job?.id == jobID { hub.job = nil }
            jobID = nil
            run = nil
        }
        keep()
    }

    private func hold(_ reason: String) {
        run?.stage = .stopped
        run?.reason = reason
        keep()
    }

    private func send(_ print: SavedPrint) {
        guard connection.phase == .connected, let status = connection.status else {
            run?.current = print.id
            hold("The printer isn’t connected. Connect it on the Device tab, then try again.")
            return
        }
        guard status.isReadyForNewJob, connection.uploadingJobID == nil, connection.startingJobID == nil else {
            run?.current = print.id
            hold("The printer is busy. Try again when it has finished.")
            return
        }
        run?.pending.remove(print.id)
        run?.current = print.id
        run?.stage = .sending
        run?.file = nil
        run?.reason = nil
        keep()
        starting?.cancel()
        starting = Task { [weak self] in await self?.sendAndStart(print) }
    }

    private func sendAndStart(_ print: SavedPrint) async {
        let file = Self.file(print.id)
        let read = await Task.detached(priority: .userInitiated) { Result { try PrinterJob(file: file, name: print.name) } }.value
        guard !Task.isCancelled, run?.current == print.id, run?.stage == .sending else { return }
        guard case .success(let job) = read else {
            hold("The saved file can’t be read. Slice and save it again.")
            return
        }
        jobID = job.id
        hub.prepare(job)
        guard job.model == hub.model else {
            hold("This was sliced for a \(job.model), not for your printer.")
            return
        }
        // The upload, for as long as it takes.
        while connection.uploadedJobID != job.id {
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled, run?.current == print.id, run?.stage == .sending else { return }
            guard connection.phase == .connected || connection.phase == .reconnecting else {
                hold("The connection to the printer was lost.")
                return
            }
            hub.uploadIfReady()
            if connection.uploadingJobID == nil, hub.queuedJobID == nil, connection.uploadedJobID != job.id {
                hold(connection.message ?? "The file could not be sent to the printer.")
                return
            }
        }
        // A fresh report first: the printer may just have ended the one before.
        connection.refresh()
        var restriction: String?
        for _ in 0..<10 {
            restriction = connection.startRestriction(for: job, configuredModel: hub.model, nozzleConfirmed: false, now: Date())
            if restriction == nil { break }
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled, run?.current == print.id, run?.stage == .sending else { return }
        }
        if let restriction {
            hold(restriction + " You can also start it yourself on the Device tab.")
            return
        }
        // The filament has to be clear. Otherwise it is for you to choose, on the Device tab.
        let choice: [Int: Int]
        if connection.canStartWithAssignments(job, assignments: hub.assignments) {
            choice = hub.assignments
        } else if connection.status?.hasAMS != true, job.canStartWithoutAMS, connection.externalPrintRestriction(for: job) == nil {
            choice = [:]
        } else {
            hold("Choose the filament on the Device tab and tap Start print there. The queue goes on from it.")
            return
        }
        connection.start(job, configuredModel: hub.model, assignments: choice, options: hub.printDefaults, nozzleConfirmed: false)
        // follow() sees the printer take it. A start is never sent twice.
        for _ in 0..<40 {
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled, run?.current == print.id, run?.stage == .sending else { return }
            if connection.startingJobID == nil, connection.confirmedStartedJobID != job.id { break }
        }
        guard connection.confirmedStartedJobID != job.id else { return }
        hold(connection.message ?? "The printer didn’t confirm the start. Check its screen before you try again.")
    }

    /// What a report of the printer means for the run.
    struct Report {
        var state: String?
        var file: String?
        var inProgress: Bool
        /// It is the print this app started last.
        var startedHere: Bool
        var stoppedHere = false
    }

    /// Every report of the printer. Returns the text for the "finished" notification of a run's print.
    func follow(_ status: PrinterStatus) -> String? {
        if let direct, connection.confirmedStartedJobID == direct.job, status.isPrintInProgress, run?.stage != .printing, run?.stage != .sending,
           direct.file == nil || direct.file == status.file, print(direct.print) != nil {
            self.direct?.file = status.file
            adopt(direct.print, file: status.file)
            jobID = direct.job
        }
        advance(Report(
            state: status.state, file: status.file, inProgress: status.isPrintInProgress,
            startedHere: jobID != nil && connection.confirmedStartedJobID == jobID,
            stoppedHere: status.printWasCanceled || connection.stopFeedback == .ended
        ))
    }

    func advance(_ status: Report) -> String? {
        recognise(status)
        guard let run, let id = run.current else { return nil }
        if run.stage == .sending || run.stage == .stopped {
            // Started, by the run or by hand on the Device tab.
            guard status.startedHere, status.inProgress else { return nil }
            self.run?.stage = .printing
            self.run?.file = status.file
            self.run?.reason = nil
            self.run?.pending.remove(id)
            if let jobID, hub.job?.id == jobID { hub.job = nil }
            keep()
            return nil
        }
        guard run.stage == .printing, !status.inProgress else { return nil }
        // Another print has been on since, or the printer was switched off: what became of ours is not known.
        let ours = run.file == nil || status.file == nil || status.file == run.file
        switch status.state {
        case "FINISH" where ours:
            finish(id, file: status.file)
            let done = print(id)
            let name = (done?.name ?? "The print") + (done.map { $0.copies > 1 ? " (\($0.copiesDone) of \($0.copies))" : "" } ?? "")
            jobID = nil
            self.run?.current = nil
            if done?.remaining == true, !run.ending { self.run?.pending.insert(id) }
            guard let next else {
                self.run = nil
                keep()
                return "\(name) is finished."
            }
            self.run?.stage = .clearPlate
            keep()
            let time = next.minutes.map { " (\(PrintTime.text($0)))" } ?? ""
            return "\(name) is finished. Clear the plate, then open 3D Pro to start \(next.name)\(time)."
        case "FAILED" where ours:
            let stopped = status.stoppedHere
            settle(id, stopped ? .stopped : .failed, stopped ? "The print was stopped." : "The print failed. Check the printer.")
        default:
            settle(id, .unknown, "3D Pro lost track of this print. Mark it as printed if it finished.")
        }
        return nil
    }

    private func settle(_ id: UUID, _ outcome: SavedPrint.Outcome, _ reason: String) {
        change(id) {
            $0.outcome = outcome
            $0.finished = Date()
        }
        jobID = nil
        let more = print(id).map { $0.copiesLeft > 1 } ?? false
        if run?.ending == true || run?.pending.isEmpty == true && !more {
            // Nothing comes after it: its row tells what happened.
            run = nil
            keep()
        } else {
            hold(reason)
        }
    }
}

enum PrintTime {
    static func text(_ minutes: Int) -> String {
        minutes < 60 ? "\(minutes)m" : "\(minutes / 60)h \(minutes % 60)m"
    }
}

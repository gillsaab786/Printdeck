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

    /// Width, depth and height in millimetres as it was drawn; empty for a file that could not be read.
    var size: [Double]?

    /// A 3MF project may hold several plates and its own settings, so it is not sliced by itself.
    var estimable: Bool { ["STL", "OBJ", "AMF", "STEP", "STP"].contains(kind) }

    var kind: String { (file as NSString).pathExtension.uppercased() }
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
    /// Which parts the slicer found to fit on one plate.
    @Published private(set) var answers = FitAnswers()
    @Published private(set) var run: Run?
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
    }

    private static var index: URL { folder.appending(path: "index.json") }

    private func load() {
        guard let data = try? Data(contentsOf: Self.index), let index = try? JSONDecoder().decode(Index.self, from: data) else { return }
        prints = index.prints.filter { FileManager.default.fileExists(atPath: Self.file($0.id).path(percentEncoded: false)) }
        folders = index.folders
        models = (index.models ?? []).filter { FileManager.default.fileExists(atPath: Self.file($0).path(percentEncoded: false)) }
        run = index.run
        // The app was closed before the printer took the print: nothing goes on by itself.
        if run?.stage == .sending { hold("PrintDeck was closed before this print started.") }
        if let current = run?.current, print(current) == nil { run = nil }
    }

    private func keep() {
        guard let data = try? JSONEncoder().encode(Index(prints: prints, folders: folders, run: run, models: models)) else { return }
        try? data.write(to: Self.index, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    /// Copies a sliced plate into the app. Tells what is wrong with it, or nil.
    func add(_ source: URL, name: String, folder: UUID? = nil) async -> String? {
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
            prints.append(print)
            keep()
            return nil
        case .failure(let error):
            return error.localizedDescription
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
        change(model: id) { $0.estimate = estimate }
    }

    func measured(_ id: UUID, _ size: [Double]) { change(model: id) { $0.size = size } }

    func fitting(_ parts: Set<UUID>, _ answer: Bool?, context: Int) {
        if answers.context != context { answers = FitAnswers(context: context) }
        answers.told(parts, answer)
    }

    /// Has them worked out anew, for settings changed under the same names.
    func forgetEstimates(_ ids: [UUID]) {
        for index in models.indices where ids.contains(models[index].id) { models[index].estimate = nil }
        keep()
    }

    func put(model id: UUID, in folder: UUID?) { change(model: id) { $0.folder = folder } }

    func delete(model id: UUID) {
        models.removeAll { $0.id == id }
        preparing.removeAll { $0 == id }
        try? FileManager.default.removeItem(at: Self.home(id))
        keep()
    }

    /// Which saved models are on the plate now: these alone, or these too.
    func prepare(_ ids: [UUID], adding: Bool = false) { preparing = adding ? preparing + ids : ids }

    /// Saves the plate that was sliced, by the name and in the folder of the model on it.
    func addPlate(_ source: URL, name: String) async -> String? {
        let on = preparing.compactMap { id in models.first { $0.id == id } }
        let places = Set(on.map(\.folder))
        let title = on.isEmpty ? Self.title(ofPlate: name) : on.count == 1 ? on[0].name : "\(on[0].name) + \(on.count - 1) more"
        let problem = await add(source, name: title, folder: places.count == 1 ? on[0].folder : nil)
        if problem == nil { for model in on { change(model: model.id) { $0.sliced += 1 } } }
        return problem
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
        keep()
    }

    func markPrinted(_ id: UUID) {
        guard run?.current != id else { return }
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

    /// How far a folder is, each copy counted, and each model that is still to slice.
    func progress(of folder: UUID) -> (done: Int, total: Int) {
        let unsliced = models.filter { $0.folder == folder && $0.sliced == 0 }.count
        return prints.filter { $0.folder == folder }.reduce((0, unsliced)) { sum, print in
            let done = print.remaining ? print.copiesDone : max(print.copies, print.copiesDone)
            return (sum.0 + done, sum.1 + done + print.copiesLeft)
        }
    }

    func delete(_ id: UUID) {
        guard run?.current != id else { return }
        prints.removeAll { $0.id == id }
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
        advance(Report(
            state: status.state, file: status.file, inProgress: status.isPrintInProgress,
            startedHere: jobID != nil && connection.confirmedStartedJobID == jobID,
            stoppedHere: status.printWasCanceled || connection.stopFeedback == .ended
        ))
    }

    func advance(_ status: Report) -> String? {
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
            change(id) {
                $0.copiesDone += 1
                $0.timesPrinted += 1
                $0.finished = Date()
                $0.outcome = $0.copiesDone >= $0.copies ? .printed : .waiting
            }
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
            return "\(name) is finished. Clear the plate, then open PrintDeck to start \(next.name)\(time)."
        case "FAILED" where ours:
            let stopped = status.stoppedHere
            settle(id, stopped ? .stopped : .failed, stopped ? "The print was stopped." : "The print failed. Check the printer.")
        default:
            settle(id, .unknown, "PrintDeck lost track of this print. Mark it as printed if it finished.")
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

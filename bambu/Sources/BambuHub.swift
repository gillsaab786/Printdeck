import Combine
import Foundation
import SwiftUI
import UIKit

/// The one connection to the printer. It lives as long as the app, so the Live Activity
/// follows the print whichever tab is open.
@MainActor
public final class BambuHub: ObservableObject {
    public static let shared = BambuHub()

    let connection = PrinterConnection()
    let updates = PrintUpdates()
    let keepAlive = PrintKeepAlive()
    private(set) lazy var library = PrintLibrary(hub: self)
    private let widget = HomeWidget()
    /// Pause or Resume tapped on the Live Activity, until the printer is reached.
    private var control: (resume: Bool, until: Date)?
    private var watching: Set<AnyCancellable> = []

    private(set) lazy var card = CardSender(hub: self)

    @Published var job: PrinterJob?
    @Published var options: PrinterStartOptions?
    @Published var assignments: [Int: Int] = [:]
    @Published var useAMS = false
    @Published var problem: String?
    @Published var readingFile = false
    /// The job to upload as soon as the printer is connected.
    @Published private(set) var queuedJobID: UUID?

    private init() {}

    private var defaults: UserDefaults { .standard }
    private var host: String { trimmed("printerHost") }
    private var serial: String { trimmed("printerSerial") }
    var model: String { trimmed("printerModel") }

    private func trimmed(_ key: String) -> String {
        (defaults.string(forKey: key) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func flag(_ key: String) -> Bool { defaults.object(forKey: key) as? Bool ?? true }

    /// Called as the app starts.
    public func start() {
        guard watching.isEmpty else { return }
        PrinterBackup.restoreAfterInstall()
        connection.$status
            .sink { [weak self] status in self?.follow(status) }
            .store(in: &watching)
        NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)
            .sink { [weak self] _ in self?.becameActive() }
            .store(in: &watching)
        NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)
            .sink { [weak self] _ in
                self?.keepAlive.lifecycle(background: true)
                PrinterBackup.keepOnPhone()
            }
            .store(in: &watching)
        NotificationCenter.default.publisher(for: Notification.Name("PrintDeckControl"))
            .receive(on: DispatchQueue.main)
            .sink { [weak self] note in
                guard let resume = note.userInfo?["resume"] as? Bool else { return }
                self?.control(resume: resume)
            }
            .store(in: &watching)
        // Told before the change is in place, so the widget looks a moment later.
        library.objectWillChange.merge(with: NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification).map { _ in })
            .debounce(for: .milliseconds(300), scheduler: DispatchQueue.main)
            .sink { [weak self] _ in self?.updateWidget() }
            .store(in: &watching)
        updateWidget()
        keepAlive.lifecycle(background: UIApplication.shared.applicationState == .background)
        reconnect()
    }

    /// Puts the slicer's files of a restored backup in place; before anything else at the launch.
    public nonisolated static func applyPendingRestore() { PrinterBackup.applyPending() }

    // MARK: Printers, for the Settings tab

    func use(_ printer: SavedPrinter) {
        guard connection.uploadingJobID == nil else { return }
        if connection.phase == .connected, connection.endpoint?.serial.uppercased() == printer.id {
            connection.refresh()
            return
        }
        connection.disconnect()
        defaults.set(printer.host, forKey: "printerHost")
        defaults.set(printer.serial, forKey: "printerSerial")
        defaults.set(printer.model, forKey: "printerModel")
        connect()
    }

    func save(_ entry: PrinterEntry) {
        func clean(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
        let printer = SavedPrinter(host: clean(entry.host), serial: clean(entry.serial).uppercased(), model: entry.model)
        var printers = SavedPrinter.all.filter { $0.id != printer.id || $0.id == entry.replaces }
        if let old = entry.replaces, let index = printers.firstIndex(where: { $0.id == old }) {
            printers[index] = printer
            if old != printer.id { PrinterCodeStore.delete(serial: old) }
        } else {
            printers.append(printer)
        }
        SavedPrinter.all = printers
        _ = PrinterCodeStore.save(clean(entry.code), serial: printer.serial)
        connection.disconnect()
        use(printer)
        PrinterBackup.keepOnPhone()
    }

    func remove(_ printer: SavedPrinter) {
        SavedPrinter.all.removeAll { $0.id == printer.id }
        PrinterCodeStore.delete(serial: printer.serial)
        if serial.uppercased() == printer.id {
            connection.disconnect()
            for key in ["printerHost", "printerSerial", "printerModel"] { defaults.removeObject(forKey: key) }
        }
        PrinterBackup.keepOnPhone()
    }

    func restore(_ backup: PrinterBackup) {
        connection.disconnect()
        backup.apply()
        PrinterBackup.keepOnPhone()
        keepAlive.settle()
        connect()
    }

    private func control(resume: Bool) {
        control = (resume, Date().addingTimeInterval(20))
        if connection.phase == .connected { connection.refresh() } else { reconnect() }
    }

    /// Runs on the report after the tap, so it acts on what the printer does now.
    private func runControl(_ status: PrinterStatus) {
        guard let control else { return }
        guard control.until > Date() else {
            self.control = nil
            return
        }
        guard connection.phase == .connected else { return }
        self.control = nil
        if control.resume, status.isPaused { connection.send(.resume) }
        if !control.resume, status.isPrinting { connection.send(.pause) }
    }

    private func becameActive() {
        keepAlive.lifecycle(background: false)
        follow(connection.status)
        if connection.phase == .connected { connection.refresh() } else { reconnect() }
    }

    private func reconnect() {
        guard flag("printerAutoConnect") else { return }
        connect()
    }

    private func connect() {
        guard connection.phase == .disconnected, !host.isEmpty, !serial.isEmpty else { return }
        let code = PrinterCodeStore.read(serial: serial)
        guard !code.isEmpty else { return }
        connection.connect(host: host, serial: serial, accessCode: code)
    }

    private func follow(_ status: PrinterStatus?) {
        guard let status, let serial = connection.selectedPrinterSerial else {
            keepAlive.report(printing: false)
            return
        }
        // The connection holds the new status a moment after it tells of it, and the library asks the connection.
        DispatchQueue.main.async { self.tell(status, serial: serial) }
        keepAlive.report(printing: status.isPrintInProgress)
        if control != nil { DispatchQueue.main.async { self.runControl(status) } }
    }

    private func updateWidget() {
        // Before the first report the widget keeps what it shows, but for a printer never reached.
        let status = connection.status
        guard status != nil || PrintShare.load()?.active != true else { return }
        let state = status.map { updates.activityState(for: $0, serial: serial) }
        let printing = library.run?.stage == .printing || library.run?.stage == .sending
        let next = library.run == nil ? library.remaining.first : library.next
        let waiting = library.remaining
        // The copy that is on is no longer waiting.
        let on = printing && state?.ended == false ? library.current : nil
        widget.show(PrintSnapshot(
            printer: model.isEmpty ? "3D Pro" : model,
            status: state?.status ?? "Not connected",
            active: state.map { !$0.ended } ?? false, paused: state?.paused ?? false,
            name: on?.name ?? status?.file.map(Self.widgetTitle), progress: state?.progress,
            startedAt: state?.startedAt, finishAt: state?.finishAt, minutesLeft: state?.minutesLeft,
            next: next?.name, nextMinutes: next?.minutes,
            waiting: max(0, waiting.map(\.copiesLeft).reduce(0, +) - (on == nil ? 0 : 1)),
            waitingMinutes: max(0, PrintLibrary.minutes(waiting) - (on?.minutes ?? 0)),
            clearPlate: library.run?.stage == .clearPlate,
            accent: PrintLANAccent.current.hex, updatedAt: Date()
        ))
    }

    /// The name one gave the print: an upload has a mark of its own at its end.
    static func widgetTitle(_ file: String) -> String {
        file.replacingOccurrences(of: "(-[0-9A-Fa-f]{8}|-[0-9]{1,2}[A-Z][a-z]{2}-[0-9]{4}(-[0-9]+)?)?(\\.gcode)?(\\.3mf)?$", with: "", options: .regularExpression)
    }

    private func tell(_ status: PrinterStatus, serial: String) {
        let finished = library.follow(status)
        updates.receive(
            status, serial: serial, printer: model.isEmpty ? host : model,
            foreground: UIApplication.shared.applicationState == .active,
            liveActivity: flag("printLANLiveActivity"), alerts: flag("printLANPrintAlerts"),
            stoppedByUser: connection.stopFeedback == .ended, finishedText: finished
        )
        updateWidget()
    }

    /// The slicer hands over a sliced plate (.gcode.3mf) in a folder of its own, which goes then. The plate
    /// is kept in Prints, where it counts as printed once the printer is done with it.
    public func send(_ file: URL, name: String) {
        problem = nil
        readingFile = true
        Task {
            let kept = await library.savePlate(file, name: name, auto: true)
            try? FileManager.default.removeItem(at: file.deletingLastPathComponent())
            defer { readingFile = false }
            guard case .success(let id) = kept, let print = library.print(id) else {
                if case .failure(let error) = kept { problem = error.localizedDescription }
                return
            }
            let result = await Task.detached(priority: .userInitiated) { Result { try PrinterJob(file: PrintLibrary.file(id), name: print.name) } }.value
            switch result {
            case .success(let job):
                library.hand(id, job: job.id)
                prepare(job)
            case .failure(let error): problem = error.localizedDescription
            }
        }
    }

    /// Puts a sliced plate, in a folder of its own that goes then, on the printer's SD card without starting it.
    public func sendToCard(_ file: URL, name: String) {
        Task {
            let kept = await library.savePlate(file, name: name, auto: true)
            try? FileManager.default.removeItem(at: file.deletingLastPathComponent())
            switch kept {
            case .success(let id): card.send([CardSender.Item(file: PrintLibrary.file(id), name: library.print(id)?.name ?? name, print: id)])
            case .failure(let error): library.problem = error.localizedDescription
            }
        }
    }

    var hasPrinter: Bool { !host.isEmpty && !serial.isEmpty }

    func connectIfNeeded() { connect() }

    /// The options new prints start with (Settings › Print defaults).
    var printDefaults: PrinterStartOptions {
        (defaults.object(forKey: "printLANPrintDefaults") as? Int).map(PrinterStartOptions.init(rawValue:)) ?? PrinterStartOptions()
    }

    /// Keeps a sliced plate for the queue. Tells what went wrong, or nil.
    public func savePrint(_ file: URL, name: String) async -> String? { await library.addPlate(file, name: name) }

    /// Keeps the models of an archive as a project of its name. The ids in the files' order and the project's name.
    public func saveProject(_ files: [(url: URL, name: String)], archive: String, paths: [String]) async -> Result<(ids: [UUID], name: String), Error> {
        await library.addModels(files, project: PrintLibrary.title(ofArchive: archive, paths: paths)).map { models in
            (models.map(\.id), library.folders.first { $0.id == models.first?.folder }?.name ?? "Prints")
        }
    }

    /// Keeps models that were opened: one by itself, several as a project of the first one's name.
    public func saveModels(_ files: [(url: URL, name: String)]) async -> Result<[UUID], Error> {
        await library.addModels(files, project: files.count > 1 ? PrintLibrary.title(ofModel: files[0].name) : nil).map { $0.map(\.id) }
    }

    /// The saved models now on the plate; none for files that were not saved.
    public func onPlate(_ ids: [UUID]) { library.prepare(ids) }

    func prepare(_ job: PrinterJob) {
        // Match the plate's filaments to the AMS slots by material, then by colour.
        let sources = Dictionary(uniqueKeysWithValues: job.usedFilaments.map { index in
            (index, connection.printSources(for: job, filament: index).filter { !$0.isExternal })
        })
        var choices: [Int: Int] = [:]
        AMSAssignmentPicker.suggest(
            types: job.filamentTypes, colors: job.filamentColors, indices: job.usedFilaments,
            slots: [], sourcesByFilament: sources, assignments: &choices
        )
        assignments = choices
        useAMS = !choices.isEmpty || connection.status?.hasAMS == true
        options = nil
        self.job = job
        queuedJobID = job.id
        uploadIfReady()
    }

    var canUpload: Bool {
        guard let job, queuedJobID == job.id, job.model == model, connection.endpoint != nil else { return false }
        return connection.uploadingJobID == nil && connection.startingJobID == nil
    }

    func uploadIfReady() {
        guard canUpload, let job else { return }
        queuedJobID = nil
        if connection.uploadedJobID != job.id { connection.upload(job, configuredModel: model) }
    }
}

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
    private let updates = PrintUpdates()
    private let keepAlive = PrintKeepAlive()
    private var watching: Set<AnyCancellable> = []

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
        connection.$status
            .sink { [weak self] status in self?.follow(status) }
            .store(in: &watching)
        NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)
            .sink { [weak self] _ in self?.becameActive() }
            .store(in: &watching)
        reconnect()
    }

    private func becameActive() {
        follow(connection.status)
        if connection.phase == .connected { connection.refresh() } else { reconnect() }
    }

    private func reconnect() {
        guard flag("printerAutoConnect"), connection.phase == .disconnected, !host.isEmpty, !serial.isEmpty else { return }
        let code = PrinterCodeStore.read(serial: serial)
        guard !code.isEmpty else { return }
        connection.connect(host: host, serial: serial, accessCode: code)
    }

    private func follow(_ status: PrinterStatus?) {
        guard let status, let serial = connection.selectedPrinterSerial else {
            keepAlive.set(false)
            return
        }
        updates.receive(
            status, serial: serial, printer: model.isEmpty ? host : model,
            foreground: UIApplication.shared.applicationState == .active,
            liveActivity: flag("printLANLiveActivity"), alerts: flag("printLANPrintAlerts"),
            stoppedByUser: connection.stopFeedback == .ended
        )
        keepAlive.set(status.isPrintInProgress)
    }

    /// The slicer hands over a sliced plate (.gcode.3mf) in a folder of its own, which goes with the job.
    public func send(_ file: URL, name: String) {
        problem = nil
        readingFile = true
        Task {
            let result = await Task.detached(priority: .userInitiated) {
                Result {
                    let retained = ModelFile(file, cleanup: file.deletingLastPathComponent())
                    return try PrinterJob(file: file, name: name, retainedFile: retained)
                }
            }.value
            readingFile = false
            switch result {
            case .success(let job): prepare(job)
            case .failure(let error): problem = error.localizedDescription
            }
        }
    }

    private func prepare(_ job: PrinterJob) {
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

import SwiftUI
import UIKit

/// Puts sliced plates on the printer's SD card without starting them, to be started on the printer's screen.
/// One after another, beside what the Device tab and the queue do with prints of their own.
@MainActor
final class CardSender: ObservableObject {
    struct Item {
        let file: URL
        let name: String
        /// The saved print it is.
        var print: UUID?
    }

    enum Stage: Equatable {
        case waiting, sending
        case done(count: Int, last: String)
        case failed(String)
    }

    @Published private(set) var stage: Stage?
    /// The one that is on, or that failed, and those after it.
    @Published private(set) var items: [Item] = []
    private(set) var sent = 0
    private var work: Task<Void, Never>?
    private var names: Set<String> = []
    private unowned let hub: BambuHub

    init(hub: BambuHub) { self.hub = hub }

    var active: Bool { stage == .waiting || stage == .sending }

    func send(_ new: [Item]) {
        guard !new.isEmpty else { return }
        // Those of a send that failed are not tried again by the way.
        if !active {
            items = []
            sent = 0
        }
        items += new
        if !active { run() }
    }

    func retry() { if case .failed = stage, !items.isEmpty { run() } }

    func dismiss() {
        if active {
            work?.cancel()
            if stage == .sending { hub.connection.cancelUpload() }
        }
        work = nil
        items = []
        stage = nil
    }

    private func run() {
        stage = .waiting
        work = Task { [weak self] in
            // A little longer when the app is left meanwhile.
            self?.holdOn()
            await self?.sendAll()
            self?.letGo()
        }
    }

    private var time = UIBackgroundTaskIdentifier.invalid

    private func holdOn() {
        letGo()
        time = UIApplication.shared.beginBackgroundTask(withName: "SD card") { [weak self] in
            MainActor.assumeIsolated { self?.letGo() }
        }
    }

    private func letGo() {
        guard time != .invalid else { return }
        UIApplication.shared.endBackgroundTask(time)
        time = .invalid
    }

    private func sendAll() async {
        var last = ""
        while let item = items.first {
            if let problem = await send(item) {
                if !Task.isCancelled { stage = .failed(problem) }
                return
            }
            guard !Task.isCancelled else { return }
            last = item.name
            sent += 1
            items.removeFirst()
            if !items.isEmpty { stage = .waiting }
        }
        let done = Stage.done(count: sent, last: last)
        stage = done
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        try? await Task.sleep(for: .seconds(8))
        if !Task.isCancelled, stage == done { stage = nil }
    }

    /// What went wrong, or nil.
    private func send(_ item: Item) async -> String? {
        let read = await Task.detached(priority: .userInitiated) { [file = item.file, name = item.name] in
            Result { try PrinterJob(file: file, name: name) }
        }.value
        let job: PrinterJob
        switch read {
        case .success(let found): job = found
        case .failure(let error): return error.localizedDescription
        }
        guard hub.hasPrinter else { return "Add your printer on the Device tab first." }
        guard job.model == hub.model else { return "This was sliced for a \(job.model), not for your printer." }
        let connection = hub.connection
        hub.connectIfNeeded()
        var waited = 0.0
        // Another file on its way, or a print just starting, goes first.
        while connection.phase != .connected || connection.uploadingJobID != nil || connection.startingJobID != nil {
            if connection.phase != .connected {
                waited += 0.5
                if waited > 25 { return "The printer isn’t connected. Check that it is on, and on the same Wi‑Fi." }
            }
            try? await Task.sleep(for: .milliseconds(500))
            if Task.isCancelled { return nil }
        }
        stage = .sending
        let name = Self.cardName(item.name, taken: names)
        if let problem = await connection.store(job, as: name) { return problem }
        names.insert(name)
        if let print = item.print { hub.library.sent(print, as: name) }
        return nil
    }

    /// A name to read, without the endings.
    nonisolated static func title(_ name: String) -> String {
        name.replacingOccurrences(of: "(\\.gcode)?(\\.3mf)?$", with: "", options: .regularExpression).replacingOccurrences(of: "_", with: " ")
    }

    /// The name on the printer's screen: the print's own, and when it was sent, so that none takes another's place.
    nonisolated static func cardName(_ name: String, at date: Date = Date(), taken: Set<String> = []) -> String {
        let plain = name.replacingOccurrences(of: "(\\.gcode)?(\\.3mf)?$", with: "", options: .regularExpression)
        let letters = String(plain.unicodeScalars.map { scalar in
            scalar.isASCII && CharacterSet.alphanumerics.contains(scalar) ? Character(scalar) : "-"
        })
        let title = letters.split(separator: "-").joined(separator: "-").prefix(40)
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "dMMM-HHmm"
        let base = "\(title.isEmpty ? "Print" : title)-\(format.string(from: date))"
        var result = base + ".gcode.3mf", number = 2
        while taken.contains(result) {
            result = "\(base)-\(number).gcode.3mf"
            number += 1
        }
        return result
    }
}

/// How sending to the SD card goes, over whatever page shows.
public struct CardSendBanner: View {
    @ObservedObject private var sender = BambuHub.shared.card
    @ObservedObject private var connection = BambuHub.shared.connection
    @AppStorage(PrintLANAccent.key) private var accent = PrintLANAccent.cyanogen

    public init() {}

    public var body: some View {
        ZStack {
            if let stage = sender.stage { banner(stage).transition(.move(edge: .top).combined(with: .opacity)) }
        }
        .animation(.snappy, value: sender.stage)
    }

    private func banner(_ stage: CardSender.Stage) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon(stage)).font(.title3).foregroundStyle(color(stage)).frame(width: 28)
            VStack(alignment: .leading, spacing: 4) {
                Text(title(stage)).font(.subheadline.weight(.semibold)).foregroundStyle(.white).lineLimit(2)
                if stage == .sending {
                    TimelineView(.periodic(from: .now, by: 0.4)) { _ in
                        let progress = connection.uploadProgress
                        let known = (progress?.totalUnitCount ?? 0) > 0
                        ProgressView(value: known ? progress?.fractionCompleted ?? 0 : 0).tint(accent.fill)
                    }
                } else {
                    Text(detail(stage)).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
            if case .failed = stage {
                Button("Try again") { sender.retry() }.font(.subheadline.weight(.semibold)).foregroundStyle(accent.fill).frame(minHeight: 44)
            }
            Button { sender.dismiss() } label: {
                Image(systemName: "xmark").font(.footnote.weight(.bold)).foregroundStyle(.secondary).frame(width: 36, height: 44).contentShape(Rectangle())
            }
            .accessibilityLabel(sender.active ? "Cancel sending" : "Close SD card message")
        }
        .buttonStyle(.plain)
        .padding(.leading, 14)
        .padding(.trailing, 6)
        .padding(.vertical, 8)
        .background(PrintLANTheme.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(.white.opacity(0.12)))
        .shadow(color: .black.opacity(0.4), radius: 12, y: 4)
        .padding(.horizontal, 12)
        .environment(\.colorScheme, .dark)
        .accessibilityElement(children: .contain)
    }

    private var name: String { sender.items.first.map { CardSender.title($0.name) } ?? "the print" }
    private var more: String { sender.items.count > 1 ? " · \(sender.items.count - 1) more to go" : "" }

    private func title(_ stage: CardSender.Stage) -> String {
        switch stage {
        case .waiting: "Getting \(name) ready"
        case .sending: "Sending \(name) to the SD card\(more)"
        case .done(let count, let last): count == 1 ? "\(CardSender.title(last)) is on the SD card" : "\(count) prints are on the SD card"
        case .failed: "\(name) wasn’t sent"
        }
    }

    private func detail(_ stage: CardSender.Stage) -> String {
        switch stage {
        case .waiting: "Waiting for the printer…"
        case .sending: ""
        case .done: "Start it from the files on the printer’s screen."
        case .failed(let reason): reason
        }
    }

    private func icon(_ stage: CardSender.Stage) -> String {
        switch stage {
        case .waiting, .sending: "sdcard"
        case .done: "checkmark.circle.fill"
        case .failed: "exclamationmark.triangle.fill"
        }
    }

    private func color(_ stage: CardSender.Stage) -> Color {
        switch stage {
        case .waiting, .sending: accent.fill
        case .done: .green
        case .failed: .orange
        }
    }
}

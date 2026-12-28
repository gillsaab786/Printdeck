import SwiftUI
import UniformTypeIdentifiers

/// The Prints tab: the saved prints to choose from, put in order and print one after another,
/// and the ones that are done.
public struct PrintsTab: View {
    @ObservedObject private var library = BambuHub.shared.library
    @ObservedObject private var connection = BambuHub.shared.connection
    @AppStorage(PrintLANAccent.key) private var accent: PrintLANAccent = .cyanogen
    @State private var chosen: Set<UUID> = []
    @State private var starting: Set<UUID>?
    @State private var deleting: SavedPrint?
    @State private var renaming: SavedPrint?
    @State private var newName = ""
    @State private var importing = false
    private let onOpenDevice: () -> Void

    public init(onOpenDevice: @escaping () -> Void) { self.onOpenDevice = onOpenDevice }

    private var picked: [SavedPrint] { library.remaining.filter { chosen.contains($0.id) } }

    public var body: some View {
        NavigationStack {
            List {
                if let run = library.run {
                    Section { RunCard(library: library, run: run, status: connection.status, onOpenDevice: onOpenDevice) }
                        .listRowBackground(PrintLANTheme.surface)
                }
                remainingSection
                if !library.printed.isEmpty { printedSection }
            }
            .printDeckPage()
            .overlay { if library.prints.isEmpty { empty } }
            .safeAreaInset(edge: .bottom) { if library.run == nil, !library.remaining.isEmpty { startBar } }
            .navigationTitle("Prints")
            .toolbarTitleDisplayMode(.inlineLarge)
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button { importing = true } label: { Image(systemName: "plus") }
                        .accessibilityLabel("Add a sliced file")
                }
            }
        }
        .environment(\.printLANAccent, accent)
        .tint(accent.tint)
        .confirmationDialog("Is the plate empty?", isPresented: Binding(
            get: { starting != nil }, set: { if !$0 { starting = nil } }
        ), titleVisibility: .visible, presenting: starting) { ids in
            Button(ids.count == 1 ? "Yes, print it" : "Yes, start the first of \(ids.count)") {
                library.begin(ids)
                chosen = []
            }
        } message: { ids in
            Text(ids.count == 1
                ? "The print starts right away."
                : "After each print, PrintDeck waits for you to clear the plate before it starts the next.")
        }
        .confirmationDialog("Delete \(deleting?.name ?? "this print")?", isPresented: Binding(
            get: { deleting != nil }, set: { if !$0 { deleting = nil } }
        ), titleVisibility: .visible, presenting: deleting) { print in
            Button("Delete", role: .destructive) { library.delete(print.id) }
        }
        .alert("Rename", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } }), presenting: renaming) { print in
            TextField("Name", text: $newName)
            Button("Cancel", role: .cancel) {}
            Button("Save") { library.rename(print.id, to: newName) }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [UTType(filenameExtension: "3mf") ?? .data], allowsMultipleSelection: true) { result in
            guard case .success(let files) = result else { return }
            Task {
                for file in files {
                    if let problem = await library.add(file, name: file.lastPathComponent) {
                        library.problem = "\(file.lastPathComponent): \(problem)"
                    }
                }
            }
        }
        .background {
            Color.clear.alert("PrintDeck", isPresented: Binding(get: { library.problem != nil }, set: { if !$0 { library.problem = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(library.problem ?? "")
            }
        }
    }

    private var empty: some View {
        ContentUnavailableView {
            Label("No saved prints", systemImage: "tray")
        } description: {
            Text("Slice a model, then tap Save to Prints in Preview. You can also add a sliced file with +.")
        }
    }

    // MARK: To print

    private var remainingSection: some View {
        let prints = library.remaining
        return Section {
            ForEach(prints) { print in
                PrintRow(print: print, state: state(print), chosen: chosen.contains(print.id), choosable: library.run == nil,
                         onChoose: { choose(print.id) }) { menu(print) }
                    .swipeActions {
                        if library.run?.current != print.id { Button("Delete", role: .destructive) { deleting = print } }
                    }
            }
            .onMove { library.move(from: $0, to: $1) }
        } header: {
            if !prints.isEmpty {
                HStack {
                    Text("To print · \(prints.count)")
                    Spacer()
                    if PrintLibrary.minutes(prints) > 0 { Text(PrintTime.text(PrintLibrary.minutes(prints))) }
                }
            }
        } footer: {
            if prints.count > 1 { Text("Hold and drag to change the order. Tap the circles to print only some.") }
        }
        .listRowBackground(PrintLANTheme.surface)
    }

    private func choose(_ id: UUID) {
        if chosen.contains(id) { chosen.remove(id) } else { chosen.insert(id) }
    }

    private func state(_ print: SavedPrint) -> PrintRowState {
        guard let run = library.run else { return .plain }
        if run.current == print.id {
            return run.stage == .printing ? .printing(connection.status?.progress) : run.stage == .sending ? .sending : .plain
        }
        if library.next?.id == print.id { return .next }
        return run.pending.contains(print.id) ? .queued : .plain
    }

    // MARK: Printed

    private var printedSection: some View {
        Section {
            ForEach(library.printed) { print in
                HStack(spacing: 8) {
                    PrintRow(print: print, state: .plain, chosen: false, choosable: false, onChoose: {}) { menu(print) }
                    Button("Again") { library.printAgain(print.id) }
                        .font(.subheadline.weight(.semibold))
                        .buttonStyle(.borderless)
                        .padding(.horizontal, 12)
                        .frame(minHeight: 34)
                        .background(accent.fill.opacity(0.18), in: Capsule())
                        .accessibilityLabel("Print \(print.name) again")
                }
                .swipeActions { Button("Delete", role: .destructive) { deleting = print } }
            }
        } header: {
            Text("Printed · \(library.printed.count)")
        } footer: {
            Text("Again puts it back at the end of the list to print.")
        }
        .listRowBackground(PrintLANTheme.surface)
    }

    @ViewBuilder
    private func menu(_ print: SavedPrint) -> some View {
        if library.run == nil {
            Button { starting = [print.id] } label: { Label("Print now", systemImage: "play") }
        }
        if library.run?.current != print.id {
            if print.remaining {
                Button { library.markPrinted(print.id) } label: { Label("Mark as printed", systemImage: "checkmark") }
            } else {
                Button { library.printAgain(print.id) } label: { Label("Move to the list to print", systemImage: "arrow.uturn.up") }
            }
        }
        Button {
            newName = print.name
            renaming = print
        } label: { Label("Rename", systemImage: "pencil") }
        ShareLink(item: PrintLibrary.file(print.id)) { Label("Share file", systemImage: "square.and.arrow.up") }
        if library.run?.current != print.id {
            Button(role: .destructive) { deleting = print } label: { Label("Delete", systemImage: "trash") }
        }
    }

    // MARK: Start

    private var startBar: some View {
        let prints = picked.isEmpty ? library.remaining : picked
        let minutes = PrintLibrary.minutes(prints)
        let what = picked.isEmpty ? (prints.count == 1 ? "Print" : "Print all \(prints.count)") : "Print \(prints.count) selected"
        return Button { starting = Set(prints.map(\.id)) } label: {
            Label(minutes > 0 ? "\(what) · \(PrintTime.text(minutes))" : what, systemImage: "play.fill")
        }
        .buttonStyle(PrintLANPrimaryButton())
        .padding(.horizontal, 20)
        .padding(.bottom, 8)
    }
}

// MARK: - Pieces

enum PrintRowState: Equatable {
    case plain, next, queued, sending
    case printing(Int?)
}

private struct PrintRow<Menu: View>: View {
    let print: SavedPrint
    let state: PrintRowState
    let chosen: Bool
    let choosable: Bool
    let onChoose: () -> Void
    @ViewBuilder let menu: Menu
    @Environment(\.printLANAccent) private var accent

    var body: some View {
        HStack(spacing: 12) {
            if choosable {
                Button(action: onChoose) {
                    Image(systemName: chosen ? "checkmark.circle.fill" : "circle")
                        .font(.title2)
                        .foregroundStyle(chosen ? accent.fill : Color.secondary)
                        .frame(width: 32, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(chosen ? "Selected" : "Select")
            }
            PrintPicture(id: print.id)
            VStack(alignment: .leading, spacing: 4) {
                Text(print.name).font(.body.weight(.medium)).lineLimit(2)
                HStack(spacing: 6) {
                    if let mark { StateChip(text: mark.text, color: mark.color) }
                    Text(facts).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            SwiftUI.Menu { menu } label: {
                Image(systemName: "ellipsis").foregroundStyle(.secondary).frame(width: 32, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("More for \(print.name)")
        }
        .contentShape(Rectangle())
        .contextMenu { menu }
    }

    private var facts: String {
        [print.minutes.map(PrintTime.text),
         print.grams.map { "\(Int($0.rounded())) g" },
         print.materials.isEmpty ? nil : Array(Set(print.materials)).sorted().joined(separator: ", ")]
            .compactMap { $0 }.joined(separator: " · ")
    }

    private var mark: (text: String, color: Color)? {
        switch state {
        case .printing(let progress): return (progress.map { "Printing \($0)%" } ?? "Printing", accent.fill)
        case .sending: return ("Sending", accent.fill)
        case .next: return ("Next", accent.fill)
        case .queued: return ("In queue", .secondary)
        case .plain: break
        }
        let when = print.finished?.formatted(.dateTime.day().month().hour().minute()) ?? ""
        switch print.outcome {
        case .waiting: return print.timesPrinted > 0 ? ("Printed \(print.timesPrinted)× before", .secondary) : nil
        case .printed: return (print.timesPrinted > 1 ? "\(print.timesPrinted)× · \(when)" : when, .green)
        case .failed: return ("Failed", .red)
        case .stopped: return ("Stopped", .orange)
        case .unknown: return ("Not sure", .orange)
        }
    }
}

private struct StateChip: View {
    let text: String
    let color: Color

    var body: some View {
        Text(text)
            .font(.caption.weight(.semibold))
            .foregroundStyle(color == .secondary ? Color.secondary : color)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(color.opacity(0.18), in: Capsule())
    }
}

/// The slicer's picture of the plate.
private struct PrintPicture: View {
    let id: UUID
    @State private var image: CGImage?

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.white.opacity(0.06))
            if let image {
                Image(decorative: image, scale: 1).resizable().scaledToFit().padding(2)
            } else {
                Image(systemName: "cube").foregroundStyle(.secondary)
            }
        }
        .frame(width: 54, height: 54)
        .task(id: id) {
            let file = PrintLibrary.file(id)
            image = await Task.detached(priority: .utility) { (try? PrinterJob.savedThumbnail(file: file)) ?? nil }.value
        }
    }
}

/// Where the run is, and the one thing it needs.
private struct RunCard: View {
    @ObservedObject var library: PrintLibrary
    let run: PrintLibrary.Run
    let status: PrinterStatus?
    let onOpenDevice: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                if let shown = run.stage == .clearPlate ? library.next : library.current { PrintPicture(id: shown.id) }
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.headline)
                    Text(detail).font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            if run.stage == .printing, let progress = status?.progress {
                ProgressView(value: Double(min(max(progress, 0), 100)), total: 100)
            } else if run.stage == .sending {
                ProgressView().frame(maxWidth: .infinity)
            }
            if let line = rest { Text(line).font(.footnote).foregroundStyle(.secondary) }
            switch run.stage {
            case .clearPlate:
                Button { library.startNext() } label: { Label("Plate is clear, start it", systemImage: "play.fill") }
                    .buttonStyle(PrintLANPrimaryButton())
            case .stopped:
                Button { library.retry() } label: { Label("Plate is clear, try again", systemImage: "arrow.clockwise") }
                    .buttonStyle(PrintLANPrimaryButton())
                HStack(spacing: 10) {
                    Button("Device tab", action: onOpenDevice).frame(maxWidth: .infinity, minHeight: 40)
                    if let next = library.next {
                        Button("Skip to \(next.name)") { library.skip() }.lineLimit(1).frame(maxWidth: .infinity, minHeight: 40)
                    }
                }
                .buttonStyle(.borderless)
            default:
                EmptyView()
            }
            if run.stage != .sending, !(run.stage == .printing && run.pending.isEmpty) {
                Button(run.stage == .printing ? "Stop after this one" : "End the queue", role: .destructive) { library.end() }
                    .buttonStyle(.borderless)
                    .frame(maxWidth: .infinity, minHeight: 36)
            }
        }
        .padding(.vertical, 6)
    }

    private var title: String {
        switch run.stage {
        case .sending: "Sending \(library.current?.name ?? "")"
        case .printing: library.current?.name ?? "Printing"
        case .clearPlate: "Clear the plate"
        case .stopped: library.current?.name ?? "Queue stopped"
        }
    }

    private var detail: String {
        switch run.stage {
        case .sending: return "It starts as soon as it’s on the printer."
        case .printing:
            guard let finish = status?.estimatedFinish else { return status?.activityLabel ?? "Printing" }
            let left = max(0, Int(finish.timeIntervalSinceNow / 60))
            return "\(PrintTime.text(left)) left · done \(finish.formatted(date: .omitted, time: .shortened))"
        case .clearPlate:
            return library.next.map { "Next: \($0.name)" + ($0.minutes.map { " · \(PrintTime.text($0))" } ?? "") } ?? ""
        case .stopped: return run.reason ?? "The queue stands still."
        }
    }

    private var rest: String? {
        let waiting = library.prints.filter { run.pending.contains($0.id) }
        guard !waiting.isEmpty else { return nil }
        let minutes = PrintLibrary.minutes(waiting)
        return "\(waiting.count) more in the queue" + (minutes > 0 ? " · \(PrintTime.text(minutes))" : "")
    }
}

/// How many prints are left, for the tab's badge.
public struct RemainingPrints: DynamicProperty {
    @ObservedObject private var library = BambuHub.shared.library
    public init() {}
    public var count: Int { library.remaining.count }
}

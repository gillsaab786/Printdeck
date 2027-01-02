import SwiftUI
import UniformTypeIdentifiers

/// What the page works out is told by this alone, so that a percent more does not draw the page anew
/// under an open menu.
@MainActor
final class WorkingOut: ObservableObject {
    @Published var model: UUID?
    @Published var done = 0.0
}

/// The Prints tab: what to print next, the saved parts and prints by their folders, and what is printed.
public struct PrintsTab: View {
    @ObservedObject private var library = BambuHub.shared.library
    /// Not observed here: the printer reports each second, and a page drawn anew closes its menus.
    private let connection = BambuHub.shared.connection
    @AppStorage(PrintLANAccent.key) private var accent: PrintLANAccent = .cyanogen
    @State private var page = PrintsPage.all
    /// How far the list stands to the side, under the finger or springing back.
    @State private var aside: CGFloat = 0
    @State private var chosen: Set<UUID> = []
    @State private var chosenModels: Set<UUID> = []
    @State private var starting: Set<UUID>?
    @State private var importing = false
    @State private var naming: Naming?
    @State private var deleting: Deleting?
    @State private var planning = false
    @State private var preparing: Preparing?
    /// The model being sliced to find out its time, and how far that is.
    @State private var working = WorkingOut()
    /// The settings the last slice for a time was made with.
    @State private var settled: PrintSettings?
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var still
    private let onOpenDevice: () -> Void
    private let settings: PrintSettings?
    private let setup: PlateSetup?
    private let onChangeSetup: () -> Void
    private let bed: PlateBed?
    private let shape: (URL) async -> PartShape?
    private let fits: ([URL]) async -> Bool?
    private let estimate: (URL, @escaping @Sendable (Double) -> Void) async -> EstimateResult
    private let plateInUse: () -> Bool
    private let onPrepare: ([URL], Bool, Bool) -> Void
    private let onOpenArchive: ([URL]) -> Void

    /// - settings: the print settings now chosen; nil before there are any.
    /// - setup: the filament and print order selected; onChangeSetup leads to where they are changed.
    /// - bed: the printer's plate.
    /// - shape: the size and picture of a file of the app; nil when it cannot be read.
    /// - fits: whether the slicer arranges files of the app on one plate; nil when it did not find out.
    /// - estimate: slices a file of the app by itself with them, telling how far it is.
    /// - plateInUse: whether models stand on the plate.
    /// - onPrepare: puts files of the app on the plate, with the first flag on an emptied one, and
    ///   with the second slices it at once.
    /// - onOpenArchive: shows what is in a ZIP archive.
    public init(onOpenDevice: @escaping () -> Void, settings: PrintSettings? = nil,
                setup: PlateSetup? = nil, onChangeSetup: @escaping () -> Void = {},
                bed: PlateBed? = nil, shape: @escaping (URL) async -> PartShape? = { _ in nil }, fits: @escaping ([URL]) async -> Bool? = { _ in nil },
                estimate: @escaping (URL, @escaping @Sendable (Double) -> Void) async -> EstimateResult = { _, _ in .cancelled },
                plateInUse: @escaping () -> Bool = { false },
                onPrepare: @escaping ([URL], Bool, Bool) -> Void = { _, _, _ in }, onOpenArchive: @escaping ([URL]) -> Void = { _ in }) {
        self.onOpenDevice = onOpenDevice
        self.settings = settings
        self.setup = setup
        self.onChangeSetup = onChangeSetup
        self.bed = bed
        self.shape = shape
        self.fits = fits
        self.estimate = estimate
        self.plateInUse = plateInUse
        self.onPrepare = onPrepare
        self.onOpenArchive = onOpenArchive
    }

    /// For the self-test's pictures.
    init(page: PrintsPage, onOpenDevice: @escaping () -> Void = {}) {
        self.init(onOpenDevice: onOpenDevice)
        _page = State(initialValue: page)
    }

    /// What a name typed in is for.
    private struct Naming: Identifiable {
        enum Use { case folder, folderFor(print: UUID), folderForModels([UUID]), renameFolder(UUID), renameModel(UUID), renamePrint(UUID) }

        let id = UUID()
        let use: Use
        var name = ""

        var title: String {
            switch use {
            case .folder, .folderFor, .folderForModels: "New folder"
            case .renameFolder: "Rename folder"
            case .renameModel, .renamePrint: "Rename"
            }
        }
    }

    private enum Deleting {
        case print(SavedPrint), models([SavedModel]), folder(PrintFolder)

        var title: String {
            switch self {
            case .print(let print): "Delete “\(print.name)”?"
            case .models(let models): models.count == 1 ? "Delete “\(models[0].name)”?" : "Delete \(models.count) parts?"
            case .folder(let folder): "Delete “\(folder.name)”?"
            }
        }
    }

    /// Models on their way to a plate that has others on it.
    private struct Preparing {
        let models: [SavedModel]
        let slice: Bool
    }

    private var folder: UUID? { if case .folder(let id) = page { id } else { nil } }
    private func shown(_ place: UUID?) -> Bool { folder == nil || folder == place }

    private var models: [SavedModel] {
        switch page {
        case .list: library.listed.compactMap { if case .model(let model) = $0 { model } else { nil } }
        case .printed: []
        default: library.models.filter { shown($0.folder) }
        }
    }

    private var remaining: [SavedPrint] { library.remaining.filter { shown($0.folder) } }
    private var pickedModels: [SavedModel] { page == .list ? [] : models.filter { chosenModels.contains($0.id) } }
    private var picked: [SavedPrint] { remaining.filter { chosen.contains($0.id) } }
    private var nothing: Bool { library.prints.isEmpty && library.folders.isEmpty && library.models.isEmpty }
    private var color: Color { PlateSetupRow.color(setup?.filaments.first?.color ?? "") ?? accent.fill }

    // In pieces, which the compiler checks one by one.
    public var body: some View {
        asks(content(plan))
            .sheet(item: $naming) { naming in
                NameSheet(title: naming.title, name: naming.name) { name(naming, $0) }
                    .environment(\.printLANAccent, accent)
                    .tint(accent.tint)
                    .preferredColorScheme(.dark)
            }
            .background {
                Color.clear.sheet(isPresented: $planning) {
                    PrintPlanner(library: library, connection: connection, prints: page == .list ? listedPrints : remaining) { chosen = $0 }
                        .environment(\.printLANAccent, accent)
                        .tint(accent.tint)
                }
            }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
                guard case .success(let files) = result else { return }
                Task { await take(files) }
            }
    }

    private func content(_ plan: PlatePlan) -> some View {
        NavigationStack {
            list(plan)
                .printDeckPage()
                .id(page)
                .offset(x: aside)
                .gesture(SideSwipe(onMove: drag, onEnd: letGo))
                .overlay { if nothing { empty } }
                .background(Color.black)
                .safeAreaInset(edge: .top, spacing: 0) {
                    if !nothing {
                        PrintsStrip(library: library, page: page, color: color, onPick: open, onNewFolder: { naming = Naming(use: .folder) }) { folderMenu($0) }
                    }
                }
                .safeAreaInset(edge: .bottom) { bar(plan).animation(.bouncy, value: chosenModels.isEmpty && chosen.isEmpty) }
                .printDeckTabRoom()
                .navigationTitle("Prints")
                .toolbarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .primaryAction) {
                        Button { importing = true } label: { Image(systemName: "plus") }
                            .accessibilityLabel("Add files")
                    }
                }
        }
        .environment(\.printLANAccent, accent)
        .tint(accent.tint)
        // One thing at a time, only while the tab shows: leaving it stops the slice, and the engine is free.
        .task(id: Job(work: nextWork(plan), settings: settings, bed: bed, active: scenePhase == .active && naming == nil && deleting == nil)) { await work(nextWork(plan)) }
        .onAppear {
            if let opening = library.opening { page = .folder(opening) }
            library.opening = nil
        }
    }

    @ViewBuilder
    private func list(_ plan: PlatePlan) -> some View {
        List {
            if let run = library.run {
                Section { RunCard(library: library, connection: connection, run: run, onOpenDevice: onOpenDevice) }
                    .listRowBackground(PrintLANTheme.surface)
            }
            switch page {
            case .list: listSections(plan)
            case .printed: printedSection(everything: true)
            default:
                if !nothing { summary(plan) }
                readySection
                modelSection(plan)
                printedSection(everything: false)
            }
        }
        // The list shows its handles to drag by.
        .environment(\.editMode, .constant(page == .list ? .active : .inactive))
        .animation(.bouncy, value: library.list)
        .animation(.bouncy, value: library.models.map { [$0.id.uuidString, "\($0.done)", $0.folder?.uuidString ?? ""] })
        .animation(.bouncy, value: library.prints.map { [$0.id.uuidString, $0.outcome.rawValue, $0.folder?.uuidString ?? ""] })
    }

    // MARK: From page to page, as Now Feed+ does

    private var pages: [PrintsPage] { [.list, .all, .printed] + library.folders.map { .folder($0.id) } }

    /// The next page comes in from its side and settles with a bounce.
    private func open(_ next: PrintsPage) {
        guard next != page, let to = pages.firstIndex(of: next) else { return }
        move(to: next, from: to > (pages.firstIndex(of: page) ?? 0) ? 1 : -1, speed: 0)
    }

    private func move(to next: PrintsPage, from side: CGFloat, speed: CGFloat) {
        // A firmer tick into or out of the folders.
        let crosses = { if case .folder = $0 { true } else { false } } as (PrintsPage) -> Bool
        if crosses(page) != crosses(next) { UIImpactFeedbackGenerator(style: .medium).impactOccurred() } else { UISelectionFeedbackGenerator().selectionChanged() }
        chosen = []
        chosenModels = []
        page = next
        aside = still ? 0 : side * 90
        spring(speed)
    }

    private func spring(_ speed: CGFloat) {
        guard aside != 0 else { return }
        withAnimation(.interpolatingSpring(mass: 1, stiffness: 320, damping: 19, initialVelocity: -speed / max(40, abs(aside)) * (aside < 0 ? -1 : 1) * 0.15)) { aside = 0 }
    }

    private func next(_ direction: Int) -> PrintsPage? {
        guard let now = pages.firstIndex(of: page), pages.indices.contains(now + direction) else { return nil }
        return pages[now + direction]
    }

    /// It follows the finger, heavier where there is nothing more.
    private func drag(_ far: CGFloat) {
        guard !nothing else { return }
        aside = far * (next(far < 0 ? 1 : -1) == nil ? 0.22 : 0.55)
    }

    private func letGo(_ far: CGFloat, _ speed: CGFloat) {
        let wanted = abs(far) > 70 || abs(speed) > 250
        let direction = (abs(speed) > 250 ? speed : far) < 0 ? 1 : -1
        if wanted, !nothing, let next = next(direction) {
            move(to: next, from: CGFloat(direction), speed: speed)
        } else {
            if wanted { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
            spring(speed)
        }
    }

    // MARK: Questions

    private func asks(_ page: some View) -> some View {
        page
            .alert(deleting?.title ?? "", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting) { what in
                switch what {
                case .print(let print): Button("Delete", role: .destructive) { library.delete(print.id) }
                case .models(let models):
                    Button("Delete", role: .destructive) {
                        for model in models { library.delete(model: model.id) }
                        chosenModels = []
                    }
                case .folder(let item):
                    Button("Delete everything in it", role: .destructive) { delete(item, all: true) }
                    Button("Keep what’s in it") { delete(item, all: false) }
                }
                Button("Cancel", role: .cancel) {}
            } message: { what in
                switch what {
                case .print: Text("The sliced print goes. The parts it was made of stay.")
                case .models: Text("It goes from the app, and can’t be brought back.")
                case .folder: Text("Keep what’s in it moves its parts and prints to All parts.")
                }
            }
            .background {
                Color.clear.confirmationDialog("The plate in Prepare isn’t empty", isPresented: Binding(
                    get: { preparing != nil }, set: { if !$0 { preparing = nil } }
                ), titleVisibility: .visible, presenting: preparing) { wanted in
                    Button("Empty it first") { prepare(wanted, emptied: true) }
                    Button("Add to what’s there") { prepare(wanted, emptied: false) }
                } message: { _ in
                    Text("Emptying can be undone in Prepare.")
                }
            }
            .background {
                Color.clear.alert("Is the plate empty?", isPresented: Binding(
                    get: { starting != nil }, set: { if !$0 { starting = nil } }
                ), presenting: starting) { ids in
                    Button(ids.count == 1 ? "Yes, print it" : "Yes, start the first of \(ids.count)") {
                        library.begin(ids)
                        chosen = []
                    }
                    Button("Cancel", role: .cancel) {}
                } message: { ids in
                    Text(library.prints.filter { ids.contains($0.id) }.map(\.copiesLeft).reduce(0, +) == 1
                        ? "The print starts right away."
                        : "After each print, 3D Pro waits for you to clear the plate before it starts the next.")
                }
            }
            .background {
                Color.clear.alert("3D Pro", isPresented: Binding(get: { library.problem != nil }, set: { if !$0 { library.problem = nil } })) {
                    Button("OK", role: .cancel) {}
                } message: {
                    Text(library.problem ?? "")
                }
            }
    }

    private func name(_ naming: Naming, _ name: String) {
        withAnimation(.bouncy) {
            switch naming.use {
            case .folder: if let id = library.addFolder(name) { open(.folder(id)) }
            case .folderFor(let print): if let id = library.addFolder(name) { library.put(print, in: id) }
            case .folderForModels(let models):
                if let id = library.addFolder(name) { for model in models { library.put(model: model, in: id) } }
                chosenModels = []
            case .renameFolder(let id): library.renameFolder(id, to: name)
            case .renameModel(let id): library.rename(model: id, to: name)
            case .renamePrint(let id): library.rename(id, to: name)
            }
        }
    }

    private func delete(_ item: PrintFolder, all: Bool) {
        if folder == item.id { open(.all) }
        withAnimation(.bouncy) { if all { library.deleteProject(item.id) } else { library.deleteFolder(item.id) } }
    }

    private var empty: some View {
        ContentUnavailableView {
            Label("No saved prints", systemImage: "tray")
        } description: {
            Text("Slice a model, then tap Save to Prints in Preview. You can also add models, a zip or a sliced file with +.")
        }
    }

    /// Sliced files join the prints, models the ones to slice, and an archive shows what is in it.
    private func take(_ files: [URL]) async {
        var models: [(url: URL, name: String)] = []
        for file in files {
            let name = file.lastPathComponent
            let type = file.pathExtension.lowercased()
            if name.lowercased().hasSuffix(".gcode.3mf") {
                if let problem = await library.add(file, name: name, folder: folder) { library.problem = "\(name): \(problem)" }
            } else if type == "3mf" {
                // With its G-code it is a sliced plate, without it a project to slice.
                if await library.add(file, name: name, folder: folder) != nil { models.append((file, name)) }
            } else if PrintLibrary.modelTypes.contains(type) {
                models.append((file, name))
            } else if type != "zip" {
                library.problem = "\(name) is neither a model nor a sliced plate."
            }
        }
        if !models.isEmpty, case .failure(let error) = await library.addModels(models, folder: folder) {
            library.problem = error.localizedDescription
        }
        let archives = files.filter { $0.pathExtension.lowercased() == "zip" }
        if !archives.isEmpty { onOpenArchive(archives) }
    }

    // MARK: Which parts print together

    /// The parts still to print, and the ones picked, over plates: one of each. In the list, the plate
    /// that comes next is made around its first part.
    private var plan: PlatePlan {
        guard let bed else { return PlatePlan() }
        let picked = page == .list ? Set(leadingModel.map { [$0.id] } ?? []) : chosenModels
        let parts = models.compactMap { model -> PlatePart? in
            guard model.estimable, picked.contains(model.id) || page == .list || !model.done && !library.sliced(model.id),
                  let size = model.size, size.count == 3, size[2] <= bed.height || bed.height <= 0,
                  size[0] <= bed.width && size[1] <= bed.depth || bed.turns && size[1] <= bed.width && size[0] <= bed.depth else { return nil }
            return PlatePart(id: model.id, width: size[0], depth: size[1])
        }
        return PlatePlan(parts, picked: picked, bed: bed, answers: library.answers(context))
    }

    /// What the slicer's answers hold for; the same after a restart.
    private var context: String { "\(settings.map { String(describing: $0) } ?? "")|\(bed.map { String(describing: $0) } ?? "")" }

    private static let rainbow: [Color] = [
        Color(red: 1, green: 0.23, blue: 0.19), Color(red: 1, green: 0.58, blue: 0), Color(red: 1, green: 0.87, blue: 0.1),
        Color(red: 0.2, green: 0.82, blue: 0.35), Color(red: 0.1, green: 0.58, blue: 1), Color(red: 0.42, green: 0.36, blue: 0.95), Color(red: 0.8, green: 0.4, blue: 1),
    ]

    /// The thick line under a part, with the number of its plate for who does not tell the colours apart.
    @ViewBuilder
    private func plateLine(_ plate: PlatePlan.Plate) -> some View {
        if let colour = plate.colour {
            let tint = Self.rainbow[colour % PlatePlan.colours]
            HStack(spacing: 8) {
                Capsule().fill(tint).frame(height: 5)
                Text("\(colour + 1)").font(.caption2.weight(.bold)).monospacedDigit().foregroundStyle(tint)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Plate colour \(colour + 1)")
        }
    }

    /// How many plates all take, and each colour to pick its parts with one tap.
    @ViewBuilder
    private func platesRow(_ plan: PlatePlan) -> some View {
        let coloured = plan.plates.filter { $0.colour != nil }.sorted { ($0.colour ?? 0) < ($1.colour ?? 0) }
        if !coloured.isEmpty {
            let count = plan.plates.reduce(0) { $0 + $1.parts.count }
            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(count) parts on \(plan.plates.count) \(plan.plates.count == 1 ? "plate" : "plates")").foregroundStyle(.white)
                    Text(plan.plates.allSatisfy(\.sure) ? "Same colour prints together. Tap a colour to select it." : "Same colour prints together. Checking with the slicer…")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(coloured, id: \.colour) { plate in
                            let all = Set(plate.parts)
                            let chosen = chosenModels == all
                            let total = settings.map { ModelEstimate.total(models.filter { all.contains($0.id) }, $0) }
                            Button { withAnimation(.bouncy) { chosenModels = chosen ? [] : all } } label: {
                                VStack(alignment: .leading, spacing: 5) {
                                    Text("\(all.count) parts" + (total.map { $0.known == all.count ? " · \(PrintTime.text($0.minutes))" : "" } ?? ""))
                                        .font(.footnote.weight(.semibold)).monospacedDigit().foregroundStyle(.white)
                                    plateLine(plate)
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .frame(minWidth: 96, minHeight: 46)
                                .fixedSize(horizontal: true, vertical: false)
                                .background(.white.opacity(chosen ? 0.18 : 0.07), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(Bounce())
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel("Select plate \((plate.colour ?? 0) + 1), \(all.count) parts")
                            .accessibilityAddTraits(chosen ? [.isButton, .isSelected] : .isButton)
                        }
                    }
                }
            }
            .padding(.vertical, 4)
            .listRowBackground(PrintLANTheme.surface)
        }
    }

    // MARK: Time and filament

    /// The size and picture of each part, then what fits together, then the slow slices for the times.
    private enum Work: Hashable { case shape(UUID), fit(Set<UUID>), estimate(UUID) }

    private struct Job: Hashable {
        let work: Work?
        let settings: PrintSettings?
        let bed: PlateBed?
        let active: Bool
    }

    private func nextWork(_ plan: PlatePlan) -> Work? {
        if let model = models.first(where: { $0.size == nil || $0.drawn == nil }) { return .shape(model.id) }
        if let question = plan.question { return .fit(question) }
        guard let settings else { return nil }
        return models.first { $0.estimable && $0.estimate(with: settings) == nil }.map { .estimate($0.id) }
    }

    /// Does one thing; what it finds makes another one the next. All of it is kept, so nothing is done twice.
    private func work(_ work: Work?) async {
        guard scenePhase == .active, naming == nil, deleting == nil, let settings, let work else { return }
        switch work {
        case .shape(let id):
            guard let model = library.models.first(where: { $0.id == id }) else { return }
            let found = await shape(PrintLibrary.file(model))
            if !Task.isCancelled { library.measured(id, found) }
        case .fit(let ids):
            let context = context
            // In the list's order, as they are put on the plate to slice.
            let answer = await fits(library.models.filter { ids.contains($0.id) }.map { PrintLibrary.file($0) })
            if !Task.isCancelled { library.fitting(ids, answer, context: context) }
        case .estimate(let id):
            guard let model = library.models.first(where: { $0.id == id }) else { return }
            // While the app starts, or a file brings its own, the settings change more than once.
            if settled != settings {
                try? await Task.sleep(for: .seconds(2))
                if Task.isCancelled { return }
                settled = settings
            }
            let working = working
            working.model = id
            working.done = 0
            let result = await estimate(PrintLibrary.file(model)) { done in
                Task { @MainActor in
                    if working.model == id { working.done = done }
                }
            }
            if working.model == id { working.model = nil }
            if !Task.isCancelled { library.estimated(id, result, with: settings) }
        }
    }

    @ViewBuilder
    private func totalRow(_ settings: PrintSettings) -> some View {
        // Of what is left, once something is printed.
        let all = models.filter(\.estimable)
        let left = all.filter { !$0.done }
        let shown = left.isEmpty ? all : left
        let total = ModelEstimate.total(shown, settings)
        let what = left.count < all.count && !left.isEmpty ? "\(shown.count) parts left" : "All \(shown.count) parts"
        HStack(spacing: 12) {
            Image(systemName: "scalemass").frame(width: 28).foregroundStyle(accent.fill)
            VStack(alignment: .leading, spacing: 2) {
                Text(total.known == 0 ? "Working out time and filament…"
                    : "\(total.known == shown.count ? what : "\(total.known) of \(shown.count) parts"): \(PrintTime.text(total.minutes))")
                    .foregroundStyle(.white).contentTransition(.numericText())
                Text((total.known > 0 ? "\(ModelEstimate.weight(total.grams)) · \(ModelEstimate.length(total.meters)) of " : "With ")
                    + PrintSettings.short(settings.filament))
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Button { library.forgetEstimates(shown.map(\.id)) } label: {
                Image(systemName: "arrow.clockwise").foregroundStyle(.secondary).frame(width: 32, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Work it out again")
        }
        .accessibilityElement(children: .contain)
        .listRowBackground(PrintLANTheme.surface)
    }

    // MARK: A folder, or everything

    private func summary(_ plan: PlatePlan) -> some View {
        Section {
            let item = library.folders.first { $0.id == folder }
            let progress = library.progress(of: folder)
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 8) {
                    if let item { Text(item.name).font(.title3.weight(.bold)).foregroundStyle(.white) }
                    Text(progress.total == 0 ? "Nothing in here yet" : "\(progress.done) printed · \(progress.total - progress.done) left").font(.headline)
                        .contentTransition(.numericText())
                    if progress.total > 0 { ProgressView(value: Double(progress.done), total: Double(progress.total)).tint(.green) }
                }
                if let item {
                    SwiftUI.Menu { folderMenu(item) } label: {
                        Image(systemName: "ellipsis").foregroundStyle(.secondary).frame(width: 36, height: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("More for \(item.name)")
                }
            }
            .listRowBackground(PrintLANTheme.surface)
            if let settings, models.contains(where: \.estimable) { totalRow(settings) }
            platesRow(plan)
            if let setup, !models.isEmpty {
                PlateSetupRow(setup, onChange: onChangeSetup).listRowBackground(PrintLANTheme.surface)
            }
            if !remaining.isEmpty {
                PlannerRow(library: library, connection: connection, prints: remaining) { planning = true }
                    .listRowBackground(PrintLANTheme.surface)
            }
        }
    }

    @ViewBuilder
    private func folderMenu(_ item: PrintFolder) -> some View {
        let left = library.models.filter { $0.folder == item.id && !$0.done }
        if !left.isEmpty {
            Button { library.addToList(left.map(\.id)) } label: { Label("Add all \(left.count) left to Up next", systemImage: "text.badge.plus") }
            Button { ask(left) } label: { Label("Open all \(left.count) in Prepare", systemImage: "cube") }
        }
        Button { naming = Naming(use: .renameFolder(item.id), name: item.name) } label: { Label("Rename folder", systemImage: "pencil") }
        Button(role: .destructive) { deleting = .folder(item) } label: { Label("Delete folder", systemImage: "trash") }
    }

    /// Where every folder shows, the one it is in.
    private func folderName(_ id: UUID?) -> String? { folder == nil ? library.folders.first { $0.id == id }?.name : nil }

    // MARK: Parts left to print

    @ViewBuilder
    private func modelSection(_ plan: PlatePlan) -> some View {
        let left = models.filter { !$0.done }
        if !left.isEmpty {
            Section {
                ForEach(left) { model in
                    ModelRow(
                        model: model, settings: settings, working: working, color: color, folder: folderName(model.folder),
                        place: library.place(model.id), sliced: library.sliced(model.id), chosen: chosenModels.contains(model.id), mates: mates(model, plan),
                        onChoose: { withAnimation(.bouncy) { toggle(model.id) } }, onSlice: { ask([model], slice: true) }
                    ) { menu(model) } line: {
                        if let plate = plan.plate(of: model.id) { plateLine(plate) }
                    }
                    .listRowSeparator(plan.plate(of: model.id)?.colour == nil ? .automatic : .hidden, edges: .bottom)
                }
            } header: {
                Text("Left to print · \(left.count)")
            } footer: {
                Text((settings.map { "Times are for one of each, printed by itself with \(PrintSettings.short($0.process)). Parts sliced together take less. " } ?? "")
                    + "Tick parts to slice them together or add them to Up next.")
            }
            .listRowBackground(PrintLANTheme.surface)
        }
    }

    private func toggle(_ id: UUID) {
        if chosenModels.contains(id) { chosenModels.remove(id) } else { chosenModels.insert(id) }
        chosen = []
    }

    private func mates(_ model: SavedModel, _ plan: PlatePlan) -> String {
        guard let plate = plan.plate(of: model.id), plate.colour != nil else { return "" }
        return "Prints together with " + models.filter { $0.id != model.id && plate.parts.contains($0.id) }.map(\.name).joined(separator: ", ")
    }

    @ViewBuilder
    private func menu(_ model: SavedModel) -> some View {
        listButton(model.id, again: model.done)
        Button { ask([model]) } label: { Label("Open in Prepare", systemImage: "cube") }
        if model.done {
            Button { library.markLeft(model: model.id) } label: { Label("Not printed yet", systemImage: "arrow.uturn.backward") }
        } else {
            Button { library.markPrinted(model: model.id) } label: { Label("Mark as printed", systemImage: "checkmark") }
        }
        SwiftUI.Menu {
            ForEach(library.folders) { item in
                Button { library.put(model: model.id, in: item.id) } label: {
                    if model.folder == item.id { Label(item.name, systemImage: "checkmark") } else { Text(item.name) }
                }
            }
            if model.folder != nil { Button("No folder") { library.put(model: model.id, in: nil) } }
            Button { naming = Naming(use: .folderForModels([model.id])) } label: { Label("New folder", systemImage: "folder.badge.plus") }
        } label: { Label("Move to folder", systemImage: "folder") }
        Button { naming = Naming(use: .renameModel(model.id), name: model.name) } label: { Label("Rename", systemImage: "pencil") }
        ShareLink(item: PrintLibrary.file(model)) { Label("Share file", systemImage: "square.and.arrow.up") }
        Button(role: .destructive) { deleting = .models([model]) } label: { Label("Delete", systemImage: "trash") }
    }

    @ViewBuilder
    private func listButton(_ id: UUID, again: Bool) -> some View {
        if library.place(id) != nil {
            Button { library.takeOffList(id) } label: { Label("Take off Up next", systemImage: "text.badge.minus") }
        } else {
            Button { library.addToList([id]) } label: { Label(again ? "Print again" : "Add to Up next", systemImage: again ? "arrow.clockwise" : "text.badge.plus") }
        }
    }

    /// To slice, the plate holds these alone; to prepare, one may add them to others.
    private func ask(_ models: [SavedModel], slice: Bool = false) {
        let wanted = Preparing(models: models, slice: slice)
        if !plateInUse() { prepare(wanted, emptied: false) } else if slice { prepare(wanted, emptied: true) } else { preparing = wanted }
    }

    private func prepare(_ wanted: Preparing, emptied: Bool) {
        chosenModels = []
        library.prepare(wanted.models.map(\.id), adding: !emptied && plateInUse())
        onPrepare(wanted.models.map { PrintLibrary.file($0) }, emptied, wanted.slice)
    }

    // MARK: Sliced, ready to print

    @ViewBuilder
    private var readySection: some View {
        let prints = remaining
        if !prints.isEmpty {
            Section {
                ForEach(prints) { print in
                    PrintRow(print: print, folder: folderName(print.folder), state: state(print), place: library.place(print.id), connection: connection,
                             chosen: chosen.contains(print.id), choosable: library.run == nil, onChoose: { withAnimation(.bouncy) { choose(print.id) } }) { menu(print) }
                }
                .onMove { library.move(from: $0, to: $1, in: folder) }
            } header: {
                HStack {
                    Text("Sliced, ready to print · \(prints.count)")
                    Spacer()
                    Text(PrintLibrary.minutes(prints) > 0 ? PrintTime.text(PrintLibrary.minutes(prints)) : "")
                }
            }
            .listRowBackground(PrintLANTheme.surface)
        }
    }

    private func choose(_ id: UUID) {
        if chosen.contains(id) { chosen.remove(id) } else { chosen.insert(id) }
        chosenModels = []
    }

    private func state(_ print: SavedPrint) -> PrintRowState {
        guard let run = library.run else { return .plain }
        if run.current == print.id { return run.stage == .printing ? .printing : run.stage == .sending ? .sending : .plain }
        if library.next?.id == print.id { return .next }
        return run.pending.contains(print.id) ? .queued : .plain
    }

    private func sendToCard(_ prints: [SavedPrint]) {
        BambuHub.shared.card.send(prints.map { CardSender.Item(file: PrintLibrary.file($0.id), name: $0.name, print: $0.id) })
        chosen = []
    }

    @ViewBuilder
    private func menu(_ print: SavedPrint) -> some View {
        listButton(print.id, again: !print.remaining)
        if library.run == nil {
            Button { starting = [print.id] } label: { Label("Print now", systemImage: "play") }
        }
        Button { sendToCard([print]) } label: { Label("Send to SD card", systemImage: "sdcard") }
        if print.remaining {
            // One line that keeps the menu open, so several taps count up.
            ControlGroup {
                Button { library.setCopies(print.id, to: print.copies - 1) } label: { Label("Fewer", systemImage: "minus") }
                    .disabled(print.copies <= print.copiesDone + 1)
                Button {} label: { Text("\(print.copies)×") }.disabled(true)
                Button { library.setCopies(print.id, to: print.copies + 1) } label: { Label("More", systemImage: "plus") }
            } label: {
                Text("Copies")
            }
            .menuActionDismissBehavior(.disabled)
        }
        SwiftUI.Menu {
            ForEach(library.folders) { item in
                Button { library.put(print.id, in: item.id) } label: {
                    if print.folder == item.id { Label(item.name, systemImage: "checkmark") } else { Text(item.name) }
                }
            }
            if print.folder != nil { Button("No folder") { library.put(print.id, in: nil) } }
            Button { naming = Naming(use: .folderFor(print: print.id)) } label: { Label("New folder", systemImage: "folder.badge.plus") }
        } label: { Label("Move to folder", systemImage: "folder") }
        if library.run?.current != print.id {
            if print.remaining {
                if print.copiesLeft > 1 {
                    Button { library.countCopy(print.id) } label: { Label("Count one copy as printed", systemImage: "plusminus") }
                }
                Button { library.markPrinted(print.id) } label: { Label("Mark as printed", systemImage: "checkmark") }
            }
        }
        Button { naming = Naming(use: .renamePrint(print.id), name: print.name) } label: { Label("Rename", systemImage: "pencil") }
        ShareLink(item: PrintLibrary.file(print.id)) { Label("Share file", systemImage: "square.and.arrow.up") }
        if library.run?.current != print.id {
            Button(role: .destructive) { deleting = .print(print) } label: { Label("Delete", systemImage: "trash") }
        }
    }

    // MARK: Printed

    /// On its own page every print that is done, and the parts marked by hand. In a folder its parts, and prints of anything else.
    @ViewBuilder
    private func printedSection(everything: Bool) -> some View {
        let prints = library.printed.filter { print in
            shown(print.folder) && (everything || !library.models.contains { print.sources?.contains($0.id) == true })
        }
        let covered = Set(prints.flatMap { $0.sources ?? [] })
        let parts = library.models.filter { $0.done && shown($0.folder) && !covered.contains($0.id) }.sorted { ($0.printedAt ?? .distantPast) > ($1.printedAt ?? .distantPast) }
        if !prints.isEmpty || !parts.isEmpty {
            Section {
                ForEach(prints) { print in
                    HStack(spacing: 8) {
                        PrintRow(print: print, folder: folderName(print.folder), state: .plain, place: nil, connection: connection, chosen: false, choosable: false, onChoose: {}) { menu(print) }
                        againButton(print.id, print.name)
                    }
                }
                ForEach(parts) { model in
                    HStack(spacing: 12) {
                        PartImage(model: model, color: color)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(model.name).font(.body.weight(.medium)).lineLimit(2)
                            StateChip(text: "Printed" + ((model.printed ?? 0) > 1 ? " \(model.printed ?? 0)×" : "")
                                + (model.printedAt.map { " · " + $0.formatted(.dateTime.day().month()) } ?? ""), color: .green)
                            if let place = folderName(model.folder) { Text(place).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                        }
                        Spacer(minLength: 0)
                        againButton(model.id, model.name)
                        SwiftUI.Menu { menu(model) } label: {
                            Image(systemName: "ellipsis").foregroundStyle(.secondary).frame(width: 28, height: 44).contentShape(Rectangle())
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("More for \(model.name)")
                    }
                }
            } header: {
                Text("Already printed · \(prints.count + parts.count)")
            } footer: {
                Text("Again adds it to Up next to print once more.")
            }
            .listRowBackground(PrintLANTheme.surface)
        } else if everything {
            hint("Nothing printed yet", "checkmark.circle", "What you print with 3D Pro, or from the SD card after sending it there, shows here by itself once it’s done. For anything else, tap ••• and Mark as printed.")
        }
    }

    private func againButton(_ id: UUID, _ name: String) -> some View {
        Button("Again") {
            withAnimation(.bouncy) { library.addToList([id]) }
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        }
        .font(.subheadline.weight(.semibold))
        .buttonStyle(.borderless)
        .padding(.horizontal, 12)
        .frame(minHeight: 34)
        .background(accent.fill.opacity(0.18), in: Capsule())
        .accessibilityLabel("Print \(name) again")
    }

    private func hint(_ title: String, _ icon: String, _ text: String) -> some View {
        VStack(spacing: 10) {
            Image(systemName: icon).font(.system(size: 40)).foregroundStyle(accent.fill)
            Text(title).font(.title3.weight(.semibold)).foregroundStyle(.white)
            Text(text).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 40)
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
    }

    // MARK: Up next

    private var listedPrints: [SavedPrint] { library.listed.compactMap { if case .print(let print) = $0 { print } else { nil } } }

    /// The first of the list, when it is a part that is still to slice.
    private var leadingModel: SavedModel? { if case .model(let model)? = library.listed.first { model } else { nil } }

    /// The prints at the head of the list, which can run one after another as they are.
    private var leadingPrints: [SavedPrint] {
        var prints: [SavedPrint] = []
        for item in library.listed {
            guard case .print(let print) = item else { break }
            prints.append(print)
        }
        return prints
    }

    /// The first part and those of the list that go on a plate with it.
    private func leadingModels(_ plan: PlatePlan) -> [SavedModel] {
        guard let first = leadingModel else { return [] }
        let plate = plan.plate(of: first.id)
        return models.filter { $0.id == first.id || plate?.sure == true && plate?.parts.contains($0.id) == true }
    }

    @ViewBuilder
    private func listSections(_ plan: PlatePlan) -> some View {
        let items = library.listed
        if items.isEmpty {
            hint("Your list is empty", "list.number", "In any folder, tick parts and tap Up next, or use ••• and Add to Up next. Then drag them into the order you want.")
        } else {
            Section {
                ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                    NextRow(number: index + 1, item: item, folder: folderName(item.folder), facts: facts(item), color: color,
                            printing: library.run?.current == item.id, onRemove: { withAnimation(.bouncy) { library.takeOffList(item.id) } }) {
                        switch item {
                        case .print(let print): menu(print)
                        case .model(let model): menu(model)
                        }
                    } line: {
                        if let plate = plan.plate(of: item.id) { plateLine(plate) }
                    }
                    .deleteDisabled(true)
                }
                .onMove { from, to in withAnimation(.bouncy) { library.moveList(from: from, to: to) } }
            } header: {
                HStack {
                    Text("Up next · \(items.count)")
                    Spacer()
                    let minutes = items.reduce(0) { $0 + minutes($1) }
                    Text(minutes > 0 ? PrintTime.text(minutes) : "").contentTransition(.numericText())
                }
            } footer: {
                Text("Drag the handles to change the order. − takes it off this list only. What is printed leaves the list by itself.")
            }
            .listRowBackground(PrintLANTheme.surface)
            Section {
                if !listedPrints.isEmpty { PlannerRow(library: library, connection: connection, prints: listedPrints) { planning = true }.deleteDisabled(true) }
                Button(role: .destructive) { withAnimation(.bouncy) { library.clearList() } } label: { Label("Clear the list", systemImage: "xmark") }
            }
            .listRowBackground(PrintLANTheme.surface)
        }
    }

    private func minutes(_ item: ListItem) -> Int {
        switch item {
        case .print(let print): print.minutesLeft ?? 0
        case .model(let model): settings.flatMap { model.estimate(with: $0)?.minutes } ?? 0
        }
    }

    private func facts(_ item: ListItem) -> String {
        let time = minutes(item) > 0 ? PrintTime.text(minutes(item)) : nil
        switch item {
        case .print(let print): return [time, print.copiesLeft > 1 ? "\(print.copiesLeft) copies" : nil, "ready"].compactMap { $0 }.joined(separator: " · ")
        case .model: return [time, "to slice"].compactMap { $0 }.joined(separator: " · ")
        }
    }

    // MARK: The bar

    @ViewBuilder
    private func bar(_ plan: PlatePlan) -> some View {
        HStack(spacing: 8) {
            if page == .list {
                nextBar(plan)
            } else if !pickedModels.isEmpty {
                modelBar(plan)
            } else if library.run == nil, !remaining.isEmpty, page != .printed {
                printBar
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
    }

    private func small(_ title: String, _ icon: String, label: String? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) { SmallFace(title: title, icon: icon) }
            .buttonStyle(Bounce())
            .accessibilityLabel(label ?? title)
    }

    @ViewBuilder
    private func nextBar(_ plan: PlatePlan) -> some View {
        let prints = leadingPrints
        let models = leadingModels(plan)
        if !models.isEmpty {
            sliceButton(models)
        } else if !prints.isEmpty, library.run == nil {
            let minutes = PrintLibrary.minutes(prints)
            Button { starting = Set(prints.map(\.id)) } label: {
                Label((prints.count == 1 ? "Print \(prints[0].name)" : "Print the first \(prints.count)") + (minutes > 0 ? " · \(PrintTime.text(minutes))" : ""), systemImage: "play.fill").lineLimit(1)
            }
            .buttonStyle(PrintLANPrimaryButton())
        }
    }

    @ViewBuilder
    private func modelBar(_ plan: PlatePlan) -> some View {
        let models = pickedModels
        SwiftUI.Menu {
            Button { ask(models) } label: { Label("Open in Prepare", systemImage: "cube") }
            Button {
                for model in models { library.markPrinted(model: model.id) }
                chosenModels = []
            } label: { Label("Mark as printed", systemImage: "checkmark") }
            SwiftUI.Menu {
                ForEach(library.folders) { item in
                    Button(item.name) {
                        for model in models { library.put(model: model.id, in: item.id) }
                        chosenModels = []
                    }
                }
                Button { naming = Naming(use: .folderForModels(models.map(\.id))) } label: { Label("New folder", systemImage: "folder.badge.plus") }
            } label: { Label("Move to folder", systemImage: "folder") }
            Button(role: .destructive) { deleting = .models(models) } label: { Label("Delete \(models.count)", systemImage: "trash") }
        } label: {
            SmallFace(title: "More", icon: "ellipsis")
        }
        .accessibilityLabel("More for the selected parts")
        small("Up next", "text.badge.plus", label: "Add to Up next") {
            withAnimation(.bouncy) {
                library.addToList(models.map(\.id))
                chosenModels = []
            }
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        }
        if plan.pickedFit == false {
            VStack(spacing: 2) {
                Label("Too many for one plate", systemImage: "exclamationmark.triangle.fill").font(.subheadline.weight(.semibold)).foregroundStyle(.orange)
                Text("Untick parts with another colour or none").font(.caption2.weight(.semibold)).foregroundStyle(.white.opacity(0.8))
            }
            .lineLimit(1).minimumScaleFactor(0.7)
            .padding(.horizontal, 6)
            .frame(maxWidth: .infinity, minHeight: 50)
            .background(PrintLANTheme.surface, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.orange.opacity(0.6)))
            .accessibilityElement(children: .combine)
        } else {
            sliceButton(models)
        }
    }

    private func sliceButton(_ models: [SavedModel]) -> some View {
        Button { ask(models, slice: true) } label: {
            let title = models.count == 1 ? "Slice \(models[0].name)" : "Slice \(models.count) together"
            let total = settings.map { ModelEstimate.total(models, $0) }
            VStack(spacing: 1) {
                Label(title, systemImage: "square.3.layers.3d").lineLimit(1)
                if let total, total.known == models.count {
                    Text("\(models.count == 1 ? "About" : "Up to") \(PrintTime.text(total.minutes)) · \(ModelEstimate.weight(total.grams))").font(.caption.weight(.semibold)).opacity(0.75)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(title)
        }
        .buttonStyle(PrintLANPrimaryButton())
    }

    @ViewBuilder
    private var printBar: some View {
        let prints = picked.isEmpty ? remaining : picked
        let minutes = PrintLibrary.minutes(prints)
        let what = picked.isEmpty ? (prints.count == 1 ? "Print" : "Print all \(prints.count)") : "Print \(prints.count) selected"
        // For those selected only.
        if !picked.isEmpty {
            small("SD card", "sdcard", label: "Send to SD card") { sendToCard(prints) }
            small("Up next", "text.badge.plus", label: "Add to Up next") {
                withAnimation(.bouncy) {
                    library.addToList(prints.map(\.id))
                    chosen = []
                }
            }
        }
        Button { starting = Set(prints.map(\.id)) } label: {
            Label(minutes > 0 ? "\(what) · \(PrintTime.text(minutes))" : what, systemImage: "play.fill").lineLimit(1).minimumScaleFactor(0.8)
        }
        .buttonStyle(PrintLANPrimaryButton())
    }
}

// MARK: - Pieces

enum PrintRowState: Equatable {
    case plain, next, queued, sending, printing
}

private struct SmallFace: View {
    let title: String
    let icon: String

    var body: some View {
        VStack(spacing: 3) {
            Image(systemName: icon).font(.body.weight(.semibold))
            Text(title).font(.caption2.weight(.semibold)).lineLimit(1)
        }
        .foregroundStyle(.white)
        .frame(width: 60, height: 50)
        .background(PrintLANTheme.surface, in: RoundedRectangle(cornerRadius: 12))
        .contentShape(Rectangle())
    }
}

/// A part that is left to print.
private struct ModelRow<Menu: View, Line: View>: View {
    let model: SavedModel
    let settings: PrintSettings?
    let working: WorkingOut
    let color: Color
    let folder: String?
    let place: Int?
    let sliced: Bool
    let chosen: Bool
    let mates: String
    let onChoose: () -> Void
    let onSlice: () -> Void
    @ViewBuilder let menu: Menu
    @ViewBuilder let line: Line
    @Environment(\.printLANAccent) private var accent

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Button(action: onChoose) {
                    HStack(spacing: 8) {
                        Image(systemName: chosen ? "checkmark.circle.fill" : "circle")
                            .font(.title2)
                            .foregroundStyle(chosen ? accent.fill : Color.secondary)
                            .contentTransition(.symbolEffect(.replace))
                            .frame(width: 30, height: 44)
                        PartImage(model: model, color: color, side: 50)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(Bounce())
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Select \(model.name)")
                .accessibilityHint(mates)
                .accessibilityAddTraits(chosen ? [.isButton, .isSelected] : .isButton)
                VStack(alignment: .leading, spacing: 3) {
                    Text(model.name).font(.body.weight(.medium)).lineLimit(2)
                    ModelFacts(model: model, settings: settings, working: working)
                    if place != nil || sliced || model.again == true {
                        HStack(spacing: 5) {
                            if let place { StateChip(text: "Up next \(place)", color: accent.fill) }
                            if sliced { StateChip(text: "Sliced", color: .green) }
                            if model.again == true { StateChip(text: "Again", color: .secondary) }
                        }
                    }
                    if let folder { Text(folder).font(.caption).foregroundStyle(.tertiary).lineLimit(1) }
                }
                Spacer(minLength: 0)
                Button("Slice", action: onSlice)
                    .font(.subheadline.weight(.semibold))
                    .buttonStyle(.borderless)
                    .padding(.horizontal, 11)
                    .frame(minHeight: 34)
                    .background(accent.fill.opacity(0.18), in: Capsule())
                    .accessibilityLabel("Slice \(model.name)")
                SwiftUI.Menu { menu } label: {
                    Image(systemName: "ellipsis").foregroundStyle(.secondary).frame(width: 30, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("More for \(model.name)")
            }
            line
        }
        .contentShape(Rectangle())
        .contextMenu { menu }
    }
}

/// What a part takes, how far finding that out is, or the file's own facts.
private struct ModelFacts: View {
    let model: SavedModel
    let settings: PrintSettings?
    @ObservedObject var working: WorkingOut

    var body: some View {
        Text(text).font(.footnote).foregroundStyle(.secondary).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
    }

    private var text: String {
        if working.model == model.id { return "Working it out… \(Int(working.done * 100))%" }
        if let settings, model.estimable { return model.estimate(with: settings)?.text ?? "Waiting" }
        return [model.kind, ByteCountFormatter.string(fromByteCount: Int64(model.bytes), countStyle: .file)].joined(separator: " · ")
    }
}

/// A line of Up next.
private struct NextRow<Menu: View, Line: View>: View {
    let number: Int
    let item: ListItem
    let folder: String?
    let facts: String
    let color: Color
    let printing: Bool
    let onRemove: () -> Void
    @ViewBuilder let menu: Menu
    @ViewBuilder let line: Line
    @Environment(\.printLANAccent) private var accent

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 10) {
                Button(action: onRemove) {
                    Image(systemName: "minus.circle.fill").font(.title2).symbolRenderingMode(.palette).foregroundStyle(.white, .red).frame(width: 30, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .disabled(printing)
                .accessibilityLabel("Take \(item.name) off the list")
                switch item {
                case .print(let print): PrintPicture(id: print.id)
                case .model(let model): PartImage(model: model, color: color)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text("\(number). \(item.name)").font(.body.weight(.medium)).lineLimit(2)
                    Text(printing ? "Printing now" : facts).font(.footnote).foregroundStyle(printing ? accent.fill : .secondary).monospacedDigit().lineLimit(1)
                    if let folder { Text(folder).font(.caption).foregroundStyle(.tertiary).lineLimit(1) }
                }
                Spacer(minLength: 0)
                SwiftUI.Menu { menu } label: {
                    Image(systemName: "ellipsis").foregroundStyle(.secondary).frame(width: 30, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("More for \(item.name)")
            }
            line
        }
    }
}

/// How far the printer is, by itself: only this is drawn anew with each report.
private struct PrintingChip: View {
    @ObservedObject var connection: PrinterConnection
    let color: Color

    var body: some View { StateChip(text: connection.status?.progress.map { "Printing \($0)%" } ?? "Printing", color: color) }
}

private struct PrintRow<Menu: View>: View {
    let print: SavedPrint
    let folder: String?
    let state: PrintRowState
    let place: Int?
    let connection: PrinterConnection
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
                    if print.remaining, print.copies > 1 { StateChip(text: "\(print.copiesDone) of \(print.copies)", color: accent.fill) }
                    if state == .printing { PrintingChip(connection: connection, color: accent.fill) }
                    if let mark { StateChip(text: mark.text, color: mark.color) }
                    if let place, state == .plain { StateChip(text: "Up next \(place)", color: accent.fill) }
                    if print.remaining, print.cards != nil { Image(systemName: "sdcard.fill").font(.caption).foregroundStyle(.secondary).accessibilityLabel("On the SD card") }
                    Text(facts).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                }
                if let folder {
                    Label(folder, systemImage: "folder").labelStyle(.titleAndIcon).font(.caption).foregroundStyle(.secondary).lineLimit(1)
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
        case .printing: return nil
        case .sending: return ("Sending", accent.fill)
        case .next: return ("Next", accent.fill)
        case .queued: return ("In queue", .secondary)
        case .plain: break
        }
        let when = print.finished?.formatted(.dateTime.day().month().hour().minute()) ?? ""
        switch print.outcome {
        case .waiting: return print.copies == 1 && print.timesPrinted > print.copiesDone ? ("Printed \(print.timesPrinted - print.copiesDone)× before", .secondary) : nil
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
    @ObservedObject var connection: PrinterConnection
    let run: PrintLibrary.Run
    let onOpenDevice: () -> Void

    private var status: PrinterStatus? { connection.status }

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
            if run.stage != .sending, !(run.stage == .printing && library.queued.count == 0) {
                Button(run.stage == .printing ? "Stop after this one" : "End the queue", role: .destructive) { library.end() }
                    .buttonStyle(.borderless)
                    .frame(maxWidth: .infinity, minHeight: 36)
            }
        }
        .padding(.vertical, 6)
    }

    /// The current print, and which of its copies.
    private var name: String? {
        library.current.map { $0.copies > 1 ? "\($0.name) (\($0.copiesDone + 1) of \($0.copies))" : $0.name }
    }

    private var title: String {
        switch run.stage {
        case .sending: "Sending \(name ?? "")"
        case .printing: name ?? "Printing"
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
        var queued = library.queued
        // The next one is named above it.
        if run.stage == .clearPlate, let next = library.next {
            queued.count -= 1
            queued.minutes -= next.minutes ?? 0
        }
        guard queued.count > 0 else { return nil }
        return "\(queued.count) more in the queue" + (queued.minutes > 0 ? " · \(PrintTime.text(queued.minutes))" : "")
    }
}

/// How many are in the list of what comes next, for the tab's badge.
public struct RemainingPrints: DynamicProperty {
    @ObservedObject private var library = BambuHub.shared.library
    public init() {}
    public var count: Int { library.listed.count }
}

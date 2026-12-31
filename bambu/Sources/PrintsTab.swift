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
    /// The folder shown; nil for every print.
    @State private var folder: UUID?
    @State private var naming: FolderNaming?
    @State private var folderName = ""
    @State private var planning = false
    @State private var preparing: Preparing?
    @State private var chosenModels: Set<UUID> = []
    @State private var deletingModel: SavedModel?
    @State private var deletingFolder: PrintFolder?
    /// The model being sliced to find out its time, and how far that is.
    @State private var working: (id: UUID, done: Double)?
    @Environment(\.scenePhase) private var scenePhase
    private let onOpenDevice: () -> Void
    private let settings: PrintSettings?
    private let setup: PlateSetup?
    private let onChangeSetup: () -> Void
    private let bed: PlateBed?
    private let size: (URL) async -> [Double]?
    private let fits: ([URL]) async -> Bool?
    private let estimate: (URL, @escaping @Sendable (Double) -> Void) async -> EstimateResult
    private let plateInUse: () -> Bool
    private let onPrepare: ([URL], Bool, Bool) -> Void
    private let onOpenArchive: ([URL]) -> Void

    /// - settings: the print settings now chosen; nil before there are any.
    /// - setup: the filament and print order selected; onChangeSetup leads to where they are changed.
    /// - bed: the printer's plate.
    /// - size: width, depth and height of a file of the app; nil when it cannot be read.
    /// - fits: whether the slicer arranges files of the app on one plate; nil when it did not find out.
    /// - estimate: slices a file of the app by itself with them, telling how far it is.
    /// - plateInUse: whether models stand on the plate.
    /// - onPrepare: puts files of the app on the plate, with the first flag on an emptied one, and
    ///   with the second slices it at once.
    /// - onOpenArchive: shows what is in a ZIP archive.
    public init(onOpenDevice: @escaping () -> Void, settings: PrintSettings? = nil,
                setup: PlateSetup? = nil, onChangeSetup: @escaping () -> Void = {},
                bed: PlateBed? = nil, size: @escaping (URL) async -> [Double]? = { _ in nil }, fits: @escaping ([URL]) async -> Bool? = { _ in nil },
                estimate: @escaping (URL, @escaping @Sendable (Double) -> Void) async -> EstimateResult = { _, _ in .cancelled },
                plateInUse: @escaping () -> Bool = { false },
                onPrepare: @escaping ([URL], Bool, Bool) -> Void = { _, _, _ in }, onOpenArchive: @escaping ([URL]) -> Void = { _ in }) {
        self.onOpenDevice = onOpenDevice
        self.settings = settings
        self.setup = setup
        self.onChangeSetup = onChangeSetup
        self.bed = bed
        self.size = size
        self.fits = fits
        self.estimate = estimate
        self.plateInUse = plateInUse
        self.onPrepare = onPrepare
        self.onOpenArchive = onOpenArchive
    }

    /// What a name typed in is for.
    private enum FolderNaming { case new(print: UUID?), newFor(model: UUID), rename(UUID), renameModel(UUID) }

    /// Models on their way to a plate that has others on it.
    private struct Preparing {
        let models: [SavedModel]
        let slice: Bool
    }

    private var pickedModels: [SavedModel] { models.filter { chosenModels.contains($0.id) } }
    private var models: [SavedModel] { library.models.filter { folder == nil || $0.folder == folder } }
    private var nothing: Bool { library.prints.isEmpty && library.folders.isEmpty && library.models.isEmpty }

    private var remaining: [SavedPrint] { library.remaining.filter { folder == nil || $0.folder == folder } }
    private var printed: [SavedPrint] { library.printed.filter { folder == nil || $0.folder == folder } }
    private var picked: [SavedPrint] { remaining.filter { chosen.contains($0.id) } }

    // In pieces, which the compiler checks one by one.
    public var body: some View {
        asksPrints(asksModels(page(plan)))
        .sheet(isPresented: $planning) {
            PrintPlanner(library: library, connection: connection, prints: remaining) { chosen = $0 }
                .environment(\.printLANAccent, accent)
                .tint(accent.tint)
        }
        // Its own view: two alerts on one view would hide each other.
        .background {
            Color.clear.alert(namingTitle, isPresented: Binding(
                get: { naming != nil }, set: { if !$0 { naming = nil } }
            ), presenting: naming) { naming in
                TextField("Name", text: $folderName)
                Button("Cancel", role: .cancel) {}
                Button("Save") { name(naming) }
            }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
            guard case .success(let files) = result else { return }
            Task { await take(files) }
        }
        .background {
            Color.clear.alert("PrintDeck", isPresented: Binding(get: { library.problem != nil }, set: { if !$0 { library.problem = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(library.problem ?? "")
            }
        }
    }

    private func page(_ plan: PlatePlan) -> some View {
        NavigationStack {
            List {
                if let run = library.run {
                    Section { RunCard(library: library, run: run, status: connection.status, onOpenDevice: onOpenDevice) }
                        .listRowBackground(PrintLANTheme.surface)
                }
                if !nothing {
                    folderChips
                    folderSection(plan)
                }
                remainingSection
                if !models.isEmpty { modelSection(plan) }
                if !printed.isEmpty { printedSection }
            }
            .printDeckPage()
            .overlay { if nothing { empty } }
            .safeAreaInset(edge: .bottom) {
                if !pickedModels.isEmpty { sliceBar(plan) } else if library.run == nil, !remaining.isEmpty { startBar }
            }
            .printDeckTabRoom()
            .navigationTitle("Prints")
            .toolbarTitleDisplayMode(.inlineLarge)
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button { importing = true } label: { Image(systemName: "plus") }
                        .accessibilityLabel("Add files")
                }
            }
        }
        .environment(\.printLANAccent, accent)
        .tint(accent.tint)
        // One model at a time, only while the tab shows: leaving it stops the slice, and the engine is free.
        .task(id: Job(work: nextWork(plan), settings: settings, bed: bed, active: scenePhase == .active)) { await work(nextWork(plan)) }
        .onAppear {
            if let opening = library.opening { folder = opening }
            library.opening = nil
        }
    }

    private func asksModels(_ page: some View) -> some View {
        page
        .confirmationDialog("The plate in Prepare isn’t empty", isPresented: Binding(
            get: { preparing != nil }, set: { if !$0 { preparing = nil } }
        ), titleVisibility: .visible, presenting: preparing) { wanted in
            Button("Empty it first") { prepare(wanted, emptied: true) }
            Button("Add to what’s there") { prepare(wanted, emptied: false) }
        } message: { _ in
            Text("Emptying can be undone in Prepare.")
        }
        .confirmationDialog("Delete \(deletingModel?.name ?? "this model")?", isPresented: Binding(
            get: { deletingModel != nil }, set: { if !$0 { deletingModel = nil } }
        ), titleVisibility: .visible, presenting: deletingModel) { model in
            Button("Delete", role: .destructive) { library.delete(model: model.id) }
        }
        .confirmationDialog("Delete \(deletingFolder?.name ?? "this folder")?", isPresented: Binding(
            get: { deletingFolder != nil }, set: { if !$0 { deletingFolder = nil } }
        ), titleVisibility: .visible, presenting: deletingFolder) { item in
            Button("Delete the folder and everything in it", role: .destructive) { delete(item, all: true) }
            Button("Delete the folder, keep what’s in it") { delete(item, all: false) }
        }
    }

    private func asksPrints(_ page: some View) -> some View {
        page
        .confirmationDialog("Is the plate empty?", isPresented: Binding(
            get: { starting != nil }, set: { if !$0 { starting = nil } }
        ), titleVisibility: .visible, presenting: starting) { ids in
            Button(ids.count == 1 ? "Yes, print it" : "Yes, start the first of \(ids.count)") {
                library.begin(ids)
                chosen = []
            }
        } message: { ids in
            Text(library.prints.filter { ids.contains($0.id) }.map(\.copiesLeft).reduce(0, +) == 1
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

    /// The parts still to print, and the ones picked, over plates: one of each.
    private var plan: PlatePlan {
        guard let bed else { return PlatePlan() }
        let parts = models.compactMap { model -> PlatePart? in
            guard model.sliced == 0 || chosenModels.contains(model.id), let size = model.size, size.count == 3,
                  size[2] <= bed.height || bed.height <= 0,
                  size[0] <= bed.width && size[1] <= bed.depth || bed.turns && size[1] <= bed.width && size[0] <= bed.depth else { return nil }
            return PlatePart(id: model.id, width: size[0], depth: size[1])
        }
        return PlatePlan(parts, picked: chosenModels, bed: bed, answers: library.answers.context == context ? library.answers : FitAnswers())
    }

    /// What the slicer's answers hold for.
    private var context: Int {
        var hasher = Hasher()
        hasher.combine(settings)
        hasher.combine(bed)
        return hasher.finalize()
    }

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
                            Button { chosenModels = chosen ? [] : all } label: {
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
                            .buttonStyle(.plain)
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

    /// The size of each part, which are for the colours, then what fits together, then the slow slices for the times.
    private enum Work: Hashable { case size(UUID), fit(Set<UUID>), estimate(UUID) }

    private struct Job: Hashable {
        let work: Work?
        let settings: PrintSettings?
        let bed: PlateBed?
        let active: Bool
    }

    private func nextWork(_ plan: PlatePlan) -> Work? {
        if let model = models.first(where: { $0.estimable && $0.size == nil }) { return .size(model.id) }
        if let question = plan.question { return .fit(question) }
        return models.first { $0.estimable && $0.estimate?.settings != settings }.map { .estimate($0.id) }
    }

    /// Does one thing; what it finds makes another one the next.
    private func work(_ work: Work?) async {
        guard scenePhase == .active, let settings, let work else { return }
        switch work {
        case .size(let id):
            guard let model = library.models.first(where: { $0.id == id }) else { return }
            let found = await size(PrintLibrary.file(model))
            if !Task.isCancelled { library.measured(id, found ?? []) }
        case .fit(let ids):
            let context = context
            // In the list's order, as they are put on the plate to slice.
            let answer = await fits(library.models.filter { ids.contains($0.id) }.map { PrintLibrary.file($0) })
            if !Task.isCancelled { library.fitting(ids, answer, context: context) }
        case .estimate(let id):
            guard let model = library.models.first(where: { $0.id == id }) else { return }
            working = (id, 0)
            let result = await estimate(PrintLibrary.file(model)) { done in
                Task { @MainActor in
                    if working?.id == id { working = (id, done) }
                }
            }
            if working?.id == id { working = nil }
            if !Task.isCancelled { library.estimated(id, result, with: settings) }
        }
    }

    private func mates(_ model: SavedModel, _ plate: PlatePlan.Plate?) -> String {
        guard let plate, plate.colour != nil else { return "" }
        return "Prints together with " + models.filter { $0.id != model.id && plate.parts.contains($0.id) }.map(\.name).joined(separator: ", ")
    }

    /// What it takes, how far finding that out is, or the file's own facts.
    private func facts(_ model: SavedModel) -> String {
        if let working, working.id == model.id { return "Working it out… \(Int(working.done * 100))%" }
        if let settings, model.estimable {
            return model.estimate.flatMap { $0.settings == settings ? $0.text : nil } ?? "Waiting"
        }
        return [model.kind, ByteCountFormatter.string(fromByteCount: Int64(model.bytes), countStyle: .file)].joined(separator: " · ")
    }

    @ViewBuilder
    private func totalRow(_ settings: PrintSettings) -> some View {
        let shown = models.filter(\.estimable)
        let total = ModelEstimate.total(shown, settings)
        HStack(spacing: 12) {
            Image(systemName: "scalemass").frame(width: 28).foregroundStyle(accent.fill)
            VStack(alignment: .leading, spacing: 2) {
                Text(total.known == 0 ? "Working out time and filament…"
                    : "\(total.known == shown.count ? "All \(shown.count) parts" : "\(total.known) of \(shown.count) parts"): \(PrintTime.text(total.minutes))")
                    .foregroundStyle(.white)
                Text((total.known > 0 ? "\(ModelEstimate.weight(total.grams)) · \(ModelEstimate.length(total.meters)) of " : "With ")
                    + PrintSettings.short(settings.filament))
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Button { library.forgetEstimates(shown.map(\.id)) } label: {
                Image(systemName: "arrow.clockwise").foregroundStyle(.secondary).frame(width: 32, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .disabled(working != nil)
            .accessibilityLabel("Work it out again")
        }
        .accessibilityElement(children: .contain)
        .listRowBackground(PrintLANTheme.surface)
    }

    // MARK: To slice

    private func modelSection(_ plan: PlatePlan) -> some View {
        Section {
            ForEach(models) { model in
                let chosen = chosenModels.contains(model.id)
                let plate = plan.plate(of: model.id)
                VStack(spacing: 8) { HStack(spacing: 10) {
                    Button { if chosen { chosenModels.remove(model.id) } else { chosenModels.insert(model.id) } } label: {
                        Image(systemName: chosen ? "checkmark.circle.fill" : "circle")
                            .font(.title2)
                            .foregroundStyle(chosen ? accent.fill : Color.secondary)
                            .frame(width: 32, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Select \(model.name)")
                    .accessibilityHint(mates(model, plate))
                    .accessibilityAddTraits(chosen ? .isSelected : [])
                    VStack(alignment: .leading, spacing: 4) {
                        Text(model.name).font(.body.weight(.medium)).lineLimit(2)
                        HStack(spacing: 6) {
                            if model.sliced > 0 { StateChip(text: "Sliced", color: .green) }
                            Text(facts(model)).font(.footnote).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
                        }
                        if folder == nil, let place = library.folders.first(where: { $0.id == model.folder })?.name {
                            Text(place).font(.caption).foregroundStyle(.tertiary).lineLimit(1)
                        }
                    }
                    Spacer(minLength: 0)
                    Button("Slice") { ask([model], slice: true) }
                        .font(.subheadline.weight(.semibold))
                        .buttonStyle(.borderless)
                        .padding(.horizontal, 12)
                        .frame(minHeight: 34)
                        .background(accent.fill.opacity(0.18), in: Capsule())
                        .accessibilityLabel("Slice \(model.name)")
                    SwiftUI.Menu { menu(model) } label: {
                        Image(systemName: "ellipsis").foregroundStyle(.secondary).frame(width: 28, height: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("More for \(model.name)")
                }
                    if let plate { plateLine(plate) }
                }
                .listRowSeparator(plate?.colour == nil ? .automatic : .hidden, edges: .bottom)
                .contextMenu { menu(model) }
                .swipeActions { Button("Delete", role: .destructive) { deletingModel = model } }
            }
        } header: {
            Text("Models · \(models.count)")
        } footer: {
            Text((settings.map { "Times are for one of each, printed by itself with \(PrintSettings.short($0.process)). Parts sliced together take less. " } ?? "")
                + "Slice opens Preview, where you send it to the printer or save it. To change settings first, tap ••• and Open in Prepare.")
        }
        .listRowBackground(PrintLANTheme.surface)
    }

    @ViewBuilder
    private func menu(_ model: SavedModel) -> some View {
        Button { ask([model]) } label: { Label("Open in Prepare", systemImage: "cube") }
        SwiftUI.Menu {
            ForEach(library.folders) { item in
                Button { library.put(model: model.id, in: item.id) } label: {
                    if model.folder == item.id { Label(item.name, systemImage: "checkmark") } else { Text(item.name) }
                }
            }
            if model.folder != nil { Button("No folder") { library.put(model: model.id, in: nil) } }
            Button { ask(.newFor(model: model.id)) } label: { Label("New folder", systemImage: "folder.badge.plus") }
        } label: { Label("Folder", systemImage: "folder") }
        Button { ask(.renameModel(model.id), model.name) } label: { Label("Rename", systemImage: "pencil") }
        ShareLink(item: PrintLibrary.file(model)) { Label("Share file", systemImage: "square.and.arrow.up") }
        Button(role: .destructive) { deletingModel = model } label: { Label("Delete", systemImage: "trash") }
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

    private func sliceBar(_ plan: PlatePlan) -> some View {
        let models = pickedModels
        let tooMany = plan.pickedFit == false
        return HStack(spacing: 10) {
            Button { ask(models) } label: { Image(systemName: "cube").font(.title3.weight(.semibold)).frame(width: 50, height: 50) }
                .buttonStyle(.plain)
                .background(PrintLANTheme.surface, in: RoundedRectangle(cornerRadius: 12))
                .accessibilityLabel("Open in Prepare")
            if tooMany {
                VStack(spacing: 2) {
                    Label("Too many for one plate", systemImage: "exclamationmark.triangle.fill").font(.headline).foregroundStyle(.orange)
                    Text("Untick parts with another colour or none").font(.caption.weight(.semibold)).foregroundStyle(.white.opacity(0.8))
                }
                .frame(maxWidth: .infinity, minHeight: 50)
                .background(PrintLANTheme.surface, in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.orange.opacity(0.6)))
                .accessibilityElement(children: .combine)
            } else {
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
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 8)
    }

    // MARK: Folders

    private var namingTitle: String {
        switch naming {
        case .rename: "Rename folder"
        case .renameModel: "Rename"
        default: "New folder"
        }
    }

    private func delete(_ item: PrintFolder, all: Bool) {
        if folder == item.id { folder = nil }
        if all { library.deleteProject(item.id) } else { library.deleteFolder(item.id) }
    }

    private func name(_ naming: FolderNaming) {
        switch naming {
        case .rename(let id): library.renameFolder(id, to: folderName)
        case .renameModel(let id): library.rename(model: id, to: folderName)
        case .newFor(let model): if let id = library.addFolder(folderName) { library.put(model: model, in: id) }
        case .new(let print):
            guard let id = library.addFolder(folderName) else { return }
            if let print { library.put(print, in: id) } else { folder = id }
        }
    }

    private func ask(_ next: FolderNaming, _ name: String = "") {
        folderName = name
        naming = next
    }

    private var folderChips: some View {
        Section {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    FolderChip(title: "All", shown: folder == nil) { folder = nil }
                    ForEach(library.folders) { item in
                        let progress = library.progress(of: item.id)
                        FolderChip(title: item.name, detail: progress.total > 0 ? "\(progress.done)/\(progress.total)" : nil, shown: folder == item.id) {
                            folder = item.id
                        }
                        .contextMenu { folderMenu(item) }
                    }
                    FolderChip(title: "Folder", icon: "plus", shown: false) { ask(.new(print: nil)) }
                }
                .padding(.vertical, 2)
            }
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
        }
        .listSectionSpacing(12)
    }

    @ViewBuilder
    private func folderSection(_ plan: PlatePlan) -> some View {
        if folder != nil || !remaining.isEmpty || !models.isEmpty { folderCard(plan) }
    }

    private func folderCard(_ plan: PlatePlan) -> some View {
        Section {
            if let folder, let item = library.folders.first(where: { $0.id == folder }) {
                let progress = library.progress(of: folder)
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(progress.total == 0 ? "Nothing in \(item.name) yet" : "\(progress.done) of \(progress.total) printed").font(.headline)
                        if progress.total > 0 { ProgressView(value: Double(progress.done), total: Double(progress.total)) }
                    }
                    SwiftUI.Menu { folderMenu(item) } label: {
                        Image(systemName: "ellipsis").foregroundStyle(.secondary).frame(width: 32, height: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("More for \(item.name)")
                }
                .listRowBackground(PrintLANTheme.surface)
            }
            if let settings, models.contains(where: \.estimable) { totalRow(settings) }
            platesRow(plan)
            if let setup, !models.isEmpty {
                PlateSetupRow(setup, onChange: onChangeSetup).listRowBackground(PrintLANTheme.surface)
            }
            let unsliced = models.filter { $0.sliced == 0 }
            if folder != nil, unsliced.count > 1 {
                Button { ask(unsliced) } label: { Label("Open all \(unsliced.count) in Prepare", systemImage: "cube") }
                    .listRowBackground(PrintLANTheme.surface)
            }
            if !remaining.isEmpty {
                PlannerRow(library: library, status: connection.status, prints: remaining) { planning = true }
                    .listRowBackground(PrintLANTheme.surface)
            }
        }
    }

    @ViewBuilder
    private func folderMenu(_ item: PrintFolder) -> some View {
        Button { ask(.rename(item.id), item.name) } label: { Label("Rename folder", systemImage: "pencil") }
        Button(role: .destructive) { deletingFolder = item } label: { Label("Delete folder", systemImage: "trash") }
    }

    // MARK: To print

    private var remainingSection: some View {
        let prints = remaining
        return Section {
            ForEach(prints) { print in
                PrintRow(print: print, folder: folderName(of: print), state: state(print), chosen: chosen.contains(print.id), choosable: library.run == nil,
                         onChoose: { choose(print.id) }) { menu(print) }
                    .swipeActions {
                        if library.run?.current != print.id { Button("Delete", role: .destructive) { deleting = print } }
                    }
            }
            .onMove { library.move(from: $0, to: $1, in: folder) }
        } header: {
            if !prints.isEmpty {
                HStack {
                    Text("To print · \(prints.count)")
                    Spacer()
                    let grams = prints.reduce(0) { $0 + ($1.grams ?? 0) * Double($1.copiesLeft) }
                    Text([PrintLibrary.minutes(prints) > 0 ? PrintTime.text(PrintLibrary.minutes(prints)) : nil,
                          grams > 0 ? ModelEstimate.weight(grams) : nil].compactMap { $0 }.joined(separator: " · "))
                }
            }
        } footer: {
            if prints.count > 1 { Text("Hold and drag to change the order. Tap the circles to print only some.") }
        }
        .listRowBackground(PrintLANTheme.surface)
    }

    /// Where every print shows, its folder's name too.
    private func folderName(of print: SavedPrint) -> String? {
        folder == nil ? library.folders.first { $0.id == print.folder }?.name : nil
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
            ForEach(printed) { print in
                HStack(spacing: 8) {
                    PrintRow(print: print, folder: folderName(of: print), state: .plain, chosen: false, choosable: false, onChoose: {}) { menu(print) }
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
            Text("Printed · \(printed.count)")
        } footer: {
            Text("Again puts it back at the end of the list to print.")
        }
        .listRowBackground(PrintLANTheme.surface)
    }

    private func sendToCard(_ prints: [SavedPrint]) {
        BambuHub.shared.card.send(prints.map { CardSender.Item(file: PrintLibrary.file($0.id), name: $0.name, retained: nil) })
        chosen = []
    }

    @ViewBuilder
    private func menu(_ print: SavedPrint) -> some View {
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
            Button { ask(.new(print: print.id)) } label: { Label("New folder", systemImage: "folder.badge.plus") }
        } label: { Label("Folder", systemImage: "folder") }
        if library.run?.current != print.id {
            if print.remaining {
                if print.copiesLeft > 1 {
                    Button { library.countCopy(print.id) } label: { Label("Count one copy as printed", systemImage: "plusminus") }
                }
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
        let prints = picked.isEmpty ? remaining : picked
        let minutes = PrintLibrary.minutes(prints)
        let what = picked.isEmpty ? (prints.count == 1 ? "Print" : "Print all \(prints.count)") : "Print \(prints.count) selected"
        return HStack(spacing: 10) {
            // Without a print, for those selected.
            if !picked.isEmpty {
                Button { sendToCard(prints) } label: { Image(systemName: "sdcard").font(.title3.weight(.semibold)).frame(width: 50, height: 50) }
                    .buttonStyle(.plain)
                    .background(PrintLANTheme.surface, in: RoundedRectangle(cornerRadius: 12))
                    .accessibilityLabel("Send to SD card")
            }
            Button { starting = Set(prints.map(\.id)) } label: {
                Label(minutes > 0 ? "\(what) · \(PrintTime.text(minutes))" : what, systemImage: "play.fill")
            }
            .buttonStyle(PrintLANPrimaryButton())
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 8)
    }
}

// MARK: - Pieces

enum PrintRowState: Equatable {
    case plain, next, queued, sending
    case printing(Int?)
}

private struct FolderChip: View {
    let title: String
    var detail: String?
    var icon: String?
    let shown: Bool
    let onTap: () -> Void
    @Environment(\.printLANAccent) private var accent

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 6) {
                if let icon { Image(systemName: icon).font(.footnote.weight(.semibold)) }
                Text(title).lineLimit(1)
                if let detail { Text(detail).monospacedDigit().opacity(0.7) }
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(shown ? accent.onFill : .white)
            .padding(.horizontal, 14)
            .frame(minHeight: 38)
            .background(shown ? accent.fill : PrintLANTheme.surface, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(shown ? .isSelected : [])
    }
}

private struct PrintRow<Menu: View>: View {
    let print: SavedPrint
    let folder: String?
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
                    if print.remaining, print.copies > 1 { StateChip(text: "\(print.copiesDone) of \(print.copies)", color: accent.fill) }
                    if let mark { StateChip(text: mark.text, color: mark.color) }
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
        case .printing(let progress): return (progress.map { "Printing \($0)%" } ?? "Printing", accent.fill)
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

/// How many prints are left, for the tab's badge.
public struct RemainingPrints: DynamicProperty {
    @ObservedObject private var library = BambuHub.shared.library
    public init() {}
    public var count: Int { library.remaining.count }
}

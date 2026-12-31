// Port of :app ui/OrcinusApp.kt of the Android version: the app shell's view
// model and the app's root, the workspace with the pages over it. The
// workspace itself is in Workspace.swift.

import BambuPrint
import CoreConcurrency
import CoreDesignSystem
import CoreModel
import CoreUI
import Domain
import FeatureAbout
import FeatureObjectTable
import FeaturePreferences
import FeatureSettings
import FeatureSetup
import FeatureSidebar
import SwiftUI

/// App-wide state behind the tab bar: engine start, the slice action, and results that open Preview.
@MainActor
@Observable
final class AppShellViewModel {
    private let sliceAction: SliceActionUseCase
    private let setSliceMode: SetSliceModeUseCase
    private let answerPlateQuestion: AnswerPlateQuestionUseCase
    private let dismissPlateNotice: DismissPlateNoticeUseCase
    private let addModelToPlate: AddModelToPlateUseCase
    private let projectLifecycle: ProjectLifecycleUseCase
    private let presetNames: @MainActor (PresetKind, String) async -> PresetNameOutcome
    private let stepMeshPrompt: StepMeshPrompt
    private let autoSlice: AutoSliceUseCase
    private let projectBackup: ProjectBackupUseCase
    private let openFilesUseCase: OpenFilesUseCase
    private let reloadFromDisk: ReloadFromDiskUseCase
    /// TextureImportDialog's controls and answer.
    let texturePrompt: TextureImportPrompt
    /// PrimitiveSizeDialog's question and answer.
    let primitiveSizePrompt: PrimitiveSizePrompt
    private let profileUpdates: ProfileUpdatesUseCase
    /// The IDEX/IQEX parallel mode warning before the slice button slices, and its answer.
    let imexSliceWarnings: ImexSliceWarnings?
    /// The folder of an OBJ file's MTL files and textures, which its load waits for.
    private let objCompanions: ObjCompanionsPrompt?
    /// The Edit menu's "Delete all", which Undo takes back.
    private let emptyPlate: @MainActor () -> Void
    /// Arranges the objects of every plate, or those of the current one.
    private let arrangePlate: @MainActor (Bool) -> Void
    @ObservationIgnored private let viewModelScope = AppScope()

    /// The plate, which the shell waits on (the profiles, before the files handed over load).
    @ObservationIgnored let plateFlow: StateFlow<PlateState>

    /// iOS: what the shell reads of the plate, Kotlin's `plate` collected by
    /// the screen, so the workspace draws again only when that changes rather
    /// than with every change of the plate's state.
    private(set) var plate: ShellPlate

    /// The Preferences' "Default page" once it is read; null before.
    private(set) var defaultPage: String?

    /// FileArchiveDialog over an archive whose files wait to be picked; null while none does.
    private(set) var archivePreview: ArchivePreview?

    /// PrimitiveSizeDialog's question; null while none waits.
    private(set) var primitiveSize: PrimitiveSizeQuestion?

    /// The parallel mode warning a slice waits on; null while none does.
    private(set) var imexWarning: ImexSliceWarning?

    init(
        observePlate: ObservePlateUseCase,
        startEngine: StartEngineUseCase,
        sliceAction: SliceActionUseCase,
        setSliceMode: SetSliceModeUseCase,
        answerPlateQuestion: AnswerPlateQuestionUseCase,
        dismissPlateNotice: DismissPlateNoticeUseCase,
        addModelToPlate: AddModelToPlateUseCase,
        projectLifecycle: ProjectLifecycleUseCase,
        presetNames: @escaping @MainActor (PresetKind, String) async -> PresetNameOutcome,
        stepMeshPrompt: StepMeshPrompt,
        autoSlice: AutoSliceUseCase,
        projectBackup: ProjectBackupUseCase,
        defaultPage: AsyncStream<String?>,
        openFiles: OpenFilesUseCase,
        emptyPlate: @escaping @MainActor () -> Void = {},
        arrangePlate: @escaping @MainActor (Bool) -> Void = { _ in },
        reloadFromDisk: ReloadFromDiskUseCase,
        texturePrompt: TextureImportPrompt,
        primitiveSizePrompt: PrimitiveSizePrompt,
        profileUpdates: ProfileUpdatesUseCase,
        imexSliceWarnings: ImexSliceWarnings? = nil,
        objCompanions: ObjCompanionsPrompt? = nil
    ) {
        self.sliceAction = sliceAction
        self.setSliceMode = setSliceMode
        self.answerPlateQuestion = answerPlateQuestion
        self.dismissPlateNotice = dismissPlateNotice
        self.addModelToPlate = addModelToPlate
        self.projectLifecycle = projectLifecycle
        self.presetNames = presetNames
        self.stepMeshPrompt = stepMeshPrompt
        self.autoSlice = autoSlice
        self.projectBackup = projectBackup
        self.openFilesUseCase = openFiles
        self.emptyPlate = emptyPlate
        self.arrangePlate = arrangePlate
        self.reloadFromDisk = reloadFromDisk
        self.texturePrompt = texturePrompt
        self.primitiveSizePrompt = primitiveSizePrompt
        self.profileUpdates = profileUpdates
        self.imexSliceWarnings = imexSliceWarnings
        self.objCompanions = objCompanions
        plateFlow = observePlate()
        plate = ShellPlate(plateFlow.value)
        archivePreview = openFiles.preview.value

        viewModelScope.launch { await startEngine() }
        viewModelScope.launch { @MainActor [weak self, plateFlow] in
            for await next in plateFlow.changes(of: { ShellPlate($0) }) { self?.plate = next }
        }
        viewModelScope.launch { @MainActor [weak self, preview = openFiles.preview] in
            for await next in preview.values() { self?.archivePreview = next }
        }
        viewModelScope.launch { @MainActor [weak self, opened = addModelToPlate.opened] in
            for await next in opened.values() {
                guard let next else { continue }
                self?.opened = next
                // The next print is not one of the saved models'.
                BambuHub.shared.onPlate([])
            }
        }
        viewModelScope.launch { @MainActor [weak self, question = primitiveSizePrompt.question] in
            for await next in question.values() { self?.primitiveSize = next }
        }
        if let question = imexSliceWarnings?.question {
            viewModelScope.launch { @MainActor [weak self] in
                for await next in question.values() { self?.imexWarning = next }
            }
        }
        viewModelScope.launch { @MainActor [weak self] in
            for await next in defaultPage { self?.defaultPage = next }
        }
    }

    deinit { viewModelScope.cancelAll() }

    /// The slice button: the plate or all plates, as its drop-down chose.
    func slice() { sliceAction() }

    func chooseSliceMode(_ mode: SliceMode) { setSliceMode(mode) }

    /// OrcaSlicer's message boxes while it changes the plate: a load or the object menu.
    func answer(_ yes: Bool, _ checked: Bool) { answerPlateQuestion(yes, checked) }

    /// The question's third button.
    func cancelQuestion() { answerPlateQuestion.cancel() }

    /// OK of the message box, with its "Don't show again" when it has one.
    func dismissNotice(_ checked: Bool) { dismissPlateNotice(checked: checked) }

    /// ProjectDropDialog's choice for the 3MF file that waits; null cancels.
    func openProjectAs(_ load: ModelLoad?) { addModelToPlate.openAs(load) }

    /// The Cancel of the load's progress dialog.
    func cancelLoad() { addModelToPlate.cancelLoad() }

    /// The files another app handed over: Plater::load_files() of them.
    func openFiles(_ documents: [ExternalDocumentReference]) { openFilesUseCase.open(documents) }

    /// FileArchiveDialog's Open with the files picked, or Cancel with null.
    func answerArchive(_ picked: [ArchiveEntry]?) {
        // What is opened of a project just saved is sliced under its names.
        if let picked { BambuHub.shared.onPlate(picked.compactMap { savedEntries[$0] }) }
        if picked != nil { opened = nil }
        savedEntries = [:]
        if let picked { arrangeOpened(picked) }
        openFilesUseCase.answer(picked)
    }

    // MARK: PrintDeck's Prints

    /// Files opened that can be saved to Prints; null once they are, or were turned down.
    private(set) var opened: OpenedModels?
    /// The files of the archive in the preview that were saved, with their models.
    @ObservationIgnored private var savedEntries: [ArchiveEntry: UUID] = [:]

    func dismissOpened() { opened = nil }

    /// The opened files to Prints. Tells what went wrong, or nil.
    func saveOpened() async -> String? {
        guard let files = opened?.files else { return nil }
        switch await BambuHub.shared.saveModels(files.map { (URL(filePath: $0.path.value), $0.name) }) {
        case .success(let ids):
            BambuHub.shared.onPlate(ids)
            return nil
        case .failure(let error): return error.localizedDescription
        }
    }

    /// The archive's files to Prints as a project.
    func saveArchive(_ entries: [ArchiveEntry]) async -> (saved: Bool, text: String) {
        guard let name = archivePreview?.name else { return (false, "The archive is no longer open.") }
        guard case .success(let unzipped) = await openFilesUseCase.unzip(entries), unzipped.files.count == entries.count else {
            return (false, "The archive could not be unzipped.")
        }
        let files = zip(unzipped.files, entries).map { file, entry in
            (url: URL(filePath: file.value), name: entry.path.components(separatedBy: "/").last ?? entry.path)
        }
        switch await BambuHub.shared.saveProject(files, archive: name, paths: entries.map(\.path)) {
        case .success(let project):
            savedEntries = Dictionary(zip(entries, project.ids)) { first, _ in first }
            return (true, "Saved in Prints as “\(project.name)”")
        case .failure(let error): return (false, error.localizedDescription)
        }
    }

    var plateInUse: Bool { !plateFlow.value.objects.isEmpty }

    /// Why saved models were not sliced; null while there is nothing to tell.
    var sliceProblem: String?

    /// Puts files of the app's own on the plate, as those of an archive, and then slices it by request.
    func prepareSaved(_ files: [URL], emptied: Bool, slice: (() -> Void)?) {
        opened = nil
        guard !plateFlow.value.busy else {
            sliceProblem = "The plate is busy. Try again in a moment."
            return
        }
        if emptied { emptyPlate() }
        let before = plateFlow.value.objects.count
        let project: (URL) -> Bool = { $0.pathExtension.lowercased() == "3mf" }
        func paths(_ files: [URL]) -> [ModelPath] { files.map { ModelPath($0.path(percentEncoded: false)) } }
        addModelToPlate.loadUnzipped(paths(files.filter(project)), paths(files.filter { !project($0) }))
        // A project of its own keeps the places it was saved with.
        let arranges = !files.contains(where: project) && (files.count > 1 || before > 0)
        Task { @MainActor [weak self] in
            guard await self?.settled(beyond: before, started: true) == true else { return }
            if arranges { await self?.arrange(everyPlate: slice == nil) }
            guard let self, let slice else { return }
            let state = plateFlow.value
            guard state.objects.allSatisfy({ object in object.instances.allSatisfy { state.plateOf($0) == state.currentPlate } }) else {
                sliceProblem = "These parts don’t all fit on one plate. Choose fewer and slice them in turns."
                return
            }
            // The shell's own view of the plate follows a moment later.
            for _ in 0..<20 where !plate.sliceEnabled { try? await Task.sleep(for: .milliseconds(100)) }
            if plate.sliceEnabled { slice() }
        }
    }

    /// The parts of an archive each lie where they were drawn, often one in another: apart, then.
    private func arrangeOpened(_ entries: [ArchiveEntry]) {
        guard entries.count > 1, !entries.contains(where: { $0.path.lowercased().hasSuffix(".3mf") }) else { return }
        let before = plateFlow.value.objects.count
        Task { @MainActor [weak self] in
            if await self?.settled(beyond: before, started: false) == true { await self?.arrange(everyPlate: true) }
        }
    }

    /// Waits for a load to end with its questions; false when it brought nothing.
    private func settled(beyond count: Int, started: Bool) async -> Bool {
        for _ in 0..<900 {
            try? await Task.sleep(for: .milliseconds(200))
            let state = plateFlow.value
            if state.busy || state.plateQuestion != nil || state.projectDrop != nil { continue }
            if state.objects.count > count, !state.objects.contains(where: \.placing) { return true }
            if started, state.objects.count <= count { return false }
        }
        return false
    }

    private func arrange(everyPlate: Bool) async {
        arrangePlate(everyPlate)
        for _ in 0..<600 {
            try? await Task.sleep(for: .milliseconds(200))
            if !plateFlow.value.busy, !plateFlow.value.objects.contains(where: \.placing) { return }
        }
    }

    /// The questions of New Project and Open Project (Plater::close_with_confirm and the presets' check).
    func answerSaveChanges(_ save: Bool?, _ remember: Bool) { projectLifecycle.answerSaveChanges(save, remember: remember) }

    /// MainFrame::preview_only_hint()'s Yes: Plater::new_project().
    func newProject() { projectLifecycle.newProject() }

    func saveProjectTo(_ document: ExternalDocumentReference?) { projectLifecycle.saveTo(document) }

    func saveAsName(_ untitled: String) -> String { projectLifecycle.saveAsName(untitled) }

    func answerPresetChanges(_ answer: PresetChangesAnswer?, _ remember: Bool) { projectLifecycle.answerPresetChanges(answer, remember: remember) }

    /// "Previously unsaved items have been detected. Do you want to restore them?"
    func answerRestore(_ yes: Bool) { projectBackup.answerRestore(yes) }

    func checkPresetName(_ kind: PresetKind, _ name: String) async -> PresetNameOutcome { await presetNames(kind, name) }

    /// StepMeshDialog's answer, null for Cancel, and its count of triangles.
    func answerStepMesh(_ choice: StepMeshChoice?) { stepMeshPrompt.answer(choice) }

    func stepTriangleCount(_ linear: Double, _ angle: Double) async -> Int64 { await stepMeshPrompt.triangleCount(linear, angle) }

    /// "Reload from disk": the file the user picked for one the app can no longer read; null for Cancel.
    func reloadPick(_ document: ExternalDocumentReference?) { reloadFromDisk.pick(document) }

    /// The folder the user picked for an OBJ file's MTL files and textures; null loads it without them.
    func answerObjFolder(_ folder: ExternalDocumentReference?) { objCompanions?.answer(folder) }

    /// "Do you want to replace it?" of "Reload from disk".
    func reloadReplace(_ yes: Bool) { reloadFromDisk.replace(yes) }

    /// MsgUpdateConfig's OK, which installs the configuration packages, or Cancel.
    func answerProfileUpdates(_ install: Bool) { profileUpdates.answer(install: install) }

    /// Whether the workspace shows Preview, which "Auto slice after changes" asks.
    func showingPreview(_ shown: Bool) { autoSlice.setPreviewShown(shown) }
}

/// iOS: the parts of PlateState the app shell reads, which it follows as one
/// value, so that only their changes draw the workspace again.
struct ShellPlate: Equatable, Sendable {
    /// GUI_App::config_wizard_startup(): no printer is set up.
    var setupRequired: Bool?
    var loadProgress: LoadProgress?
    /// The notices the 3D view shows as notifications are no message boxes.
    var notice: SettingsDialog?
    var question: SettingsDialog?
    var projectDrop: ModelPath?
    var projectPrompt: ProjectPrompt?
    var reloadPrompt: ReloadPrompt?
    var stepMesh: StepMeshQuestion?
    var textureImport: TextureImportDialogState?
    var objFolder: ObjFolderQuestion?
    var profileUpdates: ProfileUpdatesNotice?
    var slicingJob: SliceJobId?
    var resultJob: SliceJobId?
    var slicingAll: Bool
    var previewOnly: PreviewOnly?
    var projectResets: Int
    var hasProfiles: Bool
    var sliceMode: SliceMode
    var sliceEnabled: Bool
    /// PresetBundle::is_bbl_vendor(): the Device tab is the Bambu Lab printer's. So it is until a printer is set up.
    var bambuPrinter: Bool
    /// PrintDeck: what an estimate of a model depends on.
    var printSettings: PrintSettings?
    /// PrintDeck: the plate the saved models are shared out over.
    var bed: PlateBed?
    /// PrintDeck: the filaments and the print order selected.
    var setup: PlateSetup?

    init(_ plate: PlateState) {
        printSettings = plate.profiles.map { profiles in
            PrintSettings(
                printer: profiles.printer.value, process: profiles.process.value,
                filament: profiles.filament.value, plate: plate.presets?.bedType ?? ""
            )
        }
        // The plate's own order goes before the process's.
        let byObject = plate.plateSettings.plateSettingsChoice().printSequence.map { $0 == "by object" } ?? (plate.presets?.sequentialPrint == true)
        setup = plate.profiles.map { profiles in
            let colors = plate.presets?.filamentColors ?? []
            return PlateSetup(filaments: profiles.allFilaments.enumerated().map { index, filament in
                PlateSetup.Filament(name: filament.value, color: colors.indices.contains(index) ? colors[index] : "")
            }, byObject: byObject)
        }
        let area = plate.plate?.geometry.printableArea ?? []
        if let left = area.map(\.x).min(), let right = area.map(\.x).max(), let front = area.map(\.y).min(), let back = area.map(\.y).max() {
            let arrange = plate.currentArrangeSettings
            bed = PlateBed(width: Double(right - left), depth: Double(back - front), height: plate.plate?.geometry.printableHeight ?? 0,
                           gap: arrange.distance > 0 ? Double(arrange.distance) : byObject ? 40 : 5, turns: arrange.enableRotation, byObject: byObject)
        }
        bambuPrinter = plate.presets?.plateBedTypeSelectable ?? true
        setupRequired = plate.presets?.setupRequired
        loadProgress = plate.loadProgress
        notice = plate.plateNotices.first { $0.notificationLevel == nil }
        question = plate.plateQuestion?.question
        projectDrop = plate.projectDrop
        projectPrompt = plate.projectPrompt
        reloadPrompt = plate.reloadPrompt
        stepMesh = plate.stepMesh
        textureImport = plate.textureImport
        objFolder = plate.objFolder
        profileUpdates = plate.profileUpdates
        slicingJob = plate.slicing?.jobId
        resultJob = plate.result?.jobId
        slicingAll = plate.slicingAll
        previewOnly = plate.previewOnly
        projectResets = plate.projectResets
        hasProfiles = plate.profiles != nil
        sliceMode = plate.sliceMode
        sliceEnabled = plate.sliceEnabled
    }
}

/// A page opened over the whole window on top of the workspace: the keys of
/// the Android version's root back stack above WorkspaceNavKey, which is the
/// navigation stack's root here.
enum AppPage: Hashable {
    case setup(SetupNavKey)
    case presetSettings(PresetSettingsNavKey)
    /// The About page, the licence pages it opens, the Troubleshoot Center and the Network Test.
    case about(AboutEntryKey)
    case preferences
    /// ObjectTableNavKey.of(item): the Parameter Table, on the row of the item or on none.
    case objectTable(ObjectTableNavKey)
}

/// The app: the workspace at the root of a navigation stack, and pages pushed
/// over the whole window on top of it. The workspace stays alive under them,
/// so its 3D view keeps its OpenGL context and scene, as the Android version's
/// PageOverlaySceneStrategy keeps the workspace composed under a page. The
/// pages have the system's navigation bar in the colours of OrcaSlicer's tab
/// bar, which OrcaPageTopBar draws on Android, and its back gesture.
struct OrcinusApp: View {
    let container: AppContainer
    let onSliceRequested: () -> Void
    /// The files another app handed over that wait to load.
    let openedDocuments: [ExternalDocumentReference]
    let onDocumentsTaken: () -> Void
    @State private var shell: AppShellViewModel
    @State private var backStack: [AppPage] = []
    @State private var showsPages = false
    @Environment(\.keyboardShortcuts) private var shortcuts
    // The Setup Wizard's "Create" (user_guide_create_printer): CreatePrinterPresetDialog
    // of the sidebar opens once the wizard has closed.
    @State private var createPrinterPending = false

    init(
        container: AppContainer,
        onSliceRequested: @escaping () -> Void = {},
        openedDocuments: [ExternalDocumentReference] = [],
        onDocumentsTaken: @escaping () -> Void = {}
    ) {
        self.container = container
        self.onSliceRequested = onSliceRequested
        self.openedDocuments = openedDocuments
        self.onDocumentsTaken = onDocumentsTaken
        _shell = State(initialValue: AppShellViewModel(
            observePlate: container.observePlate,
            startEngine: container.startEngine,
            sliceAction: container.sliceAction,
            setSliceMode: container.setSliceMode,
            answerPlateQuestion: container.answerPlateQuestion,
            dismissPlateNotice: container.dismissPlateNotice,
            addModelToPlate: container.addModelToPlate,
            projectLifecycle: container.projectLifecycle,
            presetNames: { [container] kind, name in await container.checkPresetName(kind: kind, name: name) },
            stepMeshPrompt: container.stepMeshPrompt,
            autoSlice: container.autoSlice,
            projectBackup: container.projectBackup,
            defaultPage: container.defaultPage,
            openFiles: container.openFiles,
            emptyPlate: { [container] in container.emptyPlate() },
            arrangePlate: { [container] in container.arrange(everyPlate: $0) },
            reloadFromDisk: container.reloadFromDisk,
            texturePrompt: container.texturePrompt,
            primitiveSizePrompt: container.primitiveSizePrompt,
            profileUpdates: container.profileUpdates,
            imexSliceWarnings: container.imexSliceWarnings,
            objCompanions: container.objCompanions
        ))
    }

    var body: some View {
        // A page over the workspace keeps its keys, as the desktop app's dialogs do.
        let covered = !backStack.isEmpty
        // SideEffect { shortcuts?.covered = covered }
        let _ = (shortcuts?.covered = covered)
        // PrintDeck: the pages' stack lies over the workspace rather than around it. The tabs have
        // stacks of their own (Settings, Prints, Device), and within this one they lost their bars
        // and ended the app as soon as a page was pushed (AnyNavigationPath's comparisonTypeMismatch).
        ZStack {
            Workspace(
                container: container,
                shell: shell,
                onSliceRequested: onSliceRequested,
                openedDocuments: openedDocuments,
                onDocumentsTaken: onDocumentsTaken,
                onOpenWizard: { page in
                    let start: SetupStart = switch page {
                    case .printers: .printers
                    case .filaments: .filaments
                    case .guide: .guide
                    }
                    backStack.append(.setup(SetupNavKey(start: start)))
                },
                onOpenSettings: { kind in backStack.append(.presetSettings(PresetSettingsNavKey(kind: kind))) },
                // The search of the process panel opens the page of the
                // setting it found (Tab::activate_option).
                onOpenSetting: { option in
                    backStack.append(.presetSettings(PresetSettingsNavKey(kind: option.kind, option: option.id, page: option.page.first?.msgid)))
                },
                onOpenAbout: { backStack.append(.about(AboutEntryKey(AboutNavKey()))) },
                onOpenPreferences: { backStack.append(.preferences) },
                onOpenTroubleshoot: { backStack.append(.about(AboutEntryKey(TroubleshootNavKey()))) },
                onOpenObjectTable: { item in backStack.append(.objectTable(ObjectTableNavKey.of(item))) },
                onOpenNetworkTest: { backStack.append(.about(AboutEntryKey(NetworkTestNavKey()))) },
                createPrinterPending: createPrinterPending,
                onCreatePrinterTaken: { createPrinterPending = false }
            )
            .accessibilityHidden(covered)
            // Only there while it has a page, and until the last one has slid away.
            Group {
                if covered || showsPages {
                    NavigationStack(path: $backStack) {
                        Color.clear
                            .containerBackground(.clear, for: .navigation)
                            .toolbar(.hidden, for: .navigationBar)
                            .navigationDestination(for: AppPage.self) { page in
                                destination(page)
                            }
                    }
                    .allowsHitTesting(covered)
                    .accessibilityHidden(!covered)
                    .transition(.asymmetric(insertion: .move(edge: .trailing), removal: .identity))
                }
            }
            .animation(.snappy(duration: 0.3), value: covered)
        }
        .onChange(of: covered, initial: true) {
            guard !covered else { return showsPages = true }
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(500))
                if backStack.isEmpty { showsPages = false }
            }
        }
        // GUI_App::config_wizard_startup(): the Setup Wizard opens while no printer is set up.
        .onChange(of: shell.plate.setupRequired, initial: true) {
            if shell.plate.setupRequired == true, !backStack.contains(where: \.isSetup) {
                backStack.append(.setup(SetupNavKey(start: .firstRun)))
            }
        }
    }

    /// A page closes itself only while it is on top: it stays on screen, and
    /// takes taps, through its exit animation, and a second tap on its back
    /// button closed the page under it, or emptied the back stack (Android:
    /// Crashlytics 895174dd; here removeLast() on an empty stack ends the
    /// app). The workspace, the stack's root, never closes. Android's entries
    /// hand their key to onBack; here each destination has its page already.
    private func closePage(_ page: AppPage) {
        if backStack.last == page { backStack.removeLast() }
    }

    @ViewBuilder
    private func destination(_ page: AppPage) -> some View {
        switch page {
        case .setup(let key):
            SetupEntry(
                key: key,
                createViewModel: { [container] start in container.setupWizardViewModel(start: start) },
                onClose: { backStack.removeAll(where: \.isSetup) },
                onCreatePrinter: { createPrinterPending = true },
                covered: !(backStack.last?.isSetup ?? false),
                // Plater::priv::on_modify_filament(): the filament tab opens over
                // the wizard on the preset, in just-edit mode.
                onEditFilamentPreset: { filament, preset in
                    backStack.append(.presetSettings(PresetSettingsNavKey(kind: .filament, editingFilament: filament, editedPreset: preset)))
                }
            )
        case .presetSettings(let key):
            presetSettingsEntry(
                key,
                createViewModel: { [container] kind in container.presetSettingsViewModel(kind: kind) },
                onBack: { closePage(page) },
                // A setting the search found on another tab opens that tab in
                // its place, as the desktop app's search jumps between tabs.
                onOpenTab: { option in
                    _ = backStack.popLast()
                    backStack.append(.presetSettings(PresetSettingsNavKey(kind: option.kind, option: option.id, page: option.page.first?.msgid)))
                }
            )
        case .preferences:
            preferencesEntry(
                createViewModel: { [container] in container.preferencesViewModel() },
                onBack: { closePage(page) },
                onOpenNetworkTest: { backStack.append(.about(AboutEntryKey(NetworkTestNavKey()))) }
            )
        case .about(let key):
            aboutEntries(
                key,
                appInfo: container.appInfo,
                viewModels: container,
                logo: { AppLogo() },
                onNavigate: { backStack.append(.about($0)) },
                onBack: { closePage(page) }
            )
        case .objectTable(let key):
            objectTableEntry(
                key,
                createViewModel: { [container] in container.objectTableViewModel() },
                onBack: { closePage(page) }
            )
        }
    }
}

private extension AppPage {
    var isSetup: Bool {
        if case .setup = self { true } else { false }
    }
}

/// The launcher icon, drawn from its layers (the Android version's
/// ic_launcher_foreground over launcher_background, branding/icon.svg): an
/// orca's dorsal fin printed layer by layer on a build plate. A launcher shows
/// the middle 72 of the 108 units of the layers, as the 88 points here do.
private struct AppLogo: View {
    var body: some View {
        Canvas { context, size in
            let scale = size.width / 72
            context.scaleBy(x: scale, y: scale)
            context.translateBy(x: -18, y: -18)
            context.fill(Path(CGRect(x: 0, y: 0, width: 108, height: 108)), with: .color(Color(red: 0x1F / 255, green: 0x24 / 255, blue: 0x27 / 255)))
            var fin = Path()
            fin.move(to: CGPoint(x: 30, y: 72))
            fin.addCurve(to: CGPoint(x: 70, y: 26), control1: CGPoint(x: 42, y: 62), control2: CGPoint(x: 52, y: 44))
            fin.addCurve(to: CGPoint(x: 76, y: 72), control1: CGPoint(x: 64, y: 44), control2: CGPoint(x: 64, y: 60))
            fin.closeSubpath()
            var layers = Path()
            for top in stride(from: 18, through: 66, by: 8) {
                layers.addRect(CGRect(x: 0, y: CGFloat(top), width: 108, height: 6))
            }
            context.drawLayer { layer in
                layer.clip(to: layers)
                layer.fill(fin, with: .color(.white))
            }
            context.fill(
                Path(roundedRect: CGRect(x: 28, y: 75, width: 52, height: 4), cornerRadius: 2),
                with: .color(Color(red: 0x26 / 255, green: 0xA6 / 255, blue: 0x9A / 255))
            )
        }
        .frame(width: 88, height: 88)
        .clipShape(RoundedRectangle(cornerRadius: 20))
        .accessibilityHidden(true)
    }
}

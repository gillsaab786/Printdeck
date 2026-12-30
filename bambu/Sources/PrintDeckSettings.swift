import SwiftUI
import UIKit
import UserNotifications

/// The Settings tab: printers, staying open in the background, notifications, looks, and the backup.
public struct PrintDeckSettings: View {
    private let onOpenSlicerPreferences: () -> Void
    private let onOpenPrinterSetup: () -> Void
    private let onOpenProject: () -> Void
    private let onOpenAbout: () -> Void

    @ObservedObject private var hub = BambuHub.shared
    @ObservedObject private var connection = BambuHub.shared.connection
    @AppStorage(PrintLANAccent.key) private var accent: PrintLANAccent = .cyanogen
    @AppStorage("printLANLiveActivity") private var liveActivity = true
    @AppStorage("printLANPrintAlerts") private var alerts = true
    @AppStorage("printLANPrintDefaults") private var printDefaults = PrinterStartOptions()
    @AppStorage("printerAutoConnect") private var autoConnect = true
    @AppStorage("printerSerial") private var serial = ""
    @AppStorage(SavedPrinter.key) private var savedPrinters = Data()

    @State private var editing: PrinterEntry?
    @State private var removing: SavedPrinter?
    @State private var alertsDenied = false
    @State private var document: PrinterBackupDocument?
    @State private var exporting = false
    @State private var importing = false
    @State private var found: PrinterBackup?
    @State private var notice: String?
    @State private var showDemo = false
    @State private var showLicences = false
    @State private var page: Page?

    public init(onOpenSlicerPreferences: @escaping () -> Void, onOpenPrinterSetup: @escaping () -> Void,
                onOpenProject: @escaping () -> Void, onOpenAbout: @escaping () -> Void) {
        self.onOpenSlicerPreferences = onOpenSlicerPreferences
        self.onOpenPrinterSetup = onOpenPrinterSetup
        self.onOpenProject = onOpenProject
        self.onOpenAbout = onOpenAbout
    }

    private var printers: [SavedPrinter] {
        (try? JSONDecoder().decode([SavedPrinter].self, from: savedPrinters)) ?? []
    }

    /// The app's own pages lie on a navigation stack around the tabs, which takes a page pushed
    /// here for one of its own: it then lies over every tab, and the next page of the app ends the
    /// app. So these pages are drawn in place.
    enum Page: String, CaseIterable {
        case alerts = "Alerts & background"
        case defaults = "Print defaults"
        case appearance = "Appearance"
        case backup = "Backup & data"
        case slicer = "Slicer"
        case about = "About"

        var about: String {
            switch self {
            case .alerts: "Dynamic Island, notifications, widget"
            case .defaults: "Levelling, calibration, timelapse"
            case .appearance: "Colour, glass"
            case .backup: "Save or restore printers, settings and presets"
            case .slicer: "Preferences, printers and filaments, project"
            case .about: "Version, licences, demo"
            }
        }
    }

    public var body: some View {
        ZStack {
            if let page {
                subpage(page).transition(.move(edge: .trailing))
            } else {
                root.transition(.move(edge: .leading))
            }
        }
        .animation(.snappy(duration: 0.28), value: page)
        .onChange(of: accent, initial: true) { _, chosen in
            UserDefaults.standard.set(chosen.hex, forKey: PrintLANAccent.hexKey)
        }
        .environment(\.printLANAccent, accent)
        .tint(accent.tint)
        .sheet(isPresented: $showLicences) {
            NavigationStack {
                PrinterLicences()
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { showLicences = false } } }
            }
            .tint(accent.tint)
        }
        .sheet(item: $editing) { entry in
            PrinterEditor(entry: entry) { saved in
                hub.save(saved)
                editing = nil
            }
            .tint(accent.tint)
        }
        .confirmationDialog("Remove \(removing?.name ?? "this printer")?", isPresented: Binding(
            get: { removing != nil }, set: { if !$0 { removing = nil } }
        ), titleVisibility: .visible, presenting: removing) { printer in
            Button("Remove", role: .destructive) { hub.remove(printer) }
        } message: { _ in
            Text("Its IP address and access code are deleted from the app.")
        }
        .fileExporter(isPresented: $exporting, document: document, contentType: .json, defaultFilename: "PrintDeck-backup") { result in
            document = nil
            if case .failure(let error) = result { notice = error.localizedDescription }
            if case .success = result { notice = "Backup saved. Keep it private: it holds your printer’s access code." }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
            do { found = try PrinterBackup.read(result.get()) } catch { notice = error.localizedDescription }
        }
        .alert("Restore this backup?", isPresented: Binding(
            get: { found != nil }, set: { if !$0 { found = nil } }
        ), presenting: found) { backup in
            Button("Cancel", role: .cancel) {}
            Button("Restore") { restore(backup) }
        } message: { backup in
            Text("From \(backup.created.formatted(date: .abbreviated, time: .shortened)), with \(backup.printers.count) printer(s) and \(backup.presetCount) preset(s) of your own. It replaces your current settings.")
        }
        // Its own view: two alerts on one view would hide each other.
        .background {
            Color.clear.alert("PrintDeck", isPresented: Binding(
                get: { notice != nil }, set: { if !$0 { notice = nil } }
            )) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(notice ?? "")
            }
        }
        .fullScreenCover(isPresented: $showDemo) { PrinterDemoView() }
    }

    private var root: some View {
        NavigationStack {
            Form {
                printerSection
                Section {
                    PrintKeepAliveSwitch(keepAlive: hub.keepAlive)
                }
                .listRowBackground(PrintLANTheme.surface)
                Section { ForEach(Page.allCases, id: \.self) { row($0) } }
                    .listRowBackground(PrintLANTheme.surface)
            }
            .printDeckPage()
            .navigationTitle("Settings")
            .toolbarTitleDisplayMode(.inlineLarge)
        }
    }

    private func subpage(_ page: Page) -> some View {
        NavigationStack {
            Form { contents(page).listRowBackground(PrintLANTheme.surface) }
                .printDeckPage()
                .navigationTitle(page.rawValue)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button { self.page = nil } label: { Image(systemName: "chevron.left").fontWeight(.semibold) }
                            .accessibilityLabel("Back")
                    }
                }
        }
        // The swipe from the edge that goes back everywhere else.
        .simultaneousGesture(DragGesture(minimumDistance: 25).onEnded { drag in
            if drag.startLocation.x < 28, drag.translation.width > 70 { self.page = nil }
        })
    }

    @ViewBuilder
    private func contents(_ page: Page) -> some View {
        switch page {
        case .alerts:
            notificationSection
            Section {
                LabeledContent("Widget", value: PrintShare.way)
            } header: {
                Text("Home Screen")
            } footer: {
                Text("Hold your Home Screen, tap Edit, then Add Widget, and look for PrintDeck. It shows the time left and the next print.")
            }
            Section {
                PrintKeepAliveOptions(keepAlive: hub.keepAlive)
            } header: {
                Text("Background")
            } footer: {
                Text("Keeps progress, pauses and the finish time up to date while you use other apps. It runs only during a print. The time left counts down either way.")
            }
        case .defaults:
            Section {
                PrintStartOptionsFields(options: $printDefaults)
            } footer: {
                Text("Used for every new print. You can still change them for a single one on the Device tab.")
            }
        case .appearance:
            Section("Colour") {
                ForEach(PrintLANAccent.allCases) { choice in
                    Button { accent = choice } label: { AccentRow(choice: choice, chosen: accent == choice) }
                        .buttonStyle(.plain)
                }
            }
            Section {
                PrintGlassSlider()
            } footer: {
                Text("For the tab bar and the Live Activity.")
            }
        case .backup:
            backupSection
        case .slicer:
            Section {
                link("Slicer preferences", onOpenSlicerPreferences)
                link("Printers and filaments to slice for", onOpenPrinterSetup)
                link("Project details", onOpenProject)
            }
        case .about:
            Section {
                LabeledContent("Version", value: Self.version)
                link("About the slicer", onOpenAbout)
                link("Licences") { showLicences = true }
                Button("Printer demo") { showDemo = true }
            }
        }
    }

    // MARK: Printers

    private var printerSection: some View {
        Section {
            ForEach(printers) { printer in
                let chosen = printer.id == serial.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
                HStack(spacing: 12) {
                    Button { hub.use(printer) } label: {
                        HStack(spacing: 12) {
                            Image(systemName: chosen ? "checkmark.circle.fill" : "circle")
                                .font(.title3)
                                .foregroundStyle(chosen ? accent.tint : Color.secondary)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(printer.name).foregroundStyle(.primary)
                                Text(chosen ? state : printer.host).font(.footnote).foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 0)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(connection.uploadingJobID != nil)
                    Button { editing = PrinterEntry(printer) } label: {
                        Image(systemName: "pencil").frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Edit \(printer.name)")
                }
                .swipeActions {
                    Button("Remove", role: .destructive) { removing = printer }
                }
            }
            Button { editing = PrinterEntry() } label: { Label("Add a printer", systemImage: "plus") }
            if !printers.isEmpty { Toggle("Connect when the app opens", isOn: $autoConnect) }
        } header: {
            Text("Printers")
        }
        .listRowBackground(PrintLANTheme.surface)
    }

    private var state: String {
        switch connection.phase {
        case .connected: "Connected · \(connection.endpoint?.host ?? "")"
        case .connecting: "Connecting…"
        case .reconnecting: "Reconnecting…"
        default: "Not connected. Tap to connect."
        }
    }

    // MARK: Notifications

    private var notificationSection: some View {
        Section {
            if PrintUpdates.supportsLiveActivities {
                Toggle("Dynamic Island and Lock Screen", isOn: $liveActivity)
                if liveActivity { PrintActivityOptions(updates: hub.updates) }
            }
            Toggle("Print finished, paused or failed", isOn: Binding(get: { alerts }, set: { wanted in
                guard wanted else {
                    alerts = false
                    alertsDenied = false
                    return
                }
                Task {
                    let granted = (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) == true
                    alerts = granted
                    alertsDenied = !granted
                }
            }))
            if alertsDenied, let url = URL(string: UIApplication.openSettingsURLString) {
                Link("Allow notifications in iPhone Settings", destination: url)
            }
        } header: {
            Text("Notifications")
        }
    }

    // MARK: Backup

    private var backupSection: some View {
        Section {
            Button {
                do {
                    document = PrinterBackupDocument(data: try PrinterBackup.current(slicer: true).encoded())
                    exporting = true
                } catch {
                    notice = error.localizedDescription
                }
            } label: {
                Label("Save a backup", systemImage: "square.and.arrow.up")
            }
            Button { importing = true } label: { Label("Restore a backup", systemImage: "square.and.arrow.down") }
                .disabled(connection.uploadingJobID != nil)
        } header: {
            Text("Backup and restore")
        } footer: {
            Text("Holds your printers with their access codes, all settings here, and your slicer presets. Save it to iCloud Drive to keep it outside this iPhone.")
        }
    }

    private func restore(_ backup: PrinterBackup) {
        hub.restore(backup)
        notice = backup.slicer.isEmpty
            ? "Your printers and settings are back."
            : "Your printers and settings are back. Close PrintDeck and open it again to load your slicer presets too."
    }

    // MARK: Pieces

    /// A row with what its page holds under its name, as Now Feed+'s settings have.
    private func row(_ page: Page) -> some View {
        Button { self.page = page } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(page.rawValue).foregroundStyle(.white)
                    Text(page.about).font(.footnote).foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .contentShape(Rectangle())
        }
    }

    private func link(_ title: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(title).foregroundStyle(.white)
                Spacer()
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .contentShape(Rectangle())
        }
    }

    private static var version: String {
        let info = Bundle.main.infoDictionary ?? [:]
        return "\(info["CFBundleShortVersionString"] as? String ?? "?") (\(info["CFBundleVersion"] as? String ?? "?"))"
    }
}

private struct AccentRow: View {
    let choice: PrintLANAccent
    let chosen: Bool

    var body: some View {
        HStack(spacing: 12) {
            Circle().fill(choice.fill).frame(width: 22, height: 22).accessibilityHidden(true)
            Text(choice.name)
            Spacer()
            if chosen { Image(systemName: "checkmark").fontWeight(.semibold).foregroundStyle(choice.fill) }
        }
        .contentShape(Rectangle())
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }
}

/// A printer as one types it in.
struct PrinterEntry: Identifiable {
    let id = UUID()
    var replaces: String?
    var model = "Bambu Lab A1"
    var host = ""
    var serial = ""
    var code = ""

    init() {}

    init(_ printer: SavedPrinter) {
        replaces = printer.id
        model = printer.model
        host = printer.host
        serial = printer.serial
        code = PrinterCodeStore.read(serial: printer.serial)
    }
}

private struct PrinterEditor: View {
    @State var entry: PrinterEntry
    let onSave: (PrinterEntry) -> Void
    @Environment(\.dismiss) private var dismiss

    private var complete: Bool {
        [entry.model, entry.host, entry.serial, entry.code].allSatisfy { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Model", selection: $entry.model) {
                        ForEach(Set(PrinterView.printerModels + [entry.model]).sorted(), id: \.self) { Text($0).tag($0) }
                    }
                    field("IP address", "192.168.1.50", $entry.host).keyboardType(.numbersAndPunctuation)
                    field("Serial number", "15 characters", $entry.serial).textInputAutocapitalization(.characters)
                    field("Access code", "From the printer", $entry.code)
                } footer: {
                    Text("On the printer, turn on LAN Only and Developer Mode. The IP address and access code are in the same menu; the serial number is under Settings › Device.")
                }
            }
            .navigationTitle(entry.replaces == nil ? "Add a printer" : "Edit printer")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { onSave(entry) }.disabled(!complete) }
            }
        }
    }

    private func field(_ title: String, _ prompt: String, _ text: Binding<String>) -> some View {
        LabeledContent(title) {
            TextField(title, text: text, prompt: Text(prompt))
                .multilineTextAlignment(.trailing)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
        }
    }
}

private struct PrinterLicences: View {
    var body: some View {
        List {
            NavigationLink("Notices") { MadakeLegalText(title: "Notices", filename: "Notices.txt") }
            NavigationLink("GNU AGPL v3") { MadakeLegalText(title: "GNU AGPL v3", filename: "AGPL-3.0.txt") }
            let notices = Bundle.main.urls(forResourcesWithExtension: "txt", subdirectory: "Bambu/Legal/Notices") ?? []
            ForEach(notices.sorted { $0.lastPathComponent < $1.lastPathComponent }, id: \.self) { url in
                let name = url.deletingPathExtension().lastPathComponent
                NavigationLink(name) {
                    MadakeLegalText(title: name, filename: url.lastPathComponent, folder: "Bambu/Legal/Notices")
                }
            }
            if let text = Bundle.main.object(forInfoDictionaryKey: "OrcinusSourceURL") as? String, let url = URL(string: text) {
                Link("Source code", destination: url)
            }
        }
        .navigationTitle("Licences")
        .navigationBarTitleDisplayMode(.inline)
    }
}

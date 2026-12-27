import SwiftUI

/// The Device tab of a Bambu Lab printer: connection, camera, temperatures, AMS, and the plate to print.
public struct BambuPrinterTab: View {
    @ObservedObject private var hub = BambuHub.shared

    public init() {}

    public var body: some View {
        BambuPrinterScreen(hub: hub, connection: hub.connection)
    }
}

private struct BambuPrinterScreen: View {
    @ObservedObject var hub: BambuHub
    @ObservedObject var connection: PrinterConnection
    @AppStorage("printLANAccent") private var accent: PrintLANAccent = .cyanogen
    @AppStorage("printLANPrintDefaults") private var printDefaults = PrinterStartOptions()
    @State private var showingNotice = false

    var body: some View {
        PrinterView(
            job: $hub.job, connection: connection, printOptions: $hub.options, printDefaults: $printDefaults,
            assignments: $hub.assignments, useAMS: $hub.useAMS,
            waitingToUpload: hub.job.map { $0.id == hub.queuedJobID } ?? false
        )
        .environment(\.printLANAccent, accent)
        .tint(accent.tint)
        .overlay {
            if hub.readingFile {
                ProgressView("Preparing the print…")
                    .padding(20)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
            }
        }
        .alert("This plate can’t be printed", isPresented: Binding(
            get: { hub.problem != nil }, set: { if !$0 { hub.problem = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(hub.problem ?? "")
        }
        .onChange(of: hub.canUpload) { _, ready in
            if ready { hub.uploadIfReady() }
        }
        .onChange(of: connection.nextPrinterNotice, initial: true) { _, notice in
            showingNotice = notice != nil
        }
        .sheet(isPresented: $showingNotice) {
            PrinterNoticeSheet(connection: connection, deviceType: String((connection.selectedPrinterSerial ?? "").prefix(3)))
                .presentationDetents([.medium, .large])
                .interactiveDismissDisabled()
        }
    }
}

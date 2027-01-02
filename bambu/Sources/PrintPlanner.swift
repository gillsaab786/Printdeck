import SwiftUI

/// Settings of the finish times, kept as minutes of the day.
private struct PlannerTimes: DynamicProperty {
    @AppStorage(PrintPlan.gapKey) var gap = 10
    @AppStorage(PrintPlan.leaveKey) var leave = 22 * 60
    @AppStorage(PrintPlan.backKey) var back = 7 * 60
}

@MainActor
private func planStart(_ status: PrinterStatus?, _ library: PrintLibrary, gap: Int, now: Date) -> (start: Date, printing: UUID?) {
    guard status?.isPrintInProgress == true else { return (now, nil) }
    let current = library.run?.stage == .printing ? library.current : nil
    // A print that still heats up has no finish time yet: its own length then.
    let end = status?.estimatedFinish ?? now.addingTimeInterval(Double(status?.minutesRemaining ?? current?.minutes ?? 0) * 60)
    return (max(now, end).addingTimeInterval(Double(gap) * 60), current?.id)
}

enum PlanTime {
    /// "3:10 pm", with the day when it is another one.
    static func text(_ date: Date) -> String {
        Calendar.current.isDateInToday(date) ? date.formatted(date: .omitted, time: .shortened)
            : date.formatted(.dateTime.weekday(.abbreviated).hour().minute())
    }
}

/// "All done Thu 4:30 am", which opens the planner.
struct PlannerRow: View {
    @ObservedObject var library: PrintLibrary
    @ObservedObject var connection: PrinterConnection
    let prints: [SavedPrint]
    private var times = PlannerTimes()
    let onOpen: () -> Void

    init(library: PrintLibrary, connection: PrinterConnection, prints: [SavedPrint], onOpen: @escaping () -> Void) {
        self.library = library
        self.connection = connection
        self.prints = prints
        self.onOpen = onOpen
    }

    var body: some View {
        TimelineView(.everyMinute) { context in
            let from = planStart(connection.status, library, gap: times.gap, now: context.date)
            let steps = PrintPlan(prints, printing: from.printing, gap: times.gap).all(from: from.start)
            Button(action: onOpen) {
                HStack(spacing: 12) {
                    Image(systemName: "clock").frame(width: 28)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(steps.last.map { "All done \(PlanTime.text($0.end))" } ?? "Plan your prints").foregroundStyle(.white)
                        Text("See what fits before you go out or to bed").font(.footnote).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }
}

/// When everything is done, what fits before one leaves, and what to leave on.
struct PrintPlanner: View {
    @ObservedObject var library: PrintLibrary
    @ObservedObject var connection: PrinterConnection
    /// The prints to plan: those of a folder, or all.
    let prints: [SavedPrint]
    let onChoose: (Set<UUID>) -> Void
    private var times = PlannerTimes()
    @Environment(\.dismiss) private var dismiss

    init(library: PrintLibrary, connection: PrinterConnection, prints: [SavedPrint], onChoose: @escaping (Set<UUID>) -> Void) {
        self.library = library
        self.connection = connection
        self.prints = prints
        self.onChoose = onChoose
    }

    var body: some View {
        NavigationStack {
            TimelineView(.everyMinute) { context in page(context.date) }
                .navigationTitle("Planner")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDragIndicator(.visible)
    }

    private func page(_ now: Date) -> some View {
        let from = planStart(connection.status, library, gap: times.gap, now: now)
        let plan = PrintPlan(prints, printing: from.printing, gap: times.gap)
        let leave = PrintPlan.next(times.leave, after: now)
        let back = PrintPlan.next(times.back, after: leave)
        let before = plan.fitting(from: from.start, by: leave)
        let away = plan.away(from: max(leave, from.start), by: back, without: before)
        let all = plan.all(from: from.start)
        return List {
            Section {
                time("Leaving or going to bed", times.$leave)
                if before.isEmpty {
                    Text("Nothing would be finished by \(PlanTime.text(leave)).").foregroundStyle(.secondary)
                } else {
                    rows(before)
                    chooser(before)
                }
            } header: {
                Text("Before you go")
            }
            .listRowBackground(PrintLANTheme.surface)
            Section {
                time("Back at", times.$back)
                if let away {
                    rows([away])
                    chooser([away])
                } else {
                    Text("No other print would be finished by \(PlanTime.text(back)).").foregroundStyle(.secondary)
                }
            } header: {
                Text("While you’re away")
            } footer: {
                Text("One print only, because the plate has to be cleared before the next. Leave a print running alone only if you’re happy with it unattended.")
            }
            .listRowBackground(PrintLANTheme.surface)
            Section {
                rows(all)
                Stepper("Between prints: \(times.gap) min", value: times.$gap, in: 0...60, step: 5)
            } header: {
                Text(all.last.map { "Everything · done \(PlanTime.text($0.end))" } ?? "Everything")
            } footer: {
                Text("If each next print starts \(times.gap) minutes after the one before. Times come from the slicer, so the real ones differ a little.")
            }
            .listRowBackground(PrintLANTheme.surface)
        }
        .printDeckPage()
    }

    private func rows(_ steps: [PrintPlan.Step]) -> some View {
        ForEach(steps) { step in
            VStack(alignment: .leading, spacing: 2) {
                Text(step.title).lineLimit(2)
                Text("\(PlanTime.text(step.start)) – \(PlanTime.text(step.end))").font(.footnote).foregroundStyle(.secondary).monospacedDigit()
            }
        }
    }

    @ViewBuilder
    private func chooser(_ steps: [PrintPlan.Step]) -> some View {
        if library.run == nil {
            Button(steps.count == 1 ? "Select it" : "Select these") {
                onChoose(Set(steps.map(\.print)))
                dismiss()
            }
        }
    }

    private func time(_ title: String, _ minute: Binding<Int>) -> some View {
        DatePicker(title, selection: Binding(get: {
            Calendar.current.date(bySettingHour: minute.wrappedValue / 60, minute: minute.wrappedValue % 60, second: 0, of: Date()) ?? Date()
        }, set: { date in
            let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
            minute.wrappedValue = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
        }), displayedComponents: .hourAndMinute)
    }
}

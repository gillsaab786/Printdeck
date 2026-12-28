import SwiftUI
import WidgetKit

/// The print and the queue on the Home Screen, and the time left on the Lock Screen.
struct PrintHomeWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "PrintDeckHome", provider: PrintTimeline()) { entry in
            SizedView(entry: entry).containerBackground(for: .widget) { Color(red: 0.07, green: 0.07, blue: 0.08) }
        }
        .configurationDisplayName("Print")
        .description("Time left and the next print.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryCircular, .accessoryRectangular])
    }
}

struct PrintEntry: TimelineEntry {
    let date: Date
    let print: PrintSnapshot?

    /// By the clock, as the app may be asleep.
    var progress: Double {
        guard let print else { return 0 }
        if let start = print.startedAt, let finish = print.finishAt, start < finish {
            return min(1, max(0, date.timeIntervalSince(start) / finish.timeIntervalSince(start)))
        }
        return Double(min(100, max(0, print.progress ?? 0))) / 100
    }

    /// The print should have ended, but the app has not heard of it yet.
    var overdue: Bool { print?.active == true && (print?.finishAt).map { $0 <= date } == true }
}

private struct PrintTimeline: TimelineProvider {
    func placeholder(in context: Context) -> PrintEntry { PrintEntry(date: Date(), print: .example) }

    func getSnapshot(in context: Context, completion: @escaping (PrintEntry) -> Void) {
        completion(PrintEntry(date: Date(), print: PrintShare.load() ?? (context.isPreview ? .example : nil)))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<PrintEntry>) -> Void) {
        let now = Date()
        let print = PrintShare.load()
        var dates = [now]
        if let print, print.active, let finish = print.finishAt, finish > now {
            // The countdown runs by itself; the percentage needs an entry of its own now and then.
            let step = max(300, finish.timeIntervalSince(now) / 40)
            var next = now.addingTimeInterval(step)
            while next < finish {
                dates.append(next)
                next = next.addingTimeInterval(step)
            }
            dates.append(finish)
        }
        completion(Timeline(entries: dates.map { PrintEntry(date: $0, print: print) }, policy: .after(max(dates.last ?? now, now.addingTimeInterval(1800)))))
    }
}

private extension PrintSnapshot {
    static var example: PrintSnapshot {
        PrintSnapshot(printer: "Bambu Lab A1", status: "Printing", active: true, paused: false, name: "Phone stand", progress: 62,
                      startedAt: Date().addingTimeInterval(-7000), finishAt: Date().addingTimeInterval(4300), minutesLeft: 72,
                      next: "Cable clip", nextMinutes: 35, waiting: 3, waitingMinutes: 260, clearPlate: false,
                      accent: "#00D4F5", updatedAt: Date())
    }

    var tint: Color {
        if paused || clearPlate { return .orange }
        guard let rgb = UInt32(accent.dropFirst(accent.hasPrefix("#") ? 1 : 0), radix: 16) else { return .cyan }
        return Color(red: Double((rgb >> 16) & 255) / 255, green: Double((rgb >> 8) & 255) / 255, blue: Double(rgb & 255) / 255)
    }
}

private func length(_ minutes: Int) -> String { minutes < 60 ? "\(minutes)m" : "\(minutes / 60)h \(minutes % 60)m" }

private struct SizedView: View {
    let entry: PrintEntry
    @Environment(\.widgetFamily) private var family
    var body: some View { HomeView(entry: entry, family: family) }
}

struct HomeView: View {
    let entry: PrintEntry
    let family: WidgetFamily

    var body: some View {
        if let print = entry.print {
            switch family {
            case .accessoryCircular: circle(print)
            case .accessoryRectangular: line(print)
            case .systemMedium: medium(print)
            default: small(print)
            }
        } else if family == .accessoryCircular {
            Image(systemName: "cube")
        } else {
            VStack(alignment: .leading, spacing: 6) {
                Image(systemName: "cube.fill").foregroundStyle(.cyan)
                Text("Open PrintDeck once").font(.headline)
                if family != .accessoryRectangular {
                    Text("Still empty? See Settings › Alerts & background.").font(.caption).foregroundStyle(.secondary)
                }
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
    }

    // MARK: Home Screen

    private func small(_ print: PrintSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            head(print)
            Spacer(minLength: 0)
            main(print, size: 27)
            if print.active { bar(print) }
            Text(under(print)).font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.65)).lineLimit(2)
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    private func medium(_ print: PrintSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            head(print)
            HStack(alignment: .firstTextBaseline) {
                main(print, size: 32)
                Spacer(minLength: 8)
                if print.active, let finish = print.finishAt, !entry.overdue {
                    Text("Done \(finish, style: .time)").font(.system(size: 13, weight: .medium)).foregroundStyle(.white.opacity(0.7))
                }
            }
            if print.active {
                bar(print)
                if let name = print.name { Text(name).font(.system(size: 13, weight: .medium)).lineLimit(1) }
            }
            Spacer(minLength: 0)
            Text(queue(print)).font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.65)).lineLimit(print.active ? 1 : 2)
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    private func head(_ print: PrintSnapshot) -> some View {
        HStack(spacing: 6) {
            Image(systemName: print.paused ? "pause.fill" : "cube.fill").font(.system(size: 12, weight: .semibold)).foregroundStyle(print.tint)
            Text(print.active ? print.status : print.printer).font(.system(size: 13, weight: .semibold)).foregroundStyle(print.tint).lineLimit(1)
            Spacer(minLength: 0)
            if print.active { Text("\(Int((entry.progress * 100).rounded()))%").font(.system(size: 13, weight: .semibold)).monospacedDigit() }
        }
    }

    private func main(_ print: PrintSnapshot, size: CGFloat) -> some View {
        left(print)
            .font(.system(size: size, weight: .bold))
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.5)
    }

    @ViewBuilder
    private func left(_ print: PrintSnapshot) -> some View {
        if entry.overdue {
            Text("Should be done")
        } else if print.active, !print.paused, let finish = print.finishAt {
            Text(timerInterval: entry.date...max(entry.date, finish), countsDown: true, showsHours: true)
        } else if print.active {
            Text(print.minutesLeft.map(length) ?? print.status)
        } else {
            Text(print.clearPlate ? "Clear the plate" : print.status)
        }
    }

    private func bar(_ print: PrintSnapshot) -> some View {
        ProgressView(value: entry.progress).tint(print.tint)
    }

    private func under(_ print: PrintSnapshot) -> String {
        guard print.active, !entry.overdue else { return queue(print) }
        if let name = print.name { return name }
        return print.finishAt.map { "Done \($0.formatted(date: .omitted, time: .shortened))" } ?? print.printer
    }

    private func queue(_ print: PrintSnapshot) -> String {
        if let next = print.next { return "Next: \(next)" + (print.nextMinutes.map { " · \(length($0))" } ?? "") }
        guard print.waiting > 0 else { return "Nothing waiting to print" }
        return "\(print.waiting) to print" + (print.waitingMinutes > 0 ? " · \(length(print.waitingMinutes))" : "")
    }

    // MARK: Lock Screen

    private func circle(_ print: PrintSnapshot) -> some View {
        Gauge(value: print.active ? entry.progress : 0) {
            Image(systemName: "cube.fill")
        } currentValueLabel: {
            if print.active { Text("\(Int((entry.progress * 100).rounded()))") } else { Image(systemName: "cube") }
        }
        .gaugeStyle(.accessoryCircularCapacity)
    }

    private func line(_ print: PrintSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(print.active ? print.name ?? print.status : print.printer).font(.headline).lineLimit(1)
            left(print).monospacedDigit().lineLimit(1)
            if print.active { ProgressView(value: entry.progress) } else { Text(queue(print)).lineLimit(1) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

import ActivityKit
import SwiftUI
import WidgetKit

@main
struct PrintDeckWidgets: WidgetBundle {
    var body: some Widget {
        PrintLiveWidget()
    }
}

/// The print on the Lock Screen, in Notification Centre and in the Dynamic Island. The time
/// left is a system timer, so it keeps counting while the app is suspended.
struct PrintLiveWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: PrintActivityAttributes.self) { context in
            LockScreenView(printer: context.attributes.printer, state: context.state, stale: context.isStale)
                .padding(16)
                .activityBackgroundTint(Color.black.opacity(0.75))
                .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            let state = context.state
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(state.ended ? "Print" : "Time left").font(.caption2).foregroundStyle(.secondary)
                        TimeLeft(state: state)
                            .font(.title2.weight(.semibold))
                            .foregroundStyle(state.tint)
                    }
                    .padding(.leading, 6)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    VStack(alignment: .trailing, spacing: 2) {
                        Text("Done").font(.caption2).foregroundStyle(.secondary)
                        Text(state.progress.map { "\($0)%" } ?? "–")
                            .font(.title2.weight(.semibold))
                            .monospacedDigit()
                    }
                    .padding(.trailing, 6)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 6) {
                        PrintBar(state: state)
                        Footer(state: state, stale: context.isStale)
                    }
                    .padding(.horizontal, 6)
                }
            } compactLeading: {
                ProgressRing(progress: state.progress, tint: state.tint)
                    .frame(width: 18, height: 18)
            } compactTrailing: {
                TimeLeft(state: state)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(state.tint)
                    .frame(maxWidth: 56, alignment: .trailing)
            } minimal: {
                ProgressRing(progress: state.progress, tint: state.tint)
                    .frame(width: 18, height: 18)
            }
            .keylineTint(state.tint)
        }
    }
}

private struct LockScreenView: View {
    let printer: String
    let state: PrintActivityAttributes.ContentState
    let stale: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(printer).font(.subheadline.weight(.semibold)).lineLimit(1)
                Spacer()
                Text(state.progress.map { "\($0)%" } ?? "")
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
            }
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                TimeLeft(state: state)
                    .font(.system(size: 34, weight: .semibold, design: .rounded))
                    .foregroundStyle(state.tint)
                if !state.ended, state.finishAt != nil || state.minutesLeft != nil {
                    Text("left").font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            PrintBar(state: state)
            Footer(state: state, stale: stale)
        }
        .foregroundStyle(.white)
    }
}

/// The countdown of a print that runs, the last known time of one that waits.
private struct TimeLeft: View {
    let state: PrintActivityAttributes.ContentState

    var body: some View {
        Group {
            if state.ended {
                Text(state.status)
            } else if let finish = state.finishAt {
                Text(timerInterval: min(state.updatedAt, finish)...finish, countsDown: true, showsHours: true)
            } else if let minutes = state.minutesLeft, minutes > 0 {
                Text(minutes >= 60 ? "\(minutes / 60)h \(minutes % 60)m" : "\(minutes)m")
            } else {
                Text("–")
            }
        }
        .monospacedDigit()
        .lineLimit(1)
        .minimumScaleFactor(0.6)
    }
}

private struct PrintBar: View {
    let state: PrintActivityAttributes.ContentState

    var body: some View {
        if !state.ended, let start = state.startedAt, let finish = state.finishAt, start < finish {
            ProgressView(timerInterval: start...finish, countsDown: false) {
                EmptyView()
            } currentValueLabel: {
                EmptyView()
            }
            .tint(state.tint)
        } else {
            ProgressView(value: Double(min(max(state.progress ?? 0, 0), 100)), total: 100)
                .tint(state.tint)
        }
    }
}

private struct Footer: View {
    let state: PrintActivityAttributes.ContentState
    let stale: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 8) {
                if !state.ended { Text(state.status).lineLimit(1) }
                if let layer = state.layer { Text(layer).lineLimit(1) }
                Spacer(minLength: 0)
                if stale, !state.ended {
                    Text("Updated \(state.updatedAt, style: .time)")
                } else if let finish = state.finishAt, !state.ended {
                    Text("Done at \(finish, style: .time)")
                }
            }
            if let note = state.note { Text(note).lineLimit(2).foregroundStyle(.orange) }
        }
        .font(.caption)
        .monospacedDigit()
        .foregroundStyle(.secondary)
    }
}

private struct ProgressRing: View {
    let progress: Int?
    let tint: Color

    var body: some View {
        ZStack {
            Circle().stroke(tint.opacity(0.25), lineWidth: 3)
            Circle()
                .trim(from: 0, to: CGFloat(min(max(progress ?? 0, 0), 100)) / 100)
                .stroke(tint, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .padding(1.5)
        .accessibilityLabel("Print progress")
        .accessibilityValue("\(progress ?? 0) percent")
    }
}

private extension PrintActivityAttributes.ContentState {
    var tint: Color {
        if note != nil || (!ended && finishAt == nil && minutesLeft != nil) { return .orange }
        return .green
    }
}

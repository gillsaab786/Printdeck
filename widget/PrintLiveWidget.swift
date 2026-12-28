import ActivityKit
import SwiftUI
import WidgetKit

@main
struct PrintDeckWidgets: WidgetBundle {
    var body: some Widget {
        PrintLiveWidget()
        PrintHomeWidget()
    }
}

/// The print on the Lock Screen, in Notification Centre and in the Dynamic Island, in Now
/// Feed+'s style: an icon in a glass circle, a tinted chip and one even shade of glass. The
/// time left is a system timer, so it keeps counting while the app is suspended.
struct PrintLiveWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: PrintActivityAttributes.self) { context in
            LockScreenView(printer: context.attributes.printer, state: context.state, stale: context.isStale)
                // A see-through tint lets the Lock Screen's own glass show through.
                .activityBackgroundTint(Color.black.opacity(0.62 - context.state.clear * 0.5))
                .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            let state = context.state
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    HStack(spacing: 9) {
                        GlassIcon(tint: state.tint, size: 36)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(state.ended ? "Print" : "Time left")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(.white.opacity(0.6))
                            TimeLeft(state: state)
                                .font(.system(size: 20, weight: .bold))
                                .foregroundStyle(state.tint)
                        }
                    }
                    .padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    VStack(alignment: .trailing, spacing: 3) {
                        Chip(text: state.progress.map { "\($0)%" } ?? "–", tint: state.tint, size: 13)
                        DoneAt(state: state, stale: context.isStale)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.white.opacity(0.6))
                    }
                    .padding(.trailing, 4)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 7) {
                        PrintBar(state: state)
                        HStack(spacing: 8) {
                            Details(state: state)
                            Spacer(minLength: 0)
                            ControlButton(state: state)
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.top, 2)
                    .padding(.bottom, 8)
                }
            } compactLeading: {
                ProgressRing(progress: state.progress, tint: state.tint, paused: state.paused)
                    .frame(width: 20, height: 20)
            } compactTrailing: {
                if state.ended {
                    Image(systemName: state.progress == 100 ? "checkmark.circle.fill" : "xmark.circle.fill")
                        .foregroundStyle(state.tint)
                } else {
                    TimeLeft(state: state)
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(state.tint)
                        .multilineTextAlignment(.trailing)
                        .frame(maxWidth: 58, alignment: .trailing)
                }
            } minimal: {
                ProgressRing(progress: state.progress, tint: state.tint, paused: state.paused)
                    .frame(width: 20, height: 20)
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
            HStack(spacing: 11) {
                GlassIcon(tint: state.tint, size: 40)
                VStack(alignment: .leading, spacing: 1) {
                    Text(printer)
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(state.tint)
                        .lineLimit(1)
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        TimeLeft(state: state)
                            .font(.system(size: 26, weight: .bold))
                        if !state.ended, state.finishAt != nil || state.minutesLeft != nil {
                            Text("left").font(.system(size: 13, weight: .medium)).foregroundStyle(.white.opacity(0.7))
                        }
                    }
                }
                Spacer(minLength: 4)
                VStack(alignment: .trailing, spacing: 4) {
                    Chip(text: state.progress.map { "\($0)%" } ?? "–", tint: state.tint, size: 13)
                    DoneAt(state: state, stale: stale)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.white.opacity(0.7))
                }
            }
            PrintBar(state: state)
            HStack(spacing: 8) {
                Details(state: state)
                Spacer(minLength: 0)
                ControlButton(state: state)
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 15)
        .padding(.vertical, 13)
        .background(Glass(clear: state.clear))
    }
}

/// One even shade with a thin light edge, like Now Feed+'s cards and menus.
private struct Glass: View {
    let clear: Double

    var body: some View {
        ZStack {
            Color.white.opacity(0.04 + clear * 0.06)
            ContainerRelativeShape().strokeBorder(.white.opacity(0.14), lineWidth: 0.8)
        }
    }
}

private struct GlassIcon: View {
    let tint: Color
    let size: CGFloat

    var body: some View {
        ZStack {
            Circle().fill(tint.opacity(0.28))
            Circle().strokeBorder(.white.opacity(0.28), lineWidth: 0.8)
            Image(systemName: "cube.fill")
                .font(.system(size: size * 0.42, weight: .semibold))
                .foregroundStyle(.white)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

private struct Chip: View {
    let text: String
    let tint: Color
    let size: CGFloat

    var body: some View {
        Text(text)
            .font(.system(size: size, weight: .semibold))
            .monospacedDigit()
            .foregroundStyle(.white.opacity(0.92))
            .lineLimit(1)
            .padding(.horizontal, size * 0.8)
            .padding(.vertical, size * 0.35)
            .background(Capsule().fill(tint.opacity(0.26)))
            .overlay(Capsule().strokeBorder(.white.opacity(0.22), lineWidth: 0.6))
    }
}

private struct ControlButton: View {
    let state: PrintActivityAttributes.ContentState

    var body: some View {
        if !state.ended, state.paused || state.finishAt != nil {
            Button(intent: PrintControlIntent(resume: state.paused)) {
                Label(state.paused ? "Resume" : "Pause", systemImage: state.paused ? "play.fill" : "pause.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Capsule().fill(state.tint.opacity(0.3)))
                    .overlay(Capsule().strokeBorder(.white.opacity(0.22), lineWidth: 0.6))
            }
            .buttonStyle(.plain)
        }
    }
}

private struct DoneAt: View {
    let state: PrintActivityAttributes.ContentState
    let stale: Bool

    var body: some View {
        Group {
            if state.ended {
                Text("")
            } else if stale {
                Text("Updated \(state.updatedAt, style: .time)")
            } else if let finish = state.finishAt {
                Text("Done \(finish, style: .time)")
            }
        }
        .lineLimit(1)
    }
}

/// What it's doing and the layer, or why it waits.
private struct Details: View {
    let state: PrintActivityAttributes.ContentState

    var body: some View {
        Text(state.note ?? [state.ended ? nil : state.status, state.layer].compactMap { $0 }.joined(separator: " · "))
            .font(.system(size: 12, weight: .medium))
            .monospacedDigit()
            .foregroundStyle(.white.opacity(0.78))
            .lineLimit(2)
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

private struct ProgressRing: View {
    let progress: Int?
    let tint: Color
    let paused: Bool

    var body: some View {
        ZStack {
            Circle().stroke(tint.opacity(0.25), lineWidth: 3)
            Circle()
                .trim(from: 0, to: CGFloat(min(max(progress ?? 0, 0), 100)) / 100)
                .stroke(tint, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                .rotationEffect(.degrees(-90))
            if paused { Image(systemName: "pause.fill").font(.system(size: 7, weight: .bold)).foregroundStyle(tint) }
        }
        .padding(1.5)
        .accessibilityLabel("Print progress")
        .accessibilityValue("\(progress ?? 0) percent")
    }
}

private extension PrintActivityAttributes.ContentState {
    /// The accent colour, or orange while the print waits for you.
    var tint: Color {
        if paused { return .orange }
        let hex = accent.hasPrefix("#") ? String(accent.dropFirst()) : accent
        guard hex.count == 6, let rgb = UInt32(hex, radix: 16) else { return .cyan }
        return Color(red: Double((rgb >> 16) & 255) / 255, green: Double((rgb >> 8) & 255) / 255, blue: Double(rgb & 255) / 255)
    }
}

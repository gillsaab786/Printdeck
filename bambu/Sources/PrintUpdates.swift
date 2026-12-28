import ActivityKit
import Combine
import Foundation
import UserNotifications

/// Carries the printer's reports to the Live Activity and to notifications.
@MainActor
final class PrintUpdates: ObservableObject {
    static var supportsLiveActivities: Bool {
        Bundle.main.object(forInfoDictionaryKey: "NSSupportsLiveActivities") as? Bool == true
    }

    private static let finishReminder = "print-finish-estimate"

    /// Why no Live Activity shows, for the settings.
    @Published private(set) var problem: String?

    private var previousState: String?
    private var previousSerial: String?
    private var remindedFinish: Date?
    private var askedForAlerts = false
    private var lastState: PrintActivityAttributes.ContentState?
    private var delivery: Task<Void, Never>?

    func receive(_ status: PrinterStatus, serial: String, printer: String, foreground: Bool,
                 liveActivity: Bool, alerts: Bool, stoppedByUser: Bool, finishedText: String? = nil) {
        let previous = previousSerial == serial ? previousState : nil
        previousSerial = serial
        previousState = status.state
        if alerts, foreground, status.isPrintInProgress { askForAlertsOnce() }
        if alerts, let previous, previous != status.state {
            sendAlert(for: status, previous: previous, serial: serial, printer: printer, stoppedByUser: stoppedByUser,
                      finishedText: finishedText)
        }
        keepFinishReminder(status, printer: printer, alerts: alerts)
        updateActivity(status, serial: serial, printer: printer, foreground: foreground, shown: liveActivity)
    }

    // MARK: Live Activity

    static let clearKey = "printDeckGlassClear"

    private static var clear: Double {
        min(1, max(0, UserDefaults.standard.object(forKey: clearKey) as? Double ?? 0.4))
    }

    private func updateActivity(_ status: PrinterStatus, serial: String, printer: String, foreground: Bool, shown: Bool) {
        let state = activityState(for: status, serial: serial)
        let active = status.isPrintInProgress && shown && Self.supportsLiveActivities &&
            ActivityAuthorizationInfo().areActivitiesEnabled
        if shown, !ActivityAuthorizationInfo().areActivitiesEnabled {
            problem = "Live Activities are off for PrintDeck (iPhone Settings › PrintDeck)."
        } else if problem?.hasPrefix("Live Activities") == true {
            problem = nil
        }
        let before = delivery
        // One after another, so that a late update cannot overtake the end of the print.
        delivery = Task {
            await before?.value
            let activities = Activity<PrintActivityAttributes>.activities
            var existing = activities.first { $0.attributes.serial == serial && $0.activityState != .ended && $0.activityState != .dismissed }
            // iOS ends an activity after eight hours: opening the app gives a long print a new one.
            if active, foreground, let old = existing, Date().timeIntervalSince(old.attributes.created) > 3600 { existing = nil }
            for activity in activities where active && activity.id != existing?.id {
                await activity.end(nil, dismissalPolicy: .immediate)
            }
            // The countdown runs on by itself; the "Updated" time shows once reports stop for ten minutes.
            let content = ActivityContent(state: state, staleDate: active ? Date().addingTimeInterval(600) : nil)
            if active {
                if let existing {
                    guard needsUpdate(to: state) else { return }
                    await existing.update(content)
                    lastState = state
                } else if foreground {
                    // iOS starts a Live Activity only while the app is on the screen.
                    let attributes = PrintActivityAttributes(printer: printer, serial: serial, created: Date())
                    do {
                        _ = try Activity.request(attributes: attributes, content: content, pushType: nil)
                        lastState = state
                        problem = nil
                    } catch {
                        problem = error.localizedDescription
                    }
                }
            } else if let existing {
                let result = shown && (status.state == "FINISH" || status.state == "FAILED")
                await existing.end(content, dismissalPolicy: result ? .after(Date().addingTimeInterval(1800)) : .immediate)
                lastState = nil
            }
        }
    }

    /// The printer reports every second or so; the activity follows only what one can see change.
    private func needsUpdate(to state: PrintActivityAttributes.ContentState) -> Bool {
        guard var last = lastState else { return true }
        if state.updatedAt.timeIntervalSince(last.updatedAt) >= 300 { return true }
        last.updatedAt = state.updatedAt
        last.startedAt = state.startedAt
        return last != state
    }

    private func activityState(for status: PrinterStatus, serial: String) -> PrintActivityAttributes.ContentState {
        let progress = status.progress.map { min(max($0, 0), 100) }
        let now = Date()
        let finish = status.estimatedFinish.flatMap { $0 > now ? $0 : nil }
        // The whole print's length from its share done and its time left, so the bar agrees with the percentage.
        let started = finish.flatMap { finish -> Date? in
            guard let progress, progress < 100 else { return nil }
            let left = finish.timeIntervalSince(now)
            return finish.addingTimeInterval(-left / (1 - Double(progress) / 100) - 1)
        }
        let ended = !status.isPrintInProgress
        let label = switch status.state {
        case "FINISH": "Finished"
        case "FAILED": status.printWasCanceled ? "Stopped" : "Failed"
        default: status.activityLabel
        }
        return .init(
            status: label, progress: status.state == "FINISH" ? 100 : progress,
            finishAt: finish, startedAt: started, minutesLeft: status.minutesRemaining,
            layer: status.layerLabel,
            note: status.isPaused ? status.pauseReason(deviceType: String(serial.prefix(3))) : nil,
            paused: status.isPaused, ended: ended, updatedAt: now,
            accent: PrintLANAccent.current.hex, clear: Self.clear
        )
    }

    // MARK: Notifications

    private func askForAlertsOnce() {
        guard !askedForAlerts else { return }
        askedForAlerts = true
        Task {
            let center = UNUserNotificationCenter.current()
            guard await center.notificationSettings().authorizationStatus == .notDetermined else { return }
            _ = try? await center.requestAuthorization(options: [.alert, .sound])
        }
    }

    /// iOS keeps this reminder even if it closes the app during the print. The real end of the print replaces it.
    private func keepFinishReminder(_ status: PrinterStatus, printer: String, alerts: Bool) {
        let center = UNUserNotificationCenter.current()
        guard alerts, let finish = status.estimatedFinish, finish > Date() else {
            if remindedFinish != nil || !status.isPrintInProgress {
                center.removePendingNotificationRequests(withIdentifiers: [Self.finishReminder])
                remindedFinish = nil
            }
            return
        }
        if let remindedFinish, abs(remindedFinish.timeIntervalSince(finish)) < 60 { return }
        remindedFinish = finish
        let content = UNMutableNotificationContent()
        content.title = printer
        content.body = "The print should be finished about now. Open PrintDeck to check."
        content.sound = .default
        // Two minutes late, so the printer's own "finished" gets there first while the app is running.
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: finish.timeIntervalSinceNow + 120, repeats: false)
        center.add(UNNotificationRequest(identifier: Self.finishReminder, content: content, trigger: trigger),
                   withCompletionHandler: nil)
    }

    private func sendAlert(for status: PrinterStatus, previous: String, serial: String, printer: String, stoppedByUser: Bool,
                           finishedText: String?) {
        guard ["RUNNING", "PREPARE", "PAUSE", "SLICING"].contains(previous) else { return }
        let deviceType = String(serial.prefix(3))
        let reason = status.filamentPrompt?.message ?? status.printFault?.message(deviceType: deviceType)
        let body: String
        switch status.state {
        case "PAUSE": body = reason ?? "The print is paused. Check the printer."
        case "FINISH": body = finishedText ?? "The print is finished."
        case "FAILED" where status.printWasCanceled || (stoppedByUser && status.printFault == nil): return
        case "FAILED": body = reason ?? "The print failed. Check the printer."
        default: return
        }
        let content = UNMutableNotificationContent()
        content.title = printer
        content.body = body
        content.sound = .default
        UNUserNotificationCenter.current().add(
            UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil),
            withCompletionHandler: nil
        )
    }
}

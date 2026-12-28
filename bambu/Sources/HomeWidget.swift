import Foundation
import WidgetKit

/// Tells the Home Screen widget what changed. iOS lets a widget be drawn again only so many
/// times a day, so what the widget works out by the clock itself is no reason to.
@MainActor
final class HomeWidget {
    private var shown: PrintSnapshot?

    func show(_ snapshot: PrintSnapshot) {
        guard needsUpdate(snapshot) else { return }
        shown = snapshot
        PrintShare.save(snapshot)
        WidgetCenter.shared.reloadTimelines(ofKind: "PrintDeckHome")
    }

    func needsUpdate(_ new: PrintSnapshot) -> Bool {
        guard var old = shown else { return true }
        if new.finishAt == nil || new.paused {
            // Nothing runs by the clock: the printer's own numbers, not each of them.
            if abs((new.progress ?? 0) - (old.progress ?? 0)) >= 5 { return true }
        } else if let before = old.finishAt, let now = new.finishAt, abs(before.timeIntervalSince(now)) < 180 {
            old.finishAt = new.finishAt
        }
        old.progress = new.progress
        old.minutesLeft = new.minutesLeft
        old.startedAt = new.startedAt
        old.updatedAt = new.updatedAt
        return old != new
    }
}

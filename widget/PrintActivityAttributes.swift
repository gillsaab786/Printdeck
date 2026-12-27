import ActivityKit
import Foundation

/// What the Live Activity of a print shows. Compiled into both the app and the widget extension.
struct PrintActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        /// "Printing", "Paused", "Heating bed" and so on.
        var status: String
        /// 0-100.
        var progress: Int?
        /// When the print should end while it runs; iOS counts down to it by itself.
        var finishAt: Date?
        /// The start the progress bar is drawn from, so that it also moves by itself.
        var startedAt: Date?
        /// The time left the printer last told, for a print that is paused.
        var minutesLeft: Int?
        var layer: String?
        var note: String?
        var ended: Bool
        var updatedAt: Date
    }

    let printer: String
    let serial: String
}

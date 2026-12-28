import Foundation

/// When the saved prints would be done, one after another, with the time it takes to clear the
/// plate in between.
struct PrintPlan {
    struct Step: Identifiable, Equatable {
        let print: UUID
        let name: String
        /// Which of the copies left, from 1.
        let copy: Int
        let copies: Int
        let start: Date
        let end: Date

        var id: String { "\(print)-\(copy)" }
        var title: String { copies > 1 ? "\(name) (\(copy) of \(copies))" : name }
    }

    /// Minutes between the end of a print and the start of the next.
    static let gapKey = "printDeckPlateMinutes"
    static let leaveKey = "printDeckLeaveMinute"
    static let backKey = "printDeckBackMinute"

    var gap: Int
    private(set) var pieces: [(print: SavedPrint, minutes: Int, copy: Int, copies: Int)] = []

    /// `printing` is on now, so one copy of it is no longer to plan. Prints whose time is not known are left out.
    init(_ prints: [SavedPrint], printing: UUID? = nil, gap: Int) {
        self.gap = gap
        for print in prints where print.remaining {
            guard let minutes = print.minutes else { continue }
            let copies = print.copiesLeft - (print.id == printing ? 1 : 0)
            for copy in 0..<max(0, copies) { pieces.append((print, minutes, copy + 1, copies)) }
        }
    }

    private func make(_ index: Int, at start: Date) -> Step {
        let piece = pieces[index]
        return Step(print: piece.print.id, name: piece.print.name, copy: piece.copy, copies: piece.copies,
                    start: start, end: start.addingTimeInterval(Double(piece.minutes) * 60))
    }

    /// Everything, in the list's order.
    func all(from start: Date) -> [Step] {
        var time = start
        return pieces.indices.map { index in
            let step = make(index, at: time)
            time = step.end.addingTimeInterval(Double(gap) * 60)
            return step
        }
    }

    /// The ones done by then, in the list's order; one that is too long is passed over.
    func fitting(from start: Date, by end: Date) -> [Step] {
        var time = start
        var steps: [Step] = []
        for index in pieces.indices {
            let step = make(index, at: time)
            guard step.end <= end else { continue }
            steps.append(step)
            time = step.end.addingTimeInterval(Double(gap) * 60)
        }
        return steps
    }

    /// The one to leave on: nobody is there to clear the plate, so it is a single print, the longest that is done in time.
    func away(from start: Date, by end: Date, without done: [Step]) -> Step? {
        let used = Set(done.map(\.id))
        return pieces.indices.map { make($0, at: start) }
            .filter { !used.contains($0.id) && $0.end <= end }
            .max { $0.end < $1.end }
    }

    /// The next time the clock shows that minute of the day.
    static func next(_ minute: Int, after date: Date, calendar: Calendar = .current) -> Date {
        calendar.nextDate(after: date, matching: DateComponents(hour: minute / 60, minute: minute % 60), matchingPolicy: .nextTime)
            ?? date.addingTimeInterval(86_400)
    }
}

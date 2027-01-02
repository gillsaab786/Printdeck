import Foundation

/// The plate parts are shared out over, in millimetres.
public struct PlateBed: Hashable, Sendable {
    public var width: Double
    public var depth: Double
    public var height: Double
    /// What stays free between two parts.
    public var gap: Double
    /// The slicer may turn parts to fit more.
    public var turns: Bool
    /// Parts print one after another, which needs room for the print head between them.
    public var byObject: Bool

    public init(width: Double, depth: Double, height: Double, gap: Double, turns: Bool, byObject: Bool = false) {
        self.width = width
        self.depth = depth
        self.height = height
        self.gap = gap
        self.turns = turns
        self.byObject = byObject
    }
}

struct PlatePart: Hashable {
    var id: UUID
    var width: Double
    var depth: Double
    var area: Double { width * depth }
}

/// What the slicer said of parts laid on one plate. Less than what fits fits too, and more than what does not, does not.
struct FitAnswers: Equatable, Codable {
    private(set) var fitting: Set<Set<UUID>> = []
    private(set) var tooMany: Set<Set<UUID>> = []
    /// Asked without an answer, and not again.
    private(set) var unanswered: Set<Set<UUID>> = []

    func count(among parts: Set<UUID>) -> Int {
        [fitting, tooMany, unanswered].reduce(0) { $0 + $1.filter { $0.isSubset(of: parts) }.count }
    }

    /// A part that is gone: what fitted with it still fits, what did not says nothing any more.
    mutating func forget(_ part: UUID) {
        fitting = Set(fitting.map { $0.subtracting([part]) }.filter { $0.count > 1 })
        tooMany = tooMany.filter { !$0.contains(part) }
        unanswered = unanswered.filter { !$0.contains(part) }
    }

    func fits(_ parts: Set<UUID>) -> Bool? {
        if fitting.contains(where: { $0.isSuperset(of: parts) }) { return true }
        return tooMany.contains { $0.isSubset(of: parts) } ? false : nil
    }

    func open(_ parts: Set<UUID>) -> Bool { fits(parts) == nil && !unanswered.contains(parts) }

    mutating func told(_ parts: Set<UUID>, _ answer: Bool?) {
        switch answer {
        case true?: fitting.insert(parts)
        case false?: tooMany.insert(parts)
        case nil: unanswered.insert(parts)
        }
    }
}

/// Parts shared out over as few plates as possible, a colour for each plate that prints several.
///
/// Boxes around the parts give a first answer at once. The slicer, which knows their real outlines,
/// confirms each plate one by one, and is asked where the boxes only just do not fit.
struct PlatePlan: Equatable {
    struct Plate: Equatable {
        var parts: [UUID]
        /// 0 for red up to 6 for violet, and on from red again; nil for a part that prints alone.
        var colour: Int?
        /// The slicer confirmed it.
        var sure: Bool
    }

    static let colours = 7

    private(set) var plates: [Plate] = []
    /// What to ask the slicer next.
    private(set) var question: Set<UUID>?
    /// The parts picked fit on one plate; nil while only the boxes say so.
    private(set) var pickedFit: Bool?

    func plate(of part: UUID) -> Plate? { plates.first { $0.parts.contains(part) } }

    init() {}

    init(_ parts: [PlatePart], picked: Set<UUID>, bed: PlateBed, answers: FitAnswers) {
        let known = Dictionary(uniqueKeysWithValues: parts.map { ($0.id, $0) })
        func likely(_ ids: [UUID]) -> Bool {
            answers.fits(Set(ids)) ?? (ids.count < 2 || Self.packs(ids.compactMap { known[$0] }, bed))
        }
        // As few plates as possible, and those as full as possible, of a few orders to put the parts down in.
        func share(_ seed: [UUID]) -> [[UUID]] {
            let rest = parts.filter { !seed.contains($0.id) }
            let orders: [[PlatePart]] = [
                rest.sorted { $0.area > $1.area }, rest.sorted { max($0.width, $0.depth) > max($1.width, $1.depth) },
                rest.sorted { $0.depth > $1.depth }, rest,
            ]
            var best: [[UUID]] = []
            var bestScore = (plates: Int.max, full: 0.0)
            for order in orders {
                var plates = seed.isEmpty ? [] : [seed]
                for part in order {
                    if let index = plates.firstIndex(where: { likely($0 + [part.id]) }) { plates[index].append(part.id) } else { plates.append([part.id]) }
                }
                let full = plates.reduce(0) { sum, plate in
                    let area = plate.reduce(0) { $0 + (known[$1]?.area ?? 0) }
                    return sum + area * area
                }
                if plates.count < bestScore.plates || plates.count == bestScore.plates && full > bestScore.full * 1.0001 {
                    best = plates
                    bestScore = (plates.count, full)
                }
            }
            let place = Dictionary(uniqueKeysWithValues: parts.enumerated().map { ($1.id, $0) })
            let sorted = best.map { $0.sorted { place[$0, default: 0] < place[$1, default: 0] } }
            return sorted.sorted { place[$0[0], default: 0] < place[$1[0], default: 0] }
        }

        let base = share([])
        var baseColours: [(parts: Set<UUID>, colour: Int)] = []
        for plate in base where plate.count > 1 { baseColours.append((Set(plate), baseColours.count)) }
        let seed = parts.map(\.id).filter(picked.contains)
        // Picked parts known not to fit are parted, so that the colours tell which are in the way.
        var kept = seed
        if seed.count > 1, answers.fits(Set(seed)) == false {
            kept = []
            for part in seed where likely(kept + [part]) { kept.append(part) }
        }
        let shared = kept.isEmpty ? base : share(kept)
        // A plate keeps the colour its parts had before the picking: the picked one first, then those with the most in common.
        var used: Set<Int> = []
        var colours: [Int: Int] = [:]
        let order = shared.indices.filter { shared[$0].count > 1 }.sorted { a, b in
            let first = !seed.isEmpty && shared[a].contains(seed[0]), second = !seed.isEmpty && shared[b].contains(seed[0])
            if first != second { return first }
            return shared[a].count == shared[b].count ? a < b : shared[a].count > shared[b].count
        }
        for index in order {
            let plate = Set(shared[index])
            let isPicked = !seed.isEmpty && plate.contains(seed[0])
            let liked = baseColours.filter { !used.contains($0.colour) && !$0.parts.isDisjoint(with: plate) && (!isPicked || $0.parts.contains(seed[0])) }
                .max { $0.parts.intersection(plate).count < $1.parts.intersection(plate).count }?.colour
            let colour = liked ?? (0...shared.count).first { !used.contains($0) } ?? 0
            used.insert(colour)
            colours[index] = colour
        }
        plates = shared.indices.map { Plate(parts: shared[$0], colour: colours[$0], sure: shared[$0].count < 2 || answers.fits(Set(shared[$0])) == true) }
        if seed.count == 1 {
            pickedFit = true
        } else if seed.count > 1 {
            // Without the slicer's answer, the boxes tell only once it was asked in vain.
            pickedFit = answers.fits(Set(seed))
            if pickedFit == nil, !answers.open(Set(seed)), !likely(seed) { pickedFit = false }
        }

        question = nextQuestion(known, seed: seed, kept: kept, bed: bed, answers: answers)
    }

    private func nextQuestion(_ known: [UUID: PlatePart], seed: [UUID], kept: [UUID], bed: PlateBed, answers: FitAnswers) -> Set<UUID>? {
        if seed.count > 1, answers.open(Set(seed)) { return Set(seed) }
        let several = plates.filter { $0.parts.count > 1 }.sorted { a, b in seed.contains(where: a.parts.contains) && !seed.contains(where: b.parts.contains) }
        if let plate = several.first(where: { answers.open(Set($0.parts)) }) { return Set(plate.parts) }
        // Outlines may lock into each other where boxes do not: tried for the parts of the emptier plates.
        guard known.count <= 24, answers.count(among: Set(known.keys)) < 60 else { return nil }
        for (index, plate) in plates.enumerated() {
            for other in plates[(index + 1)...] {
                for part in other.parts where !kept.contains(part) {
                    let both = Set(plate.parts + [part])
                    let area = both.reduce(0) { $0 + (known[$1]?.area ?? 0) }
                    if area <= bed.width * bed.depth, answers.open(both) { return both }
                }
            }
        }
        return nil
    }

    // MARK: Boxes

    private struct Box {
        var x: Double, y: Double, width: Double, depth: Double
        func holds(_ other: Box) -> Bool {
            x <= other.x && y <= other.y && x + width >= other.x + other.width && y + depth >= other.y + other.depth
        }
    }

    /// Whether the boxes around the parts fit side by side: the largest free places are kept, and each
    /// box goes where it leaves the least over, in a few orders.
    static func packs(_ parts: [PlatePart], _ bed: PlateBed) -> Bool {
        let gap = bed.gap
        guard parts.reduce(0, { $0 + $1.area }) <= bed.width * bed.depth else { return false }
        let orders: [(PlatePart, PlatePart) -> Bool] = [
            { $0.area > $1.area }, { max($0.width, $0.depth) > max($1.width, $1.depth) }, { $0.depth > $1.depth }, { $0.width > $1.width },
        ]
        return orders.contains { order in
            // The gap is between parts, not at the plate's edge.
            var free = [Box(x: 0, y: 0, width: bed.width + gap, depth: bed.depth + gap)]
            for part in parts.sorted(by: order) {
                var best: (box: Box, left: Double)?
                for place in free {
                    for turned in bed.turns ? [false, true] : [false] {
                        let width = (turned ? part.depth : part.width) + gap, depth = (turned ? part.width : part.depth) + gap
                        guard width <= place.width + 1e-6, depth <= place.depth + 1e-6 else { continue }
                        let left = min(place.width - width, place.depth - depth)
                        if best.map({ left < $0.left }) ?? true { best = (Box(x: place.x, y: place.y, width: width, depth: depth), left) }
                    }
                }
                guard let box = best?.box else { return false }
                var split: [Box] = []
                for place in free {
                    guard box.x < place.x + place.width, box.x + box.width > place.x, box.y < place.y + place.depth, box.y + box.depth > place.y else {
                        split.append(place)
                        continue
                    }
                    if box.x > place.x { split.append(Box(x: place.x, y: place.y, width: box.x - place.x, depth: place.depth)) }
                    let right = place.x + place.width - box.x - box.width
                    if right > 0 { split.append(Box(x: box.x + box.width, y: place.y, width: right, depth: place.depth)) }
                    if box.y > place.y { split.append(Box(x: place.x, y: place.y, width: place.width, depth: box.y - place.y)) }
                    let back = place.y + place.depth - box.y - box.depth
                    if back > 0 { split.append(Box(x: place.x, y: box.y + box.depth, width: place.width, depth: back)) }
                }
                free = split.enumerated().filter { index, place in
                    !split.enumerated().contains { other, larger in other != index && larger.holds(place) && (!place.holds(larger) || other < index) }
                }.map(\.element)
            }
            return true
        }
    }
}

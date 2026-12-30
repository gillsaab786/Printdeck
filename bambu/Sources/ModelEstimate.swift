import Foundation

/// The presets an estimate was made with.
public struct PrintSettings: Codable, Hashable, Sendable {
    public var printer: String
    public var process: String
    public var filament: String
    public var plate: String

    public init(printer: String, process: String, filament: String, plate: String) {
        self.printer = printer
        self.process = process
        self.filament = filament
        self.plate = plate
    }

    /// "Bambu PETG Basic" of "Bambu PETG Basic @BBL A1".
    static func short(_ preset: String) -> String {
        preset.components(separatedBy: " @").first ?? preset
    }
}

/// What slicing a model alone told.
public enum EstimateResult: Sendable {
    case found(seconds: Int, grams: Double, meters: Double)
    case problem(String)
    case cancelled
}

/// What printing a model by itself takes, or why that is not known, with the settings it was sliced with.
struct ModelEstimate: Codable, Equatable {
    var settings: PrintSettings
    var minutes: Int?
    var grams: Double?
    var meters: Double?
    var problem: String?

    /// "1h 12m · 34 g · 11.4 m"
    var text: String? {
        guard let minutes, let grams, let meters else { return problem }
        return [PrintTime.text(minutes), Self.weight(grams), Self.length(meters)].joined(separator: " · ")
    }

    static func weight(_ grams: Double) -> String { grams < 10 ? String(format: "%.1f g", grams) : "\(Int(grams.rounded())) g" }
    static func length(_ meters: Double) -> String { String(format: meters < 100 ? "%.1f m" : "%.0f m", meters) }

    /// All of them printed one by one; how many are known, of the settings asked for.
    static func total(_ models: [SavedModel], _ settings: PrintSettings) -> (known: Int, minutes: Int, grams: Double, meters: Double) {
        models.compactMap(\.estimate).filter { $0.settings == settings && $0.minutes != nil }
            .reduce((0, 0, 0, 0)) { ($0.0 + 1, $0.1 + ($1.minutes ?? 0), $0.2 + ($1.grams ?? 0), $0.3 + ($1.meters ?? 0)) }
    }
}

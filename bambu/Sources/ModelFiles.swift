// From Madake Slicer (AGPL-3.0): temporary files and the BBL machine presets.

import Foundation

final class ModelFile: Equatable, Sendable {
    let url: URL
    private let cleanup: URL?

    init(_ url: URL, cleanup: URL? = nil) {
        self.url = url
        self.cleanup = cleanup
    }

    static func == (lhs: ModelFile, rhs: ModelFile) -> Bool { lhs.url == rhs.url }

    static func temporary(named name: String) throws -> ModelFile {
        let files = FileManager.default
        let folder = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try files.createDirectory(at: folder, withIntermediateDirectories: false)
        return ModelFile(folder.appendingPathComponent(name), cleanup: folder)
    }

    deinit {
        if let cleanup { try? FileManager.default.removeItem(at: cleanup) }
    }
}

struct GeometryMachine: Identifiable, Sendable {
    let name: String
    let printer_model: String
    let nozzle_diameter: [String]
    let default_print_profile: String
    let default_filament_profile: [String]

    private struct Preset: Decodable {
        let name: String
        let printer_model: String?
        let nozzle_diameter: [String]?
        let default_print_profile: String?
        let default_filament_profile: [String]?
        let inherits: String?

        init(from decoder: Decoder) throws {
            let fields = try decoder.container(keyedBy: CodingKeys.self)
            name = try fields.decode(String.self, forKey: .name)
            printer_model = try fields.decodeIfPresent(String.self, forKey: .printer_model)
            nozzle_diameter = try? fields.decode([String].self, forKey: .nozzle_diameter)
            default_print_profile = try fields.decodeIfPresent(String.self, forKey: .default_print_profile)
            default_filament_profile = try fields.decodeIfPresent([String].self, forKey: .default_filament_profile)
            inherits = try fields.decodeIfPresent(String.self, forKey: .inherits)
        }

        private enum CodingKeys: String, CodingKey {
            case name, printer_model, nozzle_diameter, default_print_profile, default_filament_profile, inherits
        }
    }

    var id: String { name }
    var title: String {
        let model = printer_model.replacingOccurrences(of: "Bambu Lab ", with: "")
        let diameters = nozzle_diameter.allSatisfy { $0 == nozzle_diameter[0] }
            ? nozzle_diameter[0] : nozzle_diameter.joined(separator: " / ")
        return "\(model) · \(diameters) mm"
    }

    static let all: [Self] = {
        guard let machineRoot = Bundle.main.resourceURL?
                  .appendingPathComponent("orca/resources/profiles/BBL/machine", isDirectory: true),
              let urls = try? FileManager.default.contentsOfDirectory(at: machineRoot, includingPropertiesForKeys: nil)
        else { return [] }
        var entries: [String: Preset] = [:]
        for url in urls where url.pathExtension == "json" {
            guard let data = try? Data(contentsOf: url),
                  let entry = try? JSONDecoder().decode(Preset.self, from: data) else { continue }
            entries[entry.name] = entry
        }

        return entries.values.compactMap { entry -> Self? in
            guard let model = entry.printer_model, let nozzle = entry.nozzle_diameter, !nozzle.isEmpty else { return nil }
            var process = entry.default_print_profile
            var filament = entry.default_filament_profile
            var parent = entry.inherits
            var visited: Set<String> = [entry.name]
            while process == nil || filament == nil {
                guard let name = parent, visited.insert(name).inserted, let inherited = entries[name] else { break }
                process = process ?? inherited.default_print_profile
                filament = filament ?? inherited.default_filament_profile
                parent = inherited.inherits
            }
            guard let process, !process.isEmpty, let filament, !filament.isEmpty else { return nil }
            return Self(name: entry.name, printer_model: model, nozzle_diameter: nozzle,
                        default_print_profile: process, default_filament_profile: filament)
        }.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }()
}

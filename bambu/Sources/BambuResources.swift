import Foundation

/// The files the printer screens read, which the app target copies into its bundle (project.yml).
enum BambuResources {
    static var certificateAuthority: URL? {
        Bundle.main.url(forResource: "BambuPrinterCA", withExtension: "pem", subdirectory: "Bambu")
    }

    fileprivate static let strings: [String: String] = {
        guard let url = Bundle.main.url(forResource: "Strings", withExtension: "json", subdirectory: "Bambu"),
              let data = try? Data(contentsOf: url) else { return [:] }
        return (try? JSONDecoder().decode([String: String].self, from: data)) ?? [:]
    }()
}

/// Madake Slicer's texts are keyed by their Dutch originals; the app shows the English ones.
func L(_ key: String) -> String {
    BambuResources.strings[key] ?? key
}

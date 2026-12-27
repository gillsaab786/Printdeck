import AppIntents
import Foundation

/// Pause and Resume on the Live Activity. iOS runs it in the app, whose hub sends the command
/// to the printer. Compiled into the app target and the widget extension.
struct PrintControlIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Pause or resume the print"
    static let isDiscoverable = false
    /// Not from a locked phone in someone else's hands.
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @Parameter(title: "Resume")
    var resume: Bool

    init() {}

    init(resume: Bool) {
        self.resume = resume
    }

    func perform() async throws -> some IntentResult {
        // The name BambuHub listens for (bambu/Sources/BambuHub.swift).
        NotificationCenter.default.post(name: Notification.Name("PrintDeckControl"), object: nil, userInfo: ["resume": resume])
        // Time for a fresh start of the app to reach the printer before iOS suspends it again.
        try? await Task.sleep(for: .seconds(4))
        return .result()
    }
}

import CoreConcurrency

/// The upstream app reports pages and crashes to Firebase. This one reports nothing to anyone;
/// the type stays so that its callers need no change.
@MainActor
final class Telemetry {
    func follow(_ allowed: AsyncStream<Bool?>, _ scope: AppScope) {}

    func screen(_ name: String) {}

    static func start() -> Telemetry { Telemetry() }
}

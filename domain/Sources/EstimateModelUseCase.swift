import CoreModel
import SlicingAPI
import StorageAPI

/// PrintDeck: what printing a model by itself takes, found by slicing it alone in the middle of an
/// empty plate. The user's plate, its objects and its result stay as they are.
public final class EstimateModelUseCase: Sendable {
    public struct Estimate: Hashable, Sendable {
        public var seconds: Int64
        public var grams: Double
        public var meters: Double
    }

    public enum Outcome: Hashable, Sendable {
        case estimate(Estimate)
        /// As it was drawn it reaches past the plate or the print height.
        case tooBig
        case failed
        case cancelled
    }

    private let inspectModel: InspectModelUseCase
    private let sliceModel: SliceModelUseCase
    private let sceneFiles: any SceneFiles

    public init(inspectModel: InspectModelUseCase, sliceModel: SliceModelUseCase, sceneFiles: any SceneFiles) {
        self.inspectModel = inspectModel
        self.sliceModel = sliceModel
        self.sceneFiles = sceneFiles
    }

    /// [output] is a file for the G-code, which the caller deletes. Cancelling the task stops the slice.
    public func callAsFunction(
        _ file: ModelPath,
        jobId: SliceJobId,
        output: OutputPath,
        profiles: SlicingProfileSelection,
        progress: @escaping @Sendable (Double) -> Void
    ) async -> Outcome {
        let source = ModelSource.localFile(.init(path: file))
        let mesh = sceneFiles.newObjectMesh()
        defer { sceneFiles.deleteObjectMesh(mesh: mesh) }
        guard case .success(let inspected) = await inspectModel(source, profiles, mesh, []) else {
            return Task.isCancelled ? .cancelled : .failed
        }
        if Task.isCancelled { return .cancelled }
        guard inspected.inspection.fit == .inside else { return .tooBig }
        let request = SliceRequest(
            jobId: jobId,
            objects: [PlacedModel(model: source, mesh: mesh, instances: [PlacedInstance(placement: inspected.inspection.placement)])],
            output: output,
            printerProfile: profiles.printer,
            filamentProfile: profiles.filament,
            filamentProfiles: profiles.allFilaments,
            processProfile: profiles.process
        )
        switch await sliceModel(request, { progress(Double($0.fraction)) }) {
        case .success(let sliced):
            let used = sliced.statistics.filaments.reduce(FilamentAmount.none) { $0 + $1.model + $1.support + $1.flushed + $1.wipeTower }
            let meters = used.meters > 0 ? used.meters : sliced.statistics.filamentMillimeters / 1000
            return .estimate(Estimate(seconds: sliced.statistics.estimatedPrintTimeSeconds, grams: used.grams, meters: meters))
        case .cancelled: return .cancelled
        case .failure: return Task.isCancelled ? .cancelled : .failed
        }
    }
}

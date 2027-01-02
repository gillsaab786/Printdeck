import CoreModel
import SlicingAPI
import StorageAPI

/// PrintDeck: whether models fit on one plate side by side, found by having the slicer arrange them
/// on an empty one as it does before it slices them. The user's plate stays as it is.
public final class FitTogetherUseCase: Sendable {
    private let inspectModel: InspectModelUseCase
    private let placeModels: PlaceModelsUseCase
    private let sceneFiles: any SceneFiles

    public init(inspectModel: InspectModelUseCase, placeModels: PlaceModelsUseCase, sceneFiles: any SceneFiles) {
        self.inspectModel = inspectModel
        self.placeModels = placeModels
        self.sceneFiles = sceneFiles
    }

    /// The size of a model as it was drawn; null when it cannot be read. [look] gets the file of its
    /// triangles, which goes afterwards.
    public func size(_ file: ModelPath, profiles: SlicingProfileSelection, look: (ScenePath) -> Void = { _ in }) async -> ModelDimensions? {
        let mesh = sceneFiles.newObjectMesh()
        defer { sceneFiles.deleteObjectMesh(mesh: mesh) }
        guard case .success(let found) = await inspectModel(.localFile(.init(path: file)), profiles, mesh, []) else { return nil }
        look(mesh)
        return found.inspection.dimensions
    }

    /// Null when it was not found out: a file that cannot be read, or a cancelled task.
    public func callAsFunction(
        _ files: [ModelPath], profiles: SlicingProfileSelection, settings: ArrangeSettings, plateSettings: [ModelSettings]
    ) async -> Bool? {
        var plate: [PlacedModel] = []
        defer { plate.forEach { sceneFiles.deleteObjectMesh(mesh: $0.mesh) } }
        for file in files {
            if Task.isCancelled { return nil }
            let source = ModelSource.localFile(.init(path: file))
            let mesh = sceneFiles.newObjectMesh()
            guard case .success(let found) = await inspectModel(source, profiles, mesh, plate) else {
                sceneFiles.deleteObjectMesh(mesh: mesh)
                return nil
            }
            plate.append(PlacedModel(model: source, mesh: mesh, instances: [PlacedInstance(placement: found.inspection.placement)]))
        }
        if Task.isCancelled { return nil }
        let arrange = PlateManipulation.arrangePlate(PlateManipulation.ArrangePlate(settings: settings, plateSettings: plateSettings))
        guard case .success(let placed) = await placeModels(plate, profiles, arrange), !Task.isCancelled else { return nil }
        // What finds no room is put beside the plate.
        return placed.inspections.count == files.count && placed.inspections.allSatisfy { copies in copies.allSatisfy { $0.fit == .inside } }
    }
}

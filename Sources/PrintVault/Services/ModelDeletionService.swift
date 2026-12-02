import Foundation
import SwiftData
import os

public enum ModelDeletionService {
    private static let logger = Logger(subsystem: "com.printvault.PrintVault", category: "ModelDeletion")

    public typealias TrashHandler = @Sendable (URL) throws -> Void

    public nonisolated static let defaultTrashHandler: TrashHandler = { url in
        try FileManager.default.trashItem(at: url, resultingItemURL: nil)
    }

    private struct FileDeletionSnapshot: Sendable {
        let filePath: String
        let fileName: String
        let fileURL: URL
    }

    private struct TrashOutcome: Sendable {
        let trashedPaths: Set<String>
        let missingPaths: Set<String>
        let failures: [ModelDeletionFailure]
    }

    @MainActor
    public static func delete(
        _ request: ModelDeletionRequest,
        context: ModelContext,
        trashHandler: @escaping TrashHandler = defaultTrashHandler
    ) async -> ModelDeletionResult {
        await delete(
            items: request.items,
            context: context,
            trashHandler: trashHandler
        )
    }

    @MainActor
    public static func delete(
        items: [PrintFileItem],
        context: ModelContext,
        trashHandler: @escaping TrashHandler = defaultTrashHandler
    ) async -> ModelDeletionResult {
        let uniqueItems = ModelDeletionRequest.deduplicated(items)
        guard !uniqueItems.isEmpty else {
            return ModelDeletionResult(
                deletedPaths: [],
                trashedFileCount: 0,
                alreadyMissingFileCount: 0,
                failures: [],
                saveErrorDescription: nil
            )
        }

        let snapshots = uniqueItems.map {
            FileDeletionSnapshot(
                filePath: $0.filePath,
                fileName: $0.fileName,
                fileURL: $0.fileURL
            )
        }
        let outcome = await Self.trashSnapshots(snapshots, trashHandler: trashHandler)

        let removablePaths = outcome.trashedPaths.union(outcome.missingPaths)
        for item in uniqueItems where removablePaths.contains(item.filePath) {
            context.delete(item)
        }

        var saveErrorDescription: String?
        if !removablePaths.isEmpty {
            do {
                try context.save()
            } catch {
                logger.error("Failed to save SwiftData context after trashing models: \(error.localizedDescription, privacy: .public)")
                saveErrorDescription = error.localizedDescription
            }
        }

        return ModelDeletionResult(
            deletedPaths: removablePaths,
            trashedFileCount: outcome.trashedPaths.count,
            alreadyMissingFileCount: outcome.missingPaths.count,
            failures: outcome.failures,
            saveErrorDescription: saveErrorDescription
        )
    }

    private nonisolated static func trashSnapshots(
        _ snapshots: [FileDeletionSnapshot],
        trashHandler: TrashHandler
    ) async -> TrashOutcome {
        var trashedPaths = Set<String>()
        var missingPaths = Set<String>()
        var failures: [ModelDeletionFailure] = []
        let fileManager = FileManager.default

        for snapshot in snapshots {
            if Task.isCancelled { break }
            if fileManager.fileExists(atPath: snapshot.filePath) {
                do {
                    try trashHandler(snapshot.fileURL)
                    trashedPaths.insert(snapshot.filePath)
                } catch {
                    logger.error("Failed to move \(snapshot.filePath, privacy: .public) to Trash: \(error.localizedDescription, privacy: .public)")
                    failures.append(
                        ModelDeletionFailure(
                            filePath: snapshot.filePath,
                            fileName: snapshot.fileName,
                            errorDescription: error.localizedDescription
                        )
                    )
                }
            } else {
                missingPaths.insert(snapshot.filePath)
            }
        }

        return TrashOutcome(
            trashedPaths: trashedPaths,
            missingPaths: missingPaths,
            failures: failures
        )
    }
}

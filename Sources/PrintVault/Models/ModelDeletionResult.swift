import Foundation

public struct ModelDeletionResult: Sendable, Equatable {
    public let deletedPaths: Set<String>
    public let trashedFileCount: Int
    public let alreadyMissingFileCount: Int
    public let failures: [ModelDeletionFailure]
    public let saveErrorDescription: String?

    public init(
        deletedPaths: Set<String>,
        trashedFileCount: Int,
        alreadyMissingFileCount: Int,
        failures: [ModelDeletionFailure],
        saveErrorDescription: String?
    ) {
        self.deletedPaths = deletedPaths
        self.trashedFileCount = trashedFileCount
        self.alreadyMissingFileCount = alreadyMissingFileCount
        self.failures = failures
        self.saveErrorDescription = saveErrorDescription
    }

    public var deletedCount: Int {
        deletedPaths.count
    }

    public var hasFailures: Bool {
        !failures.isEmpty || saveErrorDescription != nil
    }

    public var statusSummary: LocalizedStringResource {
        if !failures.isEmpty {
            if deletedCount > 0 {
                return "Deleted ^[\(deletedCount) model](inflect: true); ^[\(failures.count) file](inflect: true) could not be moved to Trash."
            }
            return "Could not move ^[\(failures.count) file](inflect: true) to Trash."
        }
        if let saveErrorDescription {
            return "Moved files to Trash, but failed to save library: \(saveErrorDescription)"
        }
        if trashedFileCount > 0 && alreadyMissingFileCount > 0 {
            return "Moved ^[\(trashedFileCount) file](inflect: true) to Trash and removed \(alreadyMissingFileCount) missing from library."
        }
        if trashedFileCount > 0 {
            return "Moved ^[\(trashedFileCount) model](inflect: true) to Trash."
        }
        return "Removed ^[\(alreadyMissingFileCount) missing model](inflect: true) from library."
    }

    public var failureAlertMessage: LocalizedStringResource? {
        guard hasFailures else { return nil }
        let previewList = failures.prefix(5)
            .map { "• \($0.fileName): \($0.errorDescription)" }
            .joined(separator: "\n")
        let remainingCount = max(0, failures.count - 5)

        switch (failures.isEmpty, remainingCount > 0, saveErrorDescription) {
        case (false, true, let saveError?):
            return "\(previewList)\n• …and ^[\(remainingCount) more file](inflect: true).\nLibrary save error: \(saveError)"
        case (false, true, nil):
            return "\(previewList)\n• …and ^[\(remainingCount) more file](inflect: true)."
        case (false, false, let saveError?):
            return "\(previewList)\nLibrary save error: \(saveError)"
        case (false, false, nil):
            return "\(previewList)"
        case (true, _, let saveError?):
            return "Library save error: \(saveError)"
        case (true, _, nil):
            return nil
        }
    }
}

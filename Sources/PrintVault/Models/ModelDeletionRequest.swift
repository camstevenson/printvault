import Foundation

@MainActor
public struct ModelDeletionRequest: Identifiable {
    public let id = UUID()
    public let scope: ModelDeletionScope
    public let items: [PrintFileItem]
    public let existingOnDiskCount: Int
    public let existingOnDiskTotalSize: Int64
    public let totalFileSize: Int64

    private init(scope: ModelDeletionScope, items: [PrintFileItem]) {
        self.scope = scope
        self.items = items

        var onDiskCount = 0
        var onDiskSize: Int64 = 0
        var totalSize: Int64 = 0
        for item in items {
            totalSize += item.fileSize
            if item.fileExistsOnDisk {
                onDiskCount += 1
                onDiskSize += item.fileSize
            }
        }
        self.existingOnDiskCount = onDiskCount
        self.existingOnDiskTotalSize = onDiskSize
        self.totalFileSize = totalSize
    }

    public static func single(_ item: PrintFileItem) -> ModelDeletionRequest {
        ModelDeletionRequest(scope: .single, items: [item])
    }

    public static func group(_ group: ModelGroup) -> ModelDeletionRequest? {
        Self.group(title: group.title, items: group.items)
    }

    public static func group(title: String, items: [PrintFileItem]) -> ModelDeletionRequest? {
        let unique = deduplicated(items)
        guard !unique.isEmpty else { return nil }
        return ModelDeletionRequest(scope: .group(title: title), items: unique)
    }

    public static func items(_ items: [PrintFileItem]) -> ModelDeletionRequest? {
        let unique = deduplicated(items)
        guard !unique.isEmpty else { return nil }
        if unique.count == 1 {
            return ModelDeletionRequest(scope: .single, items: unique)
        }
        return ModelDeletionRequest(scope: .multiple, items: unique)
    }

    public static func deduplicated(_ items: [PrintFileItem]) -> [PrintFileItem] {
        var seenPaths = Set<String>()
        var result: [PrintFileItem] = []
        result.reserveCapacity(items.count)
        for item in items where seenPaths.insert(item.filePath).inserted {
            result.append(item)
        }
        return result
    }

    public var itemCount: Int {
        items.count
    }

    public var formattedTotalFileSize: String {
        ByteCountFormatter.string(fromByteCount: totalFileSize, countStyle: .file)
    }

    public var formattedExistingOnDiskSize: String {
        ByteCountFormatter.string(fromByteCount: existingOnDiskTotalSize, countStyle: .file)
    }

    public var alertTitle: LocalizedStringResource {
        switch scope {
        case .single:
            let name = items.first?.displayTitle ?? String(localized: "Model")
            return "Delete “\(name)”?"
        case .group(let title):
            return "Delete Group “\(title)” (^[\(items.count) Model](inflect: true))?"
        case .multiple:
            return "Delete ^[\(items.count) Model](inflect: true)?"
        }
    }

    public var confirmButtonTitle: LocalizedStringResource {
        guard existingOnDiskCount > 0 else {
            return items.count == 1
                ? "Remove Missing Entry"
                : "Remove ^[\(items.count) Missing Entry](inflect: true)"
        }

        switch scope {
        case .single:
            return "Move to Trash"
        case .group, .multiple:
            if existingOnDiskCount == items.count {
                return "Move ^[\(existingOnDiskCount) File](inflect: true) to Trash"
            }
            return "Move ^[\(existingOnDiskCount) Existing File](inflect: true) to Trash"
        }
    }

    public var alertMessage: LocalizedStringResource {
        switch scope {
        case .single:
            let item = items[0]
            if existingOnDiskCount > 0 {
                return "“\(item.fileName)” (\(item.formattedFileSize)) will be moved to the Trash and removed from PrintVault."
            }
            return "“\(item.fileName)” is already missing on disk and will be removed from PrintVault."

        case .group(let title):
            if existingOnDiskCount == 0 {
                return "All \(items.count) model files in “\(title)” are already missing on disk and will be removed from PrintVault."
            }
            if existingOnDiskCount == items.count {
                return "All \(items.count) model files (\(formattedTotalFileSize)) in “\(title)” will be moved to the Trash and removed from PrintVault."
            }
            return "\(existingOnDiskCount) of \(items.count) model files in “\(title)” exist on disk (\(formattedExistingOnDiskSize)). Those files will be moved to the Trash and all \(items.count) entries will be removed from PrintVault."

        case .multiple:
            if existingOnDiskCount == 0 {
                return "All \(items.count) selected files are already missing on disk and will be removed from PrintVault."
            }
            if existingOnDiskCount == items.count {
                return "These \(items.count) model files (\(formattedTotalFileSize)) will be moved to the Trash and removed from PrintVault."
            }
            return "\(existingOnDiskCount) of \(items.count) selected files exist on disk (\(formattedExistingOnDiskSize)). Those files will be moved to the Trash and all \(items.count) entries will be removed from PrintVault."
        }
    }
}

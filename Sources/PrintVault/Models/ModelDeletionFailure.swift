import Foundation

public struct ModelDeletionFailure: Sendable, Equatable, Identifiable {
    public var id: String { filePath }
    public let filePath: String
    public let fileName: String
    public let errorDescription: String

    public init(filePath: String, fileName: String, errorDescription: String) {
        self.filePath = filePath
        self.fileName = fileName
        self.errorDescription = errorDescription
    }
}

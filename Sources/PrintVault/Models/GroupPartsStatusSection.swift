import Foundation

/// A print-status bucket of parts inside a multi-part model group.
public struct GroupPartsStatusSection: Identifiable {
    public let status: PrintStatus
    public let items: [PrintFileItem]

    public var id: PrintStatus { status }

    public init(status: PrintStatus, items: [PrintFileItem]) {
        self.status = status
        self.items = items
    }
}

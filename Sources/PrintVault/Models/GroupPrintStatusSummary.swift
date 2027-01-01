import Foundation

/// Aggregated print-status counts and progress metrics for a multi-part model group.
public struct GroupPrintStatusSummary: Equatable, Sendable {
    public let totalCount: Int
    public let printedCount: Int
    public let queuedCount: Int
    public let failedCount: Int
    public let unprintedCount: Int

    public init(
        totalCount: Int,
        printedCount: Int,
        queuedCount: Int,
        failedCount: Int,
        unprintedCount: Int
    ) {
        self.totalCount = totalCount
        self.printedCount = printedCount
        self.queuedCount = queuedCount
        self.failedCount = failedCount
        self.unprintedCount = unprintedCount
    }

    public init(items: [PrintFileItem]) {
        var printed = 0
        var queued = 0
        var failed = 0
        var unprinted = 0
        for item in items {
            switch item.printStatus {
            case .printed: printed += 1
            case .queued: queued += 1
            case .failed: failed += 1
            case .unprinted: unprinted += 1
            }
        }
        self.init(
            totalCount: items.count,
            printedCount: printed,
            queuedCount: queued,
            failedCount: failed,
            unprintedCount: unprinted
        )
    }

    public var hasAnyProgress: Bool {
        printedCount > 0 || queuedCount > 0 || failedCount > 0
    }

    public var isFullyPrinted: Bool {
        totalCount > 0 && printedCount == totalCount
    }

    public var remainingToSliceCount: Int {
        unprintedCount + failedCount
    }

    public var printedFraction: Double {
        guard totalCount > 0 else { return 0 }
        return Double(printedCount) / Double(totalCount)
    }

    public var queuedFraction: Double {
        guard totalCount > 0 else { return 0 }
        return Double(queuedCount) / Double(totalCount)
    }

    public var failedFraction: Double {
        guard totalCount > 0 else { return 0 }
        return Double(failedCount) / Double(totalCount)
    }

    /// Sort rank used when sorting groups alongside single items by print status.
    public var workflowSortRank: Int {
        if unprintedCount > 0 { return PrintStatus.unprinted.unprintedFirstRank }
        if failedCount > 0 { return PrintStatus.failed.unprintedFirstRank }
        if queuedCount > 0 { return PrintStatus.queued.unprintedFirstRank }
        return PrintStatus.printed.unprintedFirstRank
    }

    /// Representative status used for compact badges and table cells.
    public var dominantStatus: PrintStatus {
        if printedCount > 0 { return .printed }
        if queuedCount > 0 { return .queued }
        if failedCount > 0 { return .failed }
        return .unprinted
    }

    /// Compact summary label for cards and table rows (e.g. "5/28 printed" or "2 in queue").
    public var compactLabel: String {
        if isFullyPrinted {
            return "All printed"
        }
        if printedCount > 0 {
            return "\(printedCount)/\(totalCount) printed"
        }
        if queuedCount > 0 {
            return "\(queuedCount)/\(totalCount) in queue"
        }
        if failedCount > 0 {
            return "\(failedCount) needs fix"
        }
        return "Unprinted"
    }

    /// Detailed breakdown suitable for tooltips and accessibility labels.
    public var accessibilityDescription: String {
        var parts: [String] = []
        if printedCount > 0 { parts.append("\(printedCount) printed") }
        if queuedCount > 0 { parts.append("\(queuedCount) in queue") }
        if failedCount > 0 { parts.append("\(failedCount) needs fix") }
        if unprintedCount > 0 { parts.append("\(unprintedCount) unprinted") }
        if parts.isEmpty { return "No parts" }
        return parts.joined(separator: ", ")
    }
}

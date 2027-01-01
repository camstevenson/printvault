import Foundation

/// Sort order for parts listed inside the inspector's multi-part group switcher.
public enum GroupPartsSortOrder: String, CaseIterable, Identifiable, Sendable {
    case unprintedFirst = "unprintedFirst"
    case pendingFirst = "pendingFirst"
    case defaultOrder = "defaultOrder"
    case name = "name"
    case fileSizeDescending = "fileSizeDescending"

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .unprintedFirst: return "Unprinted First"
        case .pendingFirst: return "In Queue First"
        case .defaultOrder: return "Default Order"
        case .name: return "Name (A–Z)"
        case .fileSizeDescending: return "Size (Largest)"
        }
    }

    public var shortLabel: String {
        switch self {
        case .unprintedFirst: return "Unprinted"
        case .pendingFirst: return "In Queue"
        case .defaultOrder: return "Default"
        case .name: return "Name"
        case .fileSizeDescending: return "Size"
        }
    }

    /// Whether this sort mode groups rows under print-status section headers.
    public var groupsByStatus: Bool {
        switch self {
        case .unprintedFirst, .pendingFirst:
            return true
        case .defaultOrder, .name, .fileSizeDescending:
            return false
        }
    }

    /// Returns a copy of `items` sorted according to this order, using original index as a stable tie-breaker.
    public func sort(_ items: [PrintFileItem]) -> [PrintFileItem] {
        guard items.count > 1 else { return items }
        switch self {
        case .defaultOrder:
            return items
        case .unprintedFirst:
            return items.enumerated().sorted { lhs, rhs in
                let leftRank = lhs.element.printStatus.unprintedFirstRank
                let rightRank = rhs.element.printStatus.unprintedFirstRank
                if leftRank != rightRank { return leftRank < rightRank }
                return lhs.offset < rhs.offset
            }.map(\.element)
        case .pendingFirst:
            return items.enumerated().sorted { lhs, rhs in
                let leftRank = lhs.element.printStatus.pendingFirstRank
                let rightRank = rhs.element.printStatus.pendingFirstRank
                if leftRank != rightRank { return leftRank < rightRank }
                return lhs.offset < rhs.offset
            }.map(\.element)
        case .name:
            return items.sorted { lhs, rhs in
                let cmp = lhs.displayTitle.localizedStandardCompare(rhs.displayTitle)
                if cmp != .orderedSame { return cmp == .orderedAscending }
                return lhs.fileName.localizedStandardCompare(rhs.fileName) == .orderedAscending
            }
        case .fileSizeDescending:
            return items.sorted { lhs, rhs in
                if lhs.fileSize != rhs.fileSize { return lhs.fileSize > rhs.fileSize }
                return lhs.displayTitle.localizedStandardCompare(rhs.displayTitle) == .orderedAscending
            }
        }
    }

    /// Groups sorted items into non-empty status sections when `groupsByStatus` is true.
    public func statusSections(from items: [PrintFileItem]) -> [GroupPartsStatusSection] {
        let ordered = sort(items)
        let statusOrder: [PrintStatus] = switch self {
        case .pendingFirst:
            [.queued, .failed, .unprinted, .printed]
        case .unprintedFirst, .defaultOrder, .name, .fileSizeDescending:
            [.unprinted, .failed, .queued, .printed]
        }

        var buckets: [PrintStatus: [PrintFileItem]] = [:]
        for item in ordered {
            buckets[item.printStatus, default: []].append(item)
        }

        return statusOrder.compactMap { status in
            guard let sectionItems = buckets[status], !sectionItems.isEmpty else { return nil }
            return GroupPartsStatusSection(status: status, items: sectionItems)
        }
    }
}

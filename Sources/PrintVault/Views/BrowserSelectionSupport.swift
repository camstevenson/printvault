import AppKit
import SwiftUI

// MARK: - Browser Selection & Spatial Navigation Model

enum BrowserNavigationDirection: Sendable {
    case up
    case down
    case left
    case right
}

struct VisibleBrowserEntry: Identifiable, Equatable, Sendable {
    let id: String
    let itemPaths: [String]
    let primaryItemPath: String
    let groupID: String?

    static func single(filePath: String) -> VisibleBrowserEntry {
        VisibleBrowserEntry(
            id: "single:\(filePath)",
            itemPaths: [filePath],
            primaryItemPath: filePath,
            groupID: nil
        )
    }

    static func group(id: String, itemPaths: [String], primaryItemPath: String) -> VisibleBrowserEntry {
        VisibleBrowserEntry(
            id: id,
            itemPaths: itemPaths,
            primaryItemPath: primaryItemPath,
            groupID: id
        )
    }
}

struct GridScrollMetrics: Equatable, Sendable {
    var visibleTop: CGFloat = 0
    var viewportHeight: CGFloat = 0
    var contentHeight: CGFloat = 0
}

struct BrowserSelectionState: Equatable, Sendable {
    var selectedItemPaths: Set<String> = []
    var primarySelectedPath: String?
    var selectedGroupID: String?
    var anchorEntryID: String?

    var isEmpty: Bool {
        selectedItemPaths.isEmpty && selectedGroupID == nil
    }
}

enum BrowserSelectionLogic {
    static func gridColumnCount(
        containerWidth: CGFloat,
        horizontalPadding: CGFloat = 14,
        minItemWidth: CGFloat = 205,
        spacing: CGFloat = 14
    ) -> Int {
        let innerWidth = max(0, containerWidth - horizontalPadding * 2)
        guard innerWidth >= minItemWidth else { return 1 }
        return max(1, Int((innerWidth + spacing) / (minItemWidth + spacing)))
    }

    static func focusedEntryIndex(
        in entries: [VisibleBrowserEntry],
        state: BrowserSelectionState
    ) -> Int? {
        if let gid = state.selectedGroupID,
           let idx = entries.firstIndex(where: { $0.groupID == gid }) {
            return idx
        }
        if let primary = state.primarySelectedPath,
           let idx = entries.firstIndex(where: { $0.primaryItemPath == primary || $0.itemPaths.contains(primary) }) {
            return idx
        }
        if !state.selectedItemPaths.isEmpty,
           let idx = entries.firstIndex(where: { entry in
               entry.itemPaths.contains(where: { state.selectedItemPaths.contains($0) })
           }) {
            return idx
        }
        return nil
    }

    static func select(
        entryIndex: Int,
        in entries: [VisibleBrowserEntry],
        current: BrowserSelectionState,
        isCommand: Bool,
        isShift: Bool
    ) -> BrowserSelectionState {
        guard entries.indices.contains(entryIndex) else { return current }
        let target = entries[entryIndex]
        var next = current

        if isShift {
            let anchorIdx: Int = {
                if let anchorID = current.anchorEntryID,
                   let idx = entries.firstIndex(where: { $0.id == anchorID }) {
                    return idx
                }
                return focusedEntryIndex(in: entries, state: current) ?? entryIndex
            }()

            let lo = min(anchorIdx, entryIndex)
            let hi = max(anchorIdx, entryIndex)

            if lo == hi {
                return selectSingleEntry(target, anchorID: target.id)
            }

            var paths = Set<String>()
            for idx in lo...hi {
                paths.formUnion(entries[idx].itemPaths)
            }
            next.selectedGroupID = nil
            next.selectedItemPaths = paths
            next.primarySelectedPath = target.primaryItemPath
            next.anchorEntryID = entries[anchorIdx].id
            return next
        }

        if isCommand {
            if let prevGID = next.selectedGroupID,
               let prevGroupEntry = entries.first(where: { $0.groupID == prevGID }) {
                next.selectedItemPaths.formUnion(prevGroupEntry.itemPaths)
                next.selectedGroupID = nil
            }

            let targetPathSet = Set(target.itemPaths)
            if targetPathSet.isSubset(of: next.selectedItemPaths) {
                next.selectedItemPaths.subtract(targetPathSet)
                if let primary = next.primarySelectedPath, targetPathSet.contains(primary) {
                    next.primarySelectedPath = firstSelectedPath(in: entries, selectedPaths: next.selectedItemPaths)
                }
            } else {
                next.selectedItemPaths.formUnion(targetPathSet)
                next.primarySelectedPath = target.primaryItemPath
            }
            next.anchorEntryID = target.id
            return next
        }

        return selectSingleEntry(target, anchorID: target.id)
    }

    static func move(
        direction: BrowserNavigationDirection,
        in entries: [VisibleBrowserEntry],
        current: BrowserSelectionState,
        columnCount: Int,
        extendSelection: Bool
    ) -> (state: BrowserSelectionState, targetEntryID: String, targetIndex: Int)? {
        guard !entries.isEmpty else { return nil }
        let cols = max(1, columnCount)

        guard let currentIdx = focusedEntryIndex(in: entries, state: current) else {
            let initialIdx = (direction == .left || direction == .up) ? entries.count - 1 : 0
            let nextState = selectSingleEntry(entries[initialIdx], anchorID: entries[initialIdx].id)
            return (nextState, entries[initialIdx].id, initialIdx)
        }

        let targetIdx: Int
        switch direction {
        case .left:
            targetIdx = max(0, currentIdx - 1)
        case .right:
            targetIdx = min(entries.count - 1, currentIdx + 1)
        case .up:
            targetIdx = currentIdx >= cols ? currentIdx - cols : currentIdx
        case .down:
            if currentIdx + cols < entries.count {
                targetIdx = currentIdx + cols
            } else {
                let currentRow = currentIdx / cols
                let lastRow = (entries.count - 1) / cols
                targetIdx = currentRow < lastRow ? entries.count - 1 : currentIdx
            }
        }

        let nextState = select(
            entryIndex: targetIdx,
            in: entries,
            current: current,
            isCommand: false,
            isShift: extendSelection
        )
        return (nextState, entries[targetIdx].id, targetIdx)
    }

    /// Computes the minimal vertical scroll offset `y` needed to bring `targetIndex` fully into the visible
    /// viewport (Finder Icon View behavior), returning `nil` when the target row is already fully visible.
    static func targetScrollY(
        forIndex targetIndex: Int,
        totalCount: Int,
        columnCount: Int,
        metrics: GridScrollMetrics,
        verticalPadding: CGFloat = 14,
        rowSpacing: CGFloat = 14,
        fallbackRowHeight: CGFloat = 212
    ) -> CGFloat? {
        guard totalCount > 0, targetIndex >= 0, targetIndex < totalCount else { return nil }
        guard metrics.viewportHeight > 0 else { return nil }

        let cols = max(1, columnCount)
        let totalRows = (totalCount + cols - 1) / cols
        let targetRow = targetIndex / cols

        let measuredGridHeight = metrics.contentHeight - verticalPadding * 2
        let rowStride: CGFloat
        if totalRows > 0, measuredGridHeight > 0 {
            rowStride = (measuredGridHeight + rowSpacing) / CGFloat(totalRows)
        } else {
            rowStride = fallbackRowHeight + rowSpacing
        }
        let cardHeight = max(1, rowStride - rowSpacing)

        let cardTop = verticalPadding + CGFloat(targetRow) * rowStride
        let cardBottom = cardTop + cardHeight

        let visibleTop = metrics.visibleTop
        let visibleBottom = visibleTop + metrics.viewportHeight
        let maxScrollY = max(0, metrics.contentHeight - metrics.viewportHeight)

        if cardTop < visibleTop + verticalPadding {
            let desired = max(0, cardTop - verticalPadding)
            return min(desired, maxScrollY)
        }
        if cardBottom > visibleBottom - verticalPadding {
            let desired = max(0, cardBottom + verticalPadding - metrics.viewportHeight)
            return min(desired, maxScrollY)
        }
        return nil
    }

    static func selectAll(in entries: [VisibleBrowserEntry]) -> BrowserSelectionState {
        guard !entries.isEmpty else { return BrowserSelectionState() }
        var paths = Set<String>()
        for entry in entries {
            paths.formUnion(entry.itemPaths)
        }
        return BrowserSelectionState(
            selectedItemPaths: paths,
            primarySelectedPath: entries.first?.primaryItemPath,
            selectedGroupID: nil,
            anchorEntryID: entries.first?.id
        )
    }

    private static func selectSingleEntry(_ entry: VisibleBrowserEntry, anchorID: String) -> BrowserSelectionState {
        BrowserSelectionState(
            selectedItemPaths: [entry.primaryItemPath],
            primarySelectedPath: entry.primaryItemPath,
            selectedGroupID: entry.groupID,
            anchorEntryID: anchorID
        )
    }

    private static func firstSelectedPath(
        in entries: [VisibleBrowserEntry],
        selectedPaths: Set<String>
    ) -> String? {
        for entry in entries {
            if let matched = entry.itemPaths.first(where: { selectedPaths.contains($0) }) {
                return matched
            }
        }
        return selectedPaths.first
    }
}

// MARK: - Native SwiftUI Table Row Model

enum BrowserTableRow: Identifiable {
    case item(PrintFileItem)
    case group(ModelGroup)

    var id: String {
        switch self {
        case .item(let item):
            return item.filePath
        case .group(let group):
            return "group:\(group.id)"
        }
    }

    var sortTitle: String {
        switch self {
        case .item(let item):
            return item.displayTitle.localizedLowercase
        case .group(let group):
            return group.title.localizedLowercase
        }
    }

    var sortCategoryName: String {
        switch self {
        case .item(let item):
            return item.category?.name.localizedLowercase ?? "\u{FFFF}"
        case .group(let group):
            if let cat = group.sharedCategory {
                return cat.name.localizedLowercase
            }
            if group.items.contains(where: { $0.category != nil }) {
                return "\u{FFFE}"
            }
            return "\u{FFFF}"
        }
    }

    var sortTriangles: Int {
        switch self {
        case .item(let item):
            return item.triangleCount
        case .group(let group):
            return group.items.reduce(0) { $0 + $1.triangleCount }
        }
    }

    var sortFileSize: Int64 {
        switch self {
        case .item(let item):
            return item.fileSize
        case .group(let group):
            return group.totalFileSize
        }
    }

    var sortDateModified: Date {
        switch self {
        case .item(let item):
            return item.dateModified
        case .group(let group):
            return group.items.map(\.dateModified).max() ?? group.primaryItem.dateModified
        }
    }

    var sortPrintStatusRank: Int {
        switch self {
        case .item(let item):
            return item.printStatus.unprintedFirstRank
        case .group(let group):
            return group.printStatusSummary.workflowSortRank
        }
    }
}

// MARK: - Native AppKit Focus & Keyboard Responder for Grid Browser

@MainActor
final class BrowserFocusController {
    fileprivate weak var responderView: BrowserFocusResponderNSView?

    func focus() {
        guard let view = responderView, let window = view.window else { return }
        if window.firstResponder !== view {
            window.makeFirstResponder(view)
        }
    }
}

@MainActor
final class BrowserFocusResponderNSView: NSView, NSUserInterfaceValidations {
    var onFocusChange: ((Bool) -> Void)?
    var onArrowKey: ((BrowserNavigationDirection, Bool) -> Bool)?
    var onSpaceKey: (() -> Bool)?
    var onReturnKey: (() -> Bool)?
    var onEscapeKey: (() -> Bool)?
    var onSelectAll: (() -> Void)?
    var canSelectAll: Bool = false

    override var acceptsFirstResponder: Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        // Never intercept mouse clicks, drags, hover, or scrolling inside the browser canvas.
        nil
    }

    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted {
            onFocusChange?(true)
        }
        return accepted
    }

    override func resignFirstResponder() -> Bool {
        let resigned = super.resignFirstResponder()
        if resigned {
            let callback = onFocusChange
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                let stillFocused = self.window?.firstResponder === self
                if !stillFocused {
                    callback?(false)
                }
            }
        }
        return resigned
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if newWindow == nil {
            let callback = onFocusChange
            DispatchQueue.main.async {
                callback?(false)
            }
        }
    }

    func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
        if item.action == #selector(selectAll(_:)) {
            return canSelectAll
        }
        return false
    }

    @objc override func selectAll(_ sender: Any?) {
        guard canSelectAll else { return }
        onSelectAll?()
    }

    override func keyDown(with event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let unsupportedModifiers: NSEvent.ModifierFlags = [.command, .control, .option]
        guard flags.isDisjoint(with: unsupportedModifiers) else {
            super.keyDown(with: event)
            return
        }

        let isShift = flags.contains(.shift)
        switch event.keyCode {
        case 123: // Left Arrow
            if onArrowKey?(.left, isShift) == true { return }
        case 124: // Right Arrow
            if onArrowKey?(.right, isShift) == true { return }
        case 125: // Down Arrow
            if onArrowKey?(.down, isShift) == true { return }
        case 126: // Up Arrow
            if onArrowKey?(.up, isShift) == true { return }
        case 49 where !isShift: // Space
            if onSpaceKey?() == true { return }
        case 36 where !isShift, 76 where !isShift: // Return / Keypad Enter
            if onReturnKey?() == true { return }
        case 53 where !isShift: // Escape
            if onEscapeKey?() == true { return }
        default:
            break
        }

        super.keyDown(with: event)
    }
}

struct BrowserFocusResponderView: NSViewRepresentable {
    let controller: BrowserFocusController
    let canSelectAll: Bool
    let onFocusChange: (Bool) -> Void
    let onArrowKey: (BrowserNavigationDirection, Bool) -> Bool
    let onSpaceKey: () -> Bool
    let onReturnKey: () -> Bool
    let onEscapeKey: () -> Bool
    let onSelectAll: () -> Void

    func makeNSView(context: Context) -> BrowserFocusResponderNSView {
        let view = BrowserFocusResponderNSView(frame: .zero)
        controller.responderView = view
        applyCallbacks(to: view)
        return view
    }

    func updateNSView(_ nsView: BrowserFocusResponderNSView, context: Context) {
        controller.responderView = nsView
        applyCallbacks(to: nsView)
    }

    private func applyCallbacks(to view: BrowserFocusResponderNSView) {
        view.canSelectAll = canSelectAll
        view.onFocusChange = onFocusChange
        view.onArrowKey = onArrowKey
        view.onSpaceKey = onSpaceKey
        view.onReturnKey = onReturnKey
        view.onEscapeKey = onEscapeKey
        view.onSelectAll = onSelectAll
    }
}

import SwiftUI
import SwiftData
import AppKit
import UniformTypeIdentifiers
import Observation

// MARK: - Sidebar Navigation Selection

enum SidebarFilter: Hashable {
    case all
    case favorites
    case uncategorized
    case recentlySliced
    case format(PrintFileFormat)
    case status(PrintStatus)
    case category(UUID)
    case folder(String)
    case tag(String)
}

enum BrowserSortOrder: String, CaseIterable, Identifiable {
    case dateModified = "Date Modified"
    case printStatus = "Print Status"
    case name = "Name"
    case fileSize = "File Size"
    case triangles = "Triangle Count"

    var id: String { rawValue }
}

enum BrowserViewMode: String, CaseIterable, Identifiable {
    case grid = "Grid"
    case table = "Table"

    var id: String { rawValue }
}

// MARK: - ContentView

struct ContentView: View {
    var persistenceWarning: String? = nil

    @Environment(\.modelContext) private var modelContext
    @Environment(\.openSettings) private var openSettings
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow
    @Environment(\.controlActiveState) private var controlActiveState

    @Query(sort: \PrintFileItem.dateModified, order: .reverse)
    private var allItems: [PrintFileItem]

    @Query(sort: \PrintCategory.sortOrder)
    private var categories: [PrintCategory]

    @Query(sort: \WatchedFolder.displayName)
    private var watchedFolders: [WatchedFolder]

    @State private var scanner = FileScannerService()
    @State private var projection = LibraryProjectionCache()
    private let slicerService = SlicerService.shared
    private let vlmService = VLMCategorizerService.shared
    private let thumbnailService = ThumbnailService.shared
    private let previewWindowState = PreviewWindowState.shared
    @State private var dismissedPersistenceWarning: Bool = false

    @State private var sidebarFilter: SidebarFilter? = .all
    @State private var selectedItemPaths: Set<String> = []
    @State private var primarySelectedPath: String?
    @State private var selectionAnchorEntryID: String?
    @State private var tableSelectedRowIDs: Set<String> = []
    @State private var tableSortOrder: [KeyPathComparator<BrowserTableRow>] = [
        KeyPathComparator(\.sortDateModified, order: .reverse)
    ]
    @State private var gridContainerSize: CGSize = .zero
    @State private var gridScrollPosition = ScrollPosition(edge: .top)
    @State private var gridScrollMetrics = GridScrollMetrics()
    @State private var isBrowserFocused: Bool = false
    @State private var browserFocusController = BrowserFocusController()
    @State private var searchFocusController = ToolbarSearchFocusController()
    @State private var commandController = MainWindowCommandController()
    @State private var searchText: String = ""
    @State private var sortOrder: BrowserSortOrder = .dateModified
    @State private var viewMode: BrowserViewMode = .grid
    @AppStorage("PrintVault.GroupRelatedModels") private var groupRelatedModels: Bool = true
    @State private var openedGroupID: String?
    @State private var selectedGroupID: String?
    @State private var showInspector: Bool = true

    @State private var showAICategorizeSheet: Bool = false
    @State private var showCategorySheet: Bool = false
    @State private var showClearMetadataConfirmation: Bool = false
    @State private var pendingDeletion: ModelDeletionRequest?
    @State private var deletionErrorMessage: LocalizedStringResource?
    @State private var isDeletingModels: Bool = false
    @State private var editingCategory: PrintCategory?
    @State private var categoryNameDraft: String = ""
    @State private var categoryIconDraft: String = SidebarIconSupport.defaultCategorySymbol
    @State private var categoryColorHexDraft: String? = nil
    @State private var thumbnailGeneration: Int = 0
    @State private var projectionRefreshGeneration: Int = 0

    fileprivate struct SidebarStats: Equatable {
        var totalCount = 0
        var favoritesCount = 0
        var uncategorizedCount = 0
        var recentlySlicedCount = 0
        var categoryCounts: [UUID: Int] = [:]
        var formatCounts: [PrintFileFormat: Int] = [:]
        var statusCounts: [PrintStatus: Int] = [:]
        var folderCounts: [String: Int] = [:]
        var tagCounts: [String: Int] = [:]
        var sortedTags: [String] = []

        static func build(from items: [PrintFileItem], folders: [WatchedFolder]) -> SidebarStats {
            var stats = SidebarStats()
            stats.totalCount = items.count
            let folderPaths = folders.map(\.path)
            for item in items {
                if item.isFavorite { stats.favoritesCount += 1 }
                if let catID = item.category?.id {
                    stats.categoryCounts[catID, default: 0] += 1
                } else {
                    stats.uncategorizedCount += 1
                }
                if item.lastSentToSlicerDate != nil { stats.recentlySlicedCount += 1 }
                stats.formatCounts[item.format, default: 0] += 1
                stats.statusCounts[item.printStatus, default: 0] += 1
                for tag in item.tags {
                    stats.tagCounts[tag, default: 0] += 1
                }
                for folderPath in folderPaths where FileScannerService.matchesFolder(item.filePath, folderPath: folderPath) {
                    stats.folderCounts[folderPath, default: 0] += 1
                }
            }
            stats.sortedTags = stats.tagCounts.keys.sorted()
            return stats
        }
    }

    fileprivate struct CategoryRowSnapshot: Identifiable, Equatable {
        let id: UUID
        let name: String
        let iconName: String
        let colorHex: String
        let count: Int

        var customColor: Color? {
            Color(hex: colorHex)
        }
    }

    fileprivate struct WatchedFolderRowSnapshot: Identifiable, Equatable {
        let id: String
        let path: String
        let displayName: String
        let iconName: String
        let count: Int
    }

    private struct BrowserProjectionKey: Equatable {
        let libraryDigest: Int
        let sidebarFilter: SidebarFilter?
        let searchText: String
        let sortOrder: BrowserSortOrder
        let groupRelatedModels: Bool
        let refreshGeneration: Int
    }

    @MainActor
    @Observable
    fileprivate final class LibraryProjectionCache {
        var stats = SidebarStats()
        var categorySnapshots: [CategoryRowSnapshot] = []
        var folderSnapshots: [WatchedFolderRowSnapshot] = []
        var displayedItems: [PrintFileItem] = []
        var browserEntries: [BrowserEntry] = []
        var groupByID: [String: ModelGroup] = [:]
        var groupByItemPath: [String: ModelGroup] = [:]

        func updateSidebarStats(
            items: [PrintFileItem],
            categories: [PrintCategory],
            folders: [WatchedFolder]
        ) {
            let newStats = SidebarStats.build(from: items, folders: folders)
            let standardFolders = SidebarIconSupport.StandardFolderPaths.current()
            stats = newStats
            categorySnapshots = categories.map { cat in
                CategoryRowSnapshot(
                    id: cat.id,
                    name: cat.name,
                    iconName: SidebarIconSupport.normalizedCategorySymbol(cat.iconName),
                    colorHex: cat.colorHex,
                    count: newStats.categoryCounts[cat.id, default: 0]
                )
            }
            folderSnapshots = folders.map { folder in
                WatchedFolderRowSnapshot(
                    id: folder.path,
                    path: folder.path,
                    displayName: folder.displayName,
                    iconName: SidebarIconSupport.watchedFolderSymbol(for: folder.path, standardFolders: standardFolders),
                    count: newStats.folderCounts[folder.path, default: 0]
                )
            }
        }

        func updateBrowserProjection(
            allItems: [PrintFileItem],
            watchedFolderPaths: [String],
            filter: SidebarFilter?,
            searchText: String,
            sortOrder: BrowserSortOrder,
            groupRelatedModels: Bool
        ) async {
            let filtered = Self.filterAndSort(
                allItems: allItems,
                filter: filter,
                searchText: searchText,
                sortOrder: sortOrder
            )
            displayedItems = filtered

            let entries: [BrowserEntry]
            if groupRelatedModels {
                let grouped = await ModelGroupingService.groupItemsAsync(
                    filtered,
                    watchedFolderPaths: watchedFolderPaths
                )
                guard !Task.isCancelled else { return }
                entries = grouped
            } else {
                entries = filtered.map { .single($0) }
            }

            var byID: [String: ModelGroup] = [:]
            var byItemPath: [String: ModelGroup] = [:]
            for entry in entries {
                if case .group(let group) = entry {
                    byID[group.id] = group
                    for member in group.items {
                        byItemPath[member.filePath] = group
                    }
                }
            }
            browserEntries = entries
            groupByID = byID
            groupByItemPath = byItemPath
        }

        static func filterAndSort(
            allItems: [PrintFileItem],
            filter: SidebarFilter?,
            searchText: String,
            sortOrder: BrowserSortOrder
        ) -> [PrintFileItem] {
            let queryLower = searchText.lowercased()
            let base = allItems.filter { item in
                switch filter ?? .all {
                case .all:
                    break
                case .favorites:
                    if !item.isFavorite { return false }
                case .uncategorized:
                    if item.category != nil { return false }
                case .recentlySliced:
                    if item.lastSentToSlicerDate == nil { return false }
                case .format(let fmt):
                    if item.format != fmt { return false }
                case .status(let st):
                    if item.printStatus != st { return false }
                case .category(let catID):
                    if item.category?.id != catID { return false }
                case .folder(let folderPath):
                    if !FileScannerService.matchesFolder(item.filePath, folderPath: folderPath) { return false }
                case .tag(let tag):
                    if !item.tags.contains(tag) { return false }
                }

                if !queryLower.isEmpty {
                    let matchesName = item.fileName.lowercased().contains(queryLower)
                    let matchesCategory = item.category?.name.lowercased().contains(queryLower) ?? false
                    let matchesTag = item.tags.contains(where: { $0.lowercased().contains(queryLower) })
                    let matchesNotes = item.notes.lowercased().contains(queryLower)
                    let matchesSourceURL = item.sourceURL?.localizedStandardContains(searchText) ?? false
                    let matchesDesigner = item.designer?.localizedStandardContains(searchText) ?? false
                    let matchesLicense = item.license?.localizedStandardContains(searchText) ?? false
                    if !(matchesName || matchesCategory || matchesTag || matchesNotes || matchesSourceURL || matchesDesigner || matchesLicense) {
                        return false
                    }
                }

                return true
            }

            // @Query already returns items sorted by dateModified descending — skip re-sorting for the default sort order!
            if sortOrder == .dateModified {
                return base
            }

            return base.sorted { a, b in
                switch sortOrder {
                case .dateModified:
                    return a.dateModified > b.dateModified
                case .printStatus:
                    let rankA = a.printStatus.unprintedFirstRank
                    let rankB = b.printStatus.unprintedFirstRank
                    if rankA != rankB { return rankA < rankB }
                    return a.fileName.localizedStandardCompare(b.fileName) == .orderedAscending
                case .name:
                    return a.fileName.localizedStandardCompare(b.fileName) == .orderedAscending
                case .fileSize:
                    return a.fileSize > b.fileSize
                case .triangles:
                    return a.triangleCount > b.triangleCount
                }
            }
        }
    }

    /// Lightweight O(N) hash over observed SwiftData model fields (zero sorting, regexes, or disk I/O)
    /// so SwiftUI Observation tracks in-place `@Model` edits while skipping expensive recomputation on
    /// unrelated UI state changes (selection clicks, sheet drafts, inspector toggles).
    private func computeLibraryDigest() -> Int {
        var hasher = Hasher()
        hasher.combine(allItems.count)
        for item in allItems {
            hasher.combine(item.filePath)
            hasher.combine(item.fileName)
            hasher.combine(item.fileSize)
            hasher.combine(item.dateModified)
            hasher.combine(item.isFavorite)
            hasher.combine(item.category?.id)
            hasher.combine(item.printStatusRaw)
            hasher.combine(item.tags)
            hasher.combine(item.triangleCount)
            hasher.combine(item.lastSentToSlicerDate)
            if !searchText.isEmpty {
                hasher.combine(item.notes)
                hasher.combine(item.sourceURL)
                hasher.combine(item.designer)
                hasher.combine(item.license)
            }
        }
        hasher.combine(categories.count)
        for cat in categories {
            hasher.combine(cat.id)
            hasher.combine(cat.name)
            hasher.combine(cat.iconName)
            hasher.combine(cat.colorHex)
        }
        hasher.combine(watchedFolders.count)
        for folder in watchedFolders {
            hasher.combine(folder.path)
            hasher.combine(folder.displayName)
        }
        return hasher.finalize()
    }

    private var selectionState: BrowserSelectionState {
        BrowserSelectionState(
            selectedItemPaths: selectedItemPaths,
            primarySelectedPath: primarySelectedPath,
            selectedGroupID: selectedGroupID,
            anchorEntryID: selectionAnchorEntryID
        )
    }

    private func applySelectionState(_ next: BrowserSelectionState) {
        selectedItemPaths = next.selectedItemPaths
        primarySelectedPath = next.primarySelectedPath
        selectedGroupID = next.selectedGroupID
        selectionAnchorEntryID = next.anchorEntryID
        syncTableSelectionFromBrowser()
    }

    private func clearSelection() {
        applySelectionState(BrowserSelectionState())
    }

    private func syncTableSelectionFromBrowser() {
        let expected: Set<String>
        if openedGroupID == nil, let gid = selectedGroupID {
            expected = ["group:\(gid)"]
        } else {
            expected = selectedItemPaths
        }
        if tableSelectedRowIDs != expected {
            tableSelectedRowIDs = expected
        }
    }

    private func resolveSelectedItem(in displayedItems: [PrintFileItem]) -> PrintFileItem? {
        if let primarySelectedPath,
           selectedItemPaths.contains(primarySelectedPath),
           let item = displayedItems.first(where: { $0.filePath == primarySelectedPath }) {
            return item
        }
        if !selectedItemPaths.isEmpty,
           let item = displayedItems.first(where: { selectedItemPaths.contains($0.filePath) }) {
            return item
        }
        return nil
    }

    private func resolveSelectedItems(in displayedItems: [PrintFileItem]) -> [PrintFileItem] {
        displayedItems.filter { selectedItemPaths.contains($0.filePath) }
    }

    private func pruneStaleSelection(validItems: [PrintFileItem]) {
        let validPaths = Set(validItems.map(\.filePath))
        let pruned = selectedItemPaths.intersection(validPaths)
        if pruned != selectedItemPaths {
            selectedItemPaths = pruned
        }
        if let primary = primarySelectedPath, !validPaths.contains(primary) {
            primarySelectedPath = pruned.first
        }
        if selectedItemPaths.isEmpty {
            selectedGroupID = nil
            selectionAnchorEntryID = nil
        }
        syncTableSelectionFromBrowser()
    }

    private func sortedOpenedGroupItems(_ items: [PrintFileItem]) -> [PrintFileItem] {
        switch sortOrder {
        case .dateModified:
            // Preserve the group's natural part ordering when using the default library sort.
            return items
        case .printStatus:
            return GroupPartsSortOrder.unprintedFirst.sort(items)
        case .name:
            return GroupPartsSortOrder.name.sort(items)
        case .fileSize:
            return GroupPartsSortOrder.fileSizeDescending.sort(items)
        case .triangles:
            return items.sorted { a, b in
                if a.triangleCount != b.triangleCount { return a.triangleCount > b.triangleCount }
                return a.displayTitle.localizedStandardCompare(b.displayTitle) == .orderedAscending
            }
        }
    }

    private func makeVisibleBrowserEntries(
        browserEntries: [BrowserEntry],
        activeOpenedGroup: ModelGroup?
    ) -> [VisibleBrowserEntry] {
        if let opened = activeOpenedGroup {
            return sortedOpenedGroupItems(opened.items).map { .single(filePath: $0.filePath) }
        }
        return browserEntries.map { entry in
            switch entry {
            case .single(let item):
                return .single(filePath: item.filePath)
            case .group(let group):
                return .group(
                    id: group.id,
                    itemPaths: group.items.map(\.filePath),
                    primaryItemPath: group.primaryItem.filePath
                )
            }
        }
    }

    var body: some View {
        let libraryDigest = computeLibraryDigest()
        let projectionKey = BrowserProjectionKey(
            libraryDigest: libraryDigest,
            sidebarFilter: sidebarFilter,
            searchText: searchText,
            sortOrder: sortOrder,
            groupRelatedModels: groupRelatedModels,
            refreshGeneration: projectionRefreshGeneration
        )
        let displayedItems = projection.displayedItems
        let browserEntries = projection.browserEntries
        let activeOpenedGroup = openedGroupID.flatMap { projection.groupByID[$0] }
        let visibleScopeItems = activeOpenedGroup?.items ?? displayedItems
        let activeItem = resolveSelectedItem(in: visibleScopeItems)
        let activeSelectedGroup: ModelGroup? = if activeOpenedGroup == nil, let gid = selectedGroupID {
            projection.groupByID[gid]
        } else {
            nil
        }
        let activeItemGroup = activeOpenedGroup
            ?? activeSelectedGroup
            ?? activeItem.flatMap { projection.groupByItemPath[$0.filePath] }
        let selectedVisibleItems = resolveSelectedItems(in: visibleScopeItems)
        let hasActiveModal = showAICategorizeSheet
            || showCategorySheet
            || showClearMetadataConfirmation
            || pendingDeletion != nil
            || deletionErrorMessage != nil
        let commandState = MainWindowCommandState(
            viewMode: viewMode,
            sortOrder: sortOrder,
            groupRelatedModels: groupRelatedModels,
            showInspector: showInspector,
            isScanning: scanner.isBusy,
            hasItems: !allItems.isEmpty,
            hasActiveModal: hasActiveModal,
            canGoBackFromGroup: activeOpenedGroup != nil,
            selectedItemCount: selectedVisibleItems.count,
            selectedGroupPartCount: activeSelectedGroup?.items.count,
            canExpandPreview: activeItem != nil,
            defaultSlicerName: slicerService.defaultProfile.name
        )

        NavigationSplitView {
            LibrarySidebarView(
                selection: $sidebarFilter,
                stats: projection.stats,
                categories: projection.categorySnapshots,
                watchedFolders: projection.folderSnapshots,
                onCreateCategory: { beginCreateCategory() },
                onEditCategory: { catID in
                    if let cat = categories.first(where: { $0.id == catID }) {
                        beginEditCategory(cat)
                    }
                },
                onDeleteCategory: { catID in
                    if let cat = categories.first(where: { $0.id == catID }) {
                        if sidebarFilter == .category(catID) {
                            sidebarFilter = .all
                        }
                        modelContext.delete(cat)
                        try? modelContext.save()
                    }
                },
                onDropPayloadsOnCategory: { droppedPayloads, catID in
                    guard let category = categories.first(where: { $0.id == catID }) else { return false }
                    let parsedPaths = droppedPayloads.flatMap {
                        $0.split(separator: "\n").map(String.init)
                    }
                    var targetPaths = Set(parsedPaths)
                    // If dragging an item that's part of a multi-selection, categorize the whole selection
                    if !targetPaths.isDisjoint(with: selectedItemPaths) {
                        targetPaths.formUnion(selectedItemPaths)
                    }
                    let matchingItems = allItems.filter { targetPaths.contains($0.filePath) }
                    guard !matchingItems.isEmpty else { return false }
                    Task { @MainActor in
                        for item in matchingItems {
                            item.category = category
                        }
                        try? modelContext.save()
                        scanner.statusMessage = "Moved ^[\(matchingItems.count) model](inflect: true) to \(category.name)."
                    }
                    return true
                },
                onAddWatchedFolder: { promptAddWatchedFolder() },
                onScanFolder: {
                    Task {
                        scanner.lastScanNewCount = 0
                        scanner.lastScanRemovedPaths = []
                        let priorityFolders = activePriorityScanFolders()
                        if !priorityFolders.isEmpty {
                            await scanner.scanPriorityFolders(priorityFolders, context: modelContext)
                        }
                        await scanner.scanWatchedFolders(context: modelContext)
                        let prunedPriority = await scanner.pruneMissingFilesAsync(
                            context: modelContext,
                            scopeFolderPaths: priorityFolders.map(\.url.path),
                            respectUnavailableVolumes: true,
                            updateStatusMessage: false
                        )
                        if !prunedPriority.isEmpty {
                            scanner.lastScanRemovedPaths.formUnion(prunedPriority)
                        }
                        handleRemovedModelPaths(scanner.lastScanRemovedPaths)
                        await scanner.analyzeUnprocessedMeshes(context: modelContext)
                        projectionRefreshGeneration += 1
                    }
                },
                onRevealFolder: { folderPath in
                    NSWorkspace.shared.open(URL(fileURLWithPath: folderPath))
                },
                onRemoveWatchedFolder: { folderPath in
                    if let folder = watchedFolders.first(where: { $0.path == folderPath }) {
                        if sidebarFilter == .folder(folderPath) {
                            sidebarFilter = .all
                        }
                        modelContext.delete(folder)
                        try? modelContext.save()
                    }
                }
            )
            .navigationSplitViewColumnWidth(min: 220, ideal: 245, max: 290)
        } detail: {
            centerBrowserView(
                displayedItems: displayedItems,
                browserEntries: browserEntries,
                activeOpenedGroup: activeOpenedGroup,
                stats: projection.stats,
                activeItem: activeItem
            )
            .frame(minWidth: 460, maxWidth: .infinity, maxHeight: .infinity)
            .navigationTitle(navigationTitleText(activeOpenedGroup: activeOpenedGroup))
            .navigationSubtitle(
                navigationSubtitleText(
                    displayedItems: displayedItems,
                    browserEntries: browserEntries,
                    activeOpenedGroup: activeOpenedGroup
                )
            )
            .toolbar {
                toolbarContent(activeOpenedGroup: activeOpenedGroup)
            }
        }
        .inspector(isPresented: $showInspector) {
            Group {
                if let activeItem {
                    InspectorPaneView(
                        item: activeItem,
                        categories: categories,
                        slicerService: slicerService,
                        vlmService: vlmService,
                        onOpenSlicerSettings: { openSettings() },
                        onOpenAICategorize: { showAICategorizeSheet = true },
                        onExpandPreview: { openPreviewWindow(for: activeItem) },
                        containingGroup: activeItemGroup,
                        watchedFolderPaths: watchedFolders.map(\.path),
                        onSelectSiblingPart: { sibling in
                            applySelectionState(
                                BrowserSelectionState(
                                    selectedItemPaths: [sibling.filePath],
                                    primarySelectedPath: sibling.filePath,
                                    selectedGroupID: nil,
                                    anchorEntryID: VisibleBrowserEntry.single(filePath: sibling.filePath).id
                                )
                            )
                        },
                        onOpenGroup: activeItemGroup.flatMap { group in
                            guard openedGroupID != group.id else { return nil }
                            return {
                                openGroup(group)
                            }
                        },
                        onRequestDeleteModel: { targetItem in
                            requestDeletion(.single(targetItem))
                        },
                        onRequestDeleteGroup: { targetGroup in
                            requestDeletion(.group(targetGroup))
                        }
                    )
                } else {
                    emptyInspectorPlaceholder
                }
            }
            .inspectorColumnWidth(min: 320, ideal: 355, max: 420)
            .toolbar {
                Spacer()
                Button {
                    showInspector.toggle()
                } label: {
                    Label(
                        showInspector ? "Hide Inspector" : "Show Inspector",
                        systemImage: "sidebar.trailing"
                    )
                }
                .help(showInspector ? "Hide Inspector (⌥⌘I)" : "Show Inspector (⌥⌘I)")
            }
        }
        .onChange(of: sidebarFilter) { _, _ in
            openedGroupID = nil
            clearSelection()
        }
        .onChange(of: groupRelatedModels) { _, isGrouped in
            if !isGrouped {
                openedGroupID = nil
                selectedGroupID = nil
            }
            syncTableSelectionFromBrowser()
        }
        .onChange(of: viewMode) { _, _ in
            syncTableSelectionFromBrowser()
        }
        .onChange(of: sortOrder) { _, newSort in
            syncTableSortOrder(from: newSort)
        }
        .task(id: libraryDigest) {
            projection.updateSidebarStats(
                items: allItems,
                categories: categories,
                folders: watchedFolders
            )
            pruneStaleSelection(validItems: allItems)
        }
        .task(id: projectionKey) {
            await projection.updateBrowserProjection(
                allItems: allItems,
                watchedFolderPaths: watchedFolders.map(\.path),
                filter: sidebarFilter,
                searchText: searchText,
                sortOrder: sortOrder,
                groupRelatedModels: groupRelatedModels
            )
            guard !Task.isCancelled else { return }
            if let gid = openedGroupID, projection.groupByID[gid] == nil {
                openedGroupID = nil
            }
            if let gid = selectedGroupID {
                if let refreshedGroup = projection.groupByID[gid] {
                    if let currentPrimary = primarySelectedPath,
                       !refreshedGroup.items.contains(where: { $0.filePath == currentPrimary }) {
                        selectedItemPaths = [refreshedGroup.primaryItem.filePath]
                        primarySelectedPath = refreshedGroup.primaryItem.filePath
                        syncTableSelectionFromBrowser()
                    }
                } else {
                    selectedGroupID = nil
                }
            }
        }
        .sheet(isPresented: $showAICategorizeSheet) {
            AICategorizeSheetView(
                vlmService: vlmService,
                allItems: allItems,
                selectedItems: resolveSelectedItems(in: visibleScopeItems),
                categories: categories,
                watchedFolderPaths: watchedFolders.map(\.path),
                onRunKeywordFallback: {
                    let count = scanner.autoCategorizeUncategorized(context: modelContext)
                    scanner.statusMessage = "Keyword rules categorized ^[\(count) model](inflect: true)."
                    return count
                }
            )
        }
        .sheet(isPresented: $showCategorySheet) {
            categoryEditorSheet
        }
        .onChange(of: activeItem?.filePath) { _, nextPath in
            if previewWindowState.isWindowVisible, let nextPath {
                previewWindowState.filePath = nextPath
            }
        }
        .alert("Clear All Categories, Tags & Notes?", isPresented: $showClearMetadataConfirmation) {
            Button("Clear All & Restore Default Categories", role: .destructive) {
                performClearAllOrganizationMetadata(restoreDefaults: true)
            }
            Button("Clear Everything (No Categories)", role: .destructive) {
                performClearAllOrganizationMetadata(restoreDefaults: false)
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This will clear category assignments, tags, and notes across ^[\(allItems.count) model](inflect: true) and delete all ^[\(categories.count) category](inflect: true). Your 3D files on disk will not be modified or deleted.")
        }
        .alert(
            pendingDeletion?.alertTitle ?? "Delete Models?",
            item: $pendingDeletion
        ) { request in
            Button(request.confirmButtonTitle, role: .destructive) {
                executeDeletion(request)
            }
            Button("Cancel", role: .cancel) {}
        } message: { request in
            Text(request.alertMessage)
        }
        .alert("Could Not Delete Some Files", item: $deletionErrorMessage) { _ in
        } message: { message in
            Text(message)
        }
        .focusedSceneValue(\.printVaultCommands, commandController)
        .onChange(of: commandState, initial: true) { _, newState in
            syncCommandController(with: newState)
        }
        .task {
            await bootstrapInitialDataAndScan()
        }
    }

    // MARK: - Isolated Sidebar View (Avoids Detail-Pane Re-diffs & SwiftData Relationship Faults)

    private struct LibrarySidebarView: View {
        @Binding var selection: SidebarFilter?
        let stats: SidebarStats
        let categories: [CategoryRowSnapshot]
        let watchedFolders: [WatchedFolderRowSnapshot]
        let onCreateCategory: () -> Void
        let onEditCategory: (UUID) -> Void
        let onDeleteCategory: (UUID) -> Void
        let onDropPayloadsOnCategory: ([String], UUID) -> Bool
        let onAddWatchedFolder: () -> Void
        let onScanFolder: () -> Void
        let onRevealFolder: (String) -> Void
        let onRemoveWatchedFolder: (String) -> Void

        @State private var highlightedDropCategoryId: UUID?

        var body: some View {
            List(selection: $selection) {
                Section("Library") {
                    sidebarRow(
                        title: "All 3D Files",
                        icon: "cube",
                        count: stats.totalCount,
                        tag: .all
                    )
                    sidebarRow(
                        title: "Favorites",
                        icon: "heart",
                        count: stats.favoritesCount,
                        tag: .favorites
                    )
                    sidebarRow(
                        title: "Uncategorized",
                        icon: "questionmark.folder",
                        count: stats.uncategorizedCount,
                        tag: .uncategorized
                    )
                    sidebarRow(
                        title: "Recently Sliced",
                        icon: "paperplane",
                        count: stats.recentlySlicedCount,
                        tag: .recentlySliced
                    )
                }

                Section {
                    ForEach(categories) { category in
                        sidebarLabel(
                            title: category.name,
                            icon: category.iconName,
                            tint: category.customColor
                        )
                        .badge(category.count)
                            .listRowBackground(
                                highlightedDropCategoryId == category.id
                                    ? RoundedRectangle(cornerRadius: 6).fill(Color.accentColor.opacity(0.18))
                                    : nil
                            )
                            .tag(SidebarFilter.category(category.id))
                            .dropDestination(for: String.self) { droppedPayloads, _ in
                                onDropPayloadsOnCategory(droppedPayloads, category.id)
                            } isTargeted: { isTargeted in
                                let nextID: UUID? = isTargeted
                                    ? category.id
                                    : (highlightedDropCategoryId == category.id ? nil : highlightedDropCategoryId)
                                if highlightedDropCategoryId != nextID {
                                    highlightedDropCategoryId = nextID
                                }
                            }
                            .contextMenu {
                                Button {
                                    onEditCategory(category.id)
                                } label: {
                                    Label("Edit Category...", systemImage: "pencil")
                                }
                                Divider()
                                Button(role: .destructive) {
                                    onDeleteCategory(category.id)
                                } label: {
                                    Label("Delete Category", systemImage: "trash")
                                }
                            }
                    }
                } header: {
                    HStack {
                        Text("Categories")
                        Spacer()
                        Button("New Category", systemImage: "plus", action: onCreateCategory)
                            .labelStyle(.iconOnly)
                            .buttonStyle(.plain)
                            .foregroundStyle(.secondary)
                            .help("New Category")
                    }
                }

                Section("3D Formats") {
                    ForEach(PrintFileFormat.allCases) { fmt in
                        sidebarRow(
                            title: fmt.displayName,
                            icon: fmt.systemImage,
                            count: stats.formatCounts[fmt, default: 0],
                            tag: .format(fmt)
                        )
                    }
                }

                Section("Print Status") {
                    ForEach(PrintStatus.allCases) { st in
                        sidebarRow(
                            title: st.label,
                            icon: st.systemImage,
                            count: stats.statusCounts[st, default: 0],
                            tag: .status(st)
                        )
                    }
                }

                Section {
                    ForEach(watchedFolders) { folder in
                        sidebarLabel(title: folder.displayName, icon: folder.iconName)
                            .badge(folder.count)
                            .tag(SidebarFilter.folder(folder.path))
                            .contextMenu {
                                Button("Scan Folder Now", action: onScanFolder)
                                Button("Reveal in Finder") {
                                    onRevealFolder(folder.path)
                                }
                                Divider()
                                Button(role: .destructive) {
                                    onRemoveWatchedFolder(folder.path)
                                } label: {
                                    Label("Remove Watched Folder", systemImage: "trash")
                                }
                            }
                    }
                } header: {
                    HStack {
                        Text("Watched Folders")
                        Spacer()
                        Button("Add Watched Folder", systemImage: "plus", action: onAddWatchedFolder)
                            .labelStyle(.iconOnly)
                            .buttonStyle(.plain)
                            .foregroundStyle(.secondary)
                            .help("Add Watched Folder")
                    }
                }

                if !stats.sortedTags.isEmpty {
                    Section("Tags") {
                        ForEach(stats.sortedTags, id: \.self) { tag in
                            sidebarRow(
                                title: tag,
                                icon: "tag",
                                count: stats.tagCounts[tag, default: 0],
                                tag: .tag(tag)
                            )
                        }
                    }
                }
            }
            .listStyle(.sidebar)
            .symbolVariant(.none)
        }

        private func sidebarLabel(title: String, icon: String, tint: Color? = nil) -> some View {
            Label {
                Text(title)
                    .padding(.leading, 3)
            } icon: {
                if let tint {
                    Image(systemName: icon)
                        .imageScale(.medium)
                        .foregroundStyle(tint)
                } else {
                    Image(systemName: icon)
                        .imageScale(.medium)
                }
            }
        }

        private func sidebarRow(
            title: String,
            icon: String,
            count: Int,
            tag: SidebarFilter
        ) -> some View {
            sidebarLabel(title: title, icon: icon)
                .badge(count)
                .tag(tag)
        }
    }

    // MARK: - Dynamic Window Title & Subtitle

    private func navigationTitleText(activeOpenedGroup: ModelGroup?) -> String {
        if let opened = activeOpenedGroup {
            return opened.title
        }
        switch sidebarFilter ?? .all {
        case .all:
            return "All 3D Files"
        case .favorites:
            return "Favorites"
        case .uncategorized:
            return "Uncategorized"
        case .recentlySliced:
            return "Recently Sliced"
        case .format(let fmt):
            return fmt.displayName
        case .status(let status):
            return status.label
        case .category(let catID):
            return categories.first(where: { $0.id == catID })?.name ?? "Category"
        case .folder(let folderPath):
            return watchedFolders.first(where: { $0.path == folderPath })?.displayName
                ?? URL(fileURLWithPath: folderPath).lastPathComponent
        case .tag(let tag):
            return tag
        }
    }

    private func navigationSubtitleText(
        displayedItems: [PrintFileItem],
        browserEntries: [BrowserEntry],
        activeOpenedGroup: ModelGroup?
    ) -> Text {
        if let opened = activeOpenedGroup {
            return Text("^[\(opened.items.count) part](inflect: true) • \(opened.reason.rawValue) • \(opened.formattedTotalFileSize)")
        }
        let groupCount = browserEntries.reduce(0) { count, entry in
            if case .group = entry { return count + 1 }
            return count
        }
        if groupRelatedModels && groupCount > 0 {
            return Text("^[\(browserEntries.count) group](inflect: true) (^[\(displayedItems.count) file](inflect: true))")
        }
        return Text("^[\(displayedItems.count) file](inflect: true)")
    }

    // MARK: - Center Browser View

    private func centerBrowserView(
        displayedItems: [PrintFileItem],
        browserEntries: [BrowserEntry],
        activeOpenedGroup: ModelGroup?,
        stats: SidebarStats,
        activeItem: PrintFileItem?
    ) -> some View {
        let defaultSlicerName = slicerService.defaultProfile.name
        let slicerProfiles = slicerService.profiles
        let groupCount = browserEntries.reduce(0) { count, entry in
            if case .group = entry { return count + 1 }
            return count
        }

        return VStack(spacing: 0) {
            if let persistenceWarning, !dismissedPersistenceWarning {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    Text(persistenceWarning)
                        .font(.caption)
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                    Spacer()
                    Button {
                        dismissedPersistenceWarning = true
                    } label: {
                        Image(systemName: "xmark")
                            .font(.caption2)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(Color.orange.opacity(0.16))
                Divider()
            }

            // Multi-select Batch Action Bar (only shown when 2+ currently visible items are selected)
            let visibleScopeItems = activeOpenedGroup?.items ?? displayedItems
            let visibleSelectedItems = visibleScopeItems.filter { selectedItemPaths.contains($0.filePath) }
            if visibleSelectedItems.count > 1 {
                batchActionBar(batchItems: visibleSelectedItems)
                Divider()
            }

            // Main Grid or Table
            let visibleEntries = makeVisibleBrowserEntries(
                browserEntries: browserEntries,
                activeOpenedGroup: activeOpenedGroup
            )
            let isBrowserEmphasized = isBrowserFocused && controlActiveState == .key
            let canHandleGridSelectAll = viewMode == .grid
                && isBrowserFocused
                && controlActiveState == .key
                && !displayedItems.isEmpty
                && pendingDeletion == nil
                && deletionErrorMessage == nil
                && !showClearMetadataConfirmation
                && !showCategorySheet
                && !showAICategorizeSheet

            if displayedItems.isEmpty {
                emptyBrowserView
            } else if viewMode == .grid {
                let gridEntries: [BrowserEntry] = activeOpenedGroup.map { opened in
                    sortedOpenedGroupItems(opened.items).map { .single($0) }
                } ?? browserEntries

                ScrollViewReader { scrollProxy in
                    ScrollView {
                        LazyVGrid(
                            columns: [GridItem(.adaptive(minimum: 205, maximum: 260), spacing: 14)],
                            spacing: 14
                        ) {
                            ForEach(gridEntries) { entry in
                                switch entry {
                                case .single(let item):
                                    let isSelected = selectedItemPaths.contains(item.filePath)
                                    ModelGridCardView(
                                        item: item,
                                        isSelected: isSelected,
                                        isEmphasized: isBrowserEmphasized,
                                        categories: categories,
                                        defaultSlicerName: defaultSlicerName,
                                        slicerProfiles: slicerProfiles,
                                        thumbnailGeneration: thumbnailGeneration,
                                        onSendToSlicer: { targetItem, profile in
                                            Task {
                                                _ = await slicerService.sendToSlicer(items: [targetItem], using: profile)
                                            }
                                        },
                                        onSelect: { isCommand, isShift in
                                            handleEntrySelection(
                                                entryID: entry.id,
                                                in: visibleEntries,
                                                isCommand: isCommand,
                                                isShift: isShift
                                            )
                                        },
                                        onDoubleClick: {
                                            browserFocusController.focus()
                                            openPreviewWindow(for: item)
                                        },
                                        onRequestDelete: { targetItem in
                                            requestDeletion(.single(targetItem))
                                        }
                                    )
                                case .group(let group):
                                    let isSelected = selectedGroupID == group.id
                                        || group.items.contains(where: { selectedItemPaths.contains($0.filePath) })
                                    ModelGroupCardView(
                                        group: group,
                                        isSelected: isSelected,
                                        isEmphasized: isBrowserEmphasized,
                                        categories: categories,
                                        defaultSlicerName: defaultSlicerName,
                                        slicerProfiles: slicerProfiles,
                                        thumbnailGeneration: thumbnailGeneration,
                                        onSendAllToSlicer: { itemsToSlice, profile in
                                            Task {
                                                _ = await slicerService.sendToSlicer(items: itemsToSlice, using: profile)
                                            }
                                        },
                                        onSelect: { isCommand, isShift in
                                            handleEntrySelection(
                                                entryID: entry.id,
                                                in: visibleEntries,
                                                isCommand: isCommand,
                                                isShift: isShift
                                            )
                                        },
                                        onOpenGroup: {
                                            openGroup(group)
                                        },
                                        onRequestDelete: { targetGroup in
                                            requestDeletion(.group(targetGroup))
                                        }
                                    )
                                }
                            }
                        }
                        .padding(14)
                        .frame(
                            maxWidth: .infinity,
                            minHeight: max(0, gridContainerSize.height),
                            alignment: .top
                        )
                        .background {
                            Color.clear
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    browserFocusController.focus()
                                    clearSelection()
                                }
                        }
                    }
                    .scrollPosition($gridScrollPosition)
                    .onScrollGeometryChange(for: GridScrollMetrics.self) { geo in
                        let visibleTop = max(0, geo.contentOffset.y + geo.contentInsets.top)
                        let viewportHeight = max(0, geo.containerSize.height - geo.contentInsets.top - geo.contentInsets.bottom)
                        return GridScrollMetrics(
                            visibleTop: visibleTop,
                            viewportHeight: viewportHeight,
                            contentHeight: geo.contentSize.height
                        )
                    } action: { _, newMetrics in
                        gridScrollMetrics = newMetrics
                    }
                    .background {
                        BrowserFocusResponderView(
                            controller: browserFocusController,
                            canSelectAll: canHandleGridSelectAll,
                            onFocusChange: { focused in
                                if isBrowserFocused != focused {
                                    isBrowserFocused = focused
                                }
                            },
                            onArrowKey: { direction, extendSelection in
                                handleGridArrowDirection(
                                    direction,
                                    extendSelection: extendSelection,
                                    in: visibleEntries,
                                    scrollProxy: scrollProxy
                                )
                            },
                            onSpaceKey: {
                                handleSpacePreview(activeItem: activeItem) == .handled
                            },
                            onReturnKey: {
                                handleReturnKey(activeItem: activeItem) == .handled
                            },
                            onEscapeKey: {
                                handleEscapeKey() == .handled
                            },
                            onSelectAll: {
                                applySelectionState(BrowserSelectionLogic.selectAll(in: visibleEntries))
                            }
                        )
                    }
                    .onGeometryChange(for: CGSize.self) { proxy in
                        proxy.size
                    } action: { newSize in
                        gridContainerSize = newSize
                    }
                }
            } else {
                nativeTableBrowserView(
                    displayedItems: displayedItems,
                    browserEntries: browserEntries,
                    activeOpenedGroup: activeOpenedGroup,
                    groupCount: groupCount,
                    activeItem: activeItem
                )
            }

            Divider()

            // Isolated Status Footer Bar (status/progress updates won't re-render the 3D model grid)
            StatusFooterBar(scanner: scanner, slicerService: slicerService)
        }
        .onDrop(of: [.fileURL], isTargeted: nil) { providers in
            handleDroppedProviders(providers)
            return true
        }
    }

    private func batchActionBar(batchItems: [PrintFileItem]) -> some View {
        HStack(spacing: 10) {
            Text("\(batchItems.count) selected")
                .font(.caption.weight(.semibold))
                .foregroundStyle(Color.accentColor)

            Button {
                Task {
                    _ = await slicerService.sendToSlicer(items: batchItems)
                }
            } label: {
                Label("Send \(batchItems.count) to \(slicerService.defaultProfile.name)", systemImage: "paperplane.fill")
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)

            Menu {
                Button("Uncategorized") {
                    for item in batchItems { item.category = nil }
                    try? modelContext.save()
                }
                Divider()
                ForEach(categories) { category in
                    Button {
                        for item in batchItems { item.category = category }
                        try? modelContext.save()
                    } label: {
                        Label(category.name, systemImage: category.iconName)
                    }
                }
            } label: {
                Label("Categorize", systemImage: "folder")
            }
            .controlSize(.small)
            .fixedSize()

            Menu {
                ForEach(PrintStatus.allCases) { status in
                    Button {
                        for item in batchItems { item.printStatus = status }
                        try? modelContext.save()
                    } label: {
                        Label(status.label, systemImage: status.systemImage)
                    }
                }
            } label: {
                Label("Status", systemImage: "flag")
            }
            .controlSize(.small)
            .fixedSize()

            Button(role: .destructive) {
                requestDeletion(.items(batchItems))
            } label: {
                Label("Delete…", systemImage: "trash")
            }
            .controlSize(.small)
            .help("Delete \(batchItems.count) selected models…")

            Spacer()

            Button("Clear") {
                clearSelection()
            }
            .controlSize(.small)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .background(Color.accentColor.opacity(0.08))
    }

    // MARK: - Native macOS Table View (Flat & Expandable Multi-Part Groups)

    private func nativeTableBrowserView(
        displayedItems: [PrintFileItem],
        browserEntries: [BrowserEntry],
        activeOpenedGroup: ModelGroup?,
        groupCount: Int,
        activeItem: PrintFileItem?
    ) -> some View {
        let baseRows: [BrowserTableRow]
        let showDisclosureGroups: Bool
        if let opened = activeOpenedGroup {
            baseRows = opened.items.map { .item($0) }
            showDisclosureGroups = false
        } else if groupRelatedModels && groupCount > 0 {
            baseRows = browserEntries.map { entry in
                switch entry {
                case .single(let item): .item(item)
                case .group(let group): .group(group)
                }
            }
            showDisclosureGroups = true
        } else {
            baseRows = displayedItems.map { .item($0) }
            showDisclosureGroups = false
        }

        let sortedRows = baseRows.sorted(using: tableSortOrder)
        let itemsByPath = Dictionary(uniqueKeysWithValues: displayedItems.map { ($0.filePath, $0) })

        return Table(of: BrowserTableRow.self, selection: $tableSelectedRowIDs, sortOrder: $tableSortOrder) {
            TableColumn("Model Name", value: \.sortTitle) { row in
                tableModelNameCell(for: row)
            }
            .width(min: 180, ideal: 250)

            TableColumn("Category", value: \.sortCategoryName) { row in
                tableCategoryCell(for: row)
            }
            .width(min: 110, ideal: 150)

            TableColumn("Status", value: \.sortPrintStatusRank) { row in
                tableStatusCell(for: row)
            }
            .width(min: 88, ideal: 108)

            TableColumn("Dimensions (mm)") { row in
                switch row {
                case .item(let item):
                    Text(item.formattedDimensions)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                case .group(let group):
                    Text(group.reason.rawValue)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .width(min: 115, ideal: 140)

            TableColumn("Triangles", value: \.sortTriangles) { row in
                Group {
                    switch row {
                    case .item(let item):
                        Text(item.triangleCount > 0 ? item.triangleCount.formatted() : "—")
                    case .group:
                        Text("—")
                    }
                }
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .width(min: 65, ideal: 80)

            TableColumn("Size", value: \.sortFileSize) { row in
                Group {
                    switch row {
                    case .item(let item):
                        Text(item.formattedFileSize)
                    case .group(let group):
                        Text(group.formattedTotalFileSize)
                    }
                }
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .width(min: 60, ideal: 78)

            TableColumn("Modified", value: \.sortDateModified) { row in
                Text(row.sortDateModified.formatted(date: .abbreviated, time: .omitted))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .width(min: 85, ideal: 105)

            TableColumn("Slicer") { row in
                switch row {
                case .item(let item):
                    Button {
                        Task {
                            _ = await slicerService.sendToSlicer(items: [item])
                        }
                    } label: {
                        Label("Slice", systemImage: "paperplane.fill")
                    }
                    .controlSize(.small)
                case .group(let group):
                    Button {
                        Task {
                            _ = await slicerService.sendToSlicer(items: group.items)
                        }
                    } label: {
                        Label("Slice All", systemImage: "paperplane.fill")
                    }
                    .controlSize(.small)
                }
            }
            .width(78)
        } rows: {
            ForEach(sortedRows) { row in
                switch row {
                case .item(let item):
                    TableRow(row)
                        .draggable(item.filePath)
                case .group(let group):
                    if showDisclosureGroups {
                        DisclosureTableRow(row) {
                            ForEach(group.items, id: \.filePath) { part in
                                TableRow(BrowserTableRow.item(part))
                                    .draggable(part.filePath)
                            }
                        }
                    } else {
                        TableRow(row)
                            .draggable(group.items.map(\.filePath).joined(separator: "\n"))
                    }
                }
            }
        }
        .tableStyle(.inset(alternatesRowBackgrounds: true))
        .contextMenu(forSelectionType: String.self) { selectedIDs in
            tableSelectionContextMenu(
                for: selectedIDs,
                itemsByPath: itemsByPath
            )
        } primaryAction: { selectedIDs in
            handleTablePrimaryAction(
                selectedIDs: selectedIDs,
                itemsByPath: itemsByPath
            )
        }
        .onChange(of: tableSelectedRowIDs) { _, newSelection in
            applyTableSelectionChange(newSelection)
        }
        .onChange(of: tableSortOrder) { _, newComparators in
            syncBrowserSortOrder(from: newComparators)
        }
        .onKeyPress(.space, phases: .down) { _ in
            handleSpacePreview(activeItem: activeItem)
        }
        .onKeyPress(.return, phases: .down) { _ in
            handleReturnKey(activeItem: activeItem)
        }
        .onKeyPress(.escape, phases: .down) { _ in
            handleEscapeKey()
        }
    }

    @ViewBuilder
    private func tableModelNameCell(for row: BrowserTableRow) -> some View {
        switch row {
        case .item(let item):
            HStack(spacing: 8) {
                Text(item.format.badgeText)
                    .font(.system(size: 9, weight: .bold))
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(item.format.badgeColor.opacity(0.85))
                    .foregroundStyle(.white)
                    .clipShape(Capsule())
                Text(item.displayTitle)
                    .fontWeight(.medium)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        case .group(let group):
            HStack(spacing: 8) {
                Image(systemName: group.reason == .projectFolder ? "folder.fill" : "square.stack.3d.up.fill")
                    .font(.caption)
                    .foregroundStyle(Color.accentColor)
                Text(group.title)
                    .fontWeight(.semibold)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text("\(group.items.count) parts")
                    .font(.system(size: 10, weight: .semibold))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .background(Color.accentColor.opacity(0.14))
                    .foregroundStyle(Color.accentColor)
                    .clipShape(Capsule())
            }
        }
    }

    @ViewBuilder
    private func tableCategoryCell(for row: BrowserTableRow) -> some View {
        switch row {
        case .item(let item):
            if let cat = item.category {
                Label(cat.name, systemImage: cat.iconName)
                    .font(.caption)
                    .foregroundStyle(cat.color)
                    .lineLimit(1)
            } else {
                Text("Uncategorized")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        case .group(let group):
            if let cat = group.sharedCategory {
                Label(cat.name, systemImage: cat.iconName)
                    .font(.caption)
                    .foregroundStyle(cat.color)
                    .lineLimit(1)
            } else if group.items.contains(where: { $0.category != nil }) {
                Text("Mixed Categories")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Text("Uncategorized")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private func tableStatusCell(for row: BrowserTableRow) -> some View {
        switch row {
        case .item(let item):
            HStack(spacing: 4) {
                Image(systemName: item.printStatus.systemImage)
                    .symbolVariant(item.printStatus == .unprinted ? .none : .fill)
                    .font(.caption)
                    .foregroundStyle(item.printStatus.color)
                Text(item.printStatus.label)
                    .font(.caption)
                    .foregroundStyle(item.printStatus == .unprinted ? .secondary : .primary)
                    .lineLimit(1)
            }
        case .group(let group):
            let summary = group.printStatusSummary
            HStack(spacing: 4) {
                Image(systemName: summary.dominantStatus.systemImage)
                    .symbolVariant(summary.hasAnyProgress ? .fill : .none)
                    .font(.caption)
                    .foregroundStyle(summary.dominantStatus.color)
                Text(summary.compactLabel)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(summary.hasAnyProgress ? .primary : .secondary)
                    .lineLimit(1)
            }
            .help(summary.accessibilityDescription)
        }
    }

    @ViewBuilder
    private func tableSelectionContextMenu(
        for selectedIDs: Set<String>,
        itemsByPath: [String: PrintFileItem]
    ) -> some View {
        if selectedIDs.count == 1, let onlyID = selectedIDs.first {
            if onlyID.hasPrefix("group:"),
               let group = projection.groupByID[String(onlyID.dropFirst("group:".count))] {
                groupContextMenu(for: group)
            } else if let item = itemsByPath[onlyID] {
                tableRowContextMenu(for: item)
            }
        } else if selectedIDs.count > 1 {
            let batchItems = resolveItems(forTableRowIDs: selectedIDs, itemsByPath: itemsByPath)
            if !batchItems.isEmpty {
                batchSelectionContextMenu(for: batchItems)
            }
        }
    }

    @ViewBuilder
    private func groupContextMenu(for group: ModelGroup) -> some View {
        Button {
            openGroup(group)
        } label: {
            Label("Open \(group.items.count) Parts", systemImage: "square.stack.3d.up")
        }

        Button {
            Task {
                _ = await slicerService.sendToSlicer(items: group.items)
            }
        } label: {
            Label("Send All \(group.items.count) to \(slicerService.defaultProfile.name)", systemImage: "paperplane.fill")
        }

        Divider()

        Menu("Assign Category to All \(group.items.count)") {
            Button("Uncategorized") {
                for item in group.items { item.category = nil }
                try? modelContext.save()
            }
            Divider()
            ForEach(categories) { category in
                Button {
                    for item in group.items { item.category = category }
                    try? modelContext.save()
                } label: {
                    Label(category.name, systemImage: category.iconName)
                }
            }
        }

        Divider()

        Button {
            NSWorkspace.shared.open(group.containerFolderURL)
        } label: {
            Label("Reveal Folder in Finder", systemImage: "folder")
        }

        Divider()

        Button(role: .destructive) {
            requestDeletion(.group(group))
        } label: {
            Label("Delete Group (^[\(group.items.count) Model](inflect: true))…", systemImage: "trash")
        }
    }

    @ViewBuilder
    private func batchSelectionContextMenu(for batchItems: [PrintFileItem]) -> some View {
        Button {
            Task {
                _ = await slicerService.sendToSlicer(items: batchItems)
            }
        } label: {
            Label("Send \(batchItems.count) to \(slicerService.defaultProfile.name)", systemImage: "paperplane.fill")
        }

        Divider()

        Menu("Assign Category to \(batchItems.count) Models") {
            Button("Uncategorized") {
                for item in batchItems { item.category = nil }
                try? modelContext.save()
            }
            Divider()
            ForEach(categories) { category in
                Button {
                    for item in batchItems { item.category = category }
                    try? modelContext.save()
                } label: {
                    Label(category.name, systemImage: category.iconName)
                }
            }
        }

        Menu("Set Print Status for \(batchItems.count) Models") {
            ForEach(PrintStatus.allCases) { status in
                Button {
                    for item in batchItems { item.printStatus = status }
                    try? modelContext.save()
                } label: {
                    Label(status.label, systemImage: status.systemImage)
                }
            }
        }

        Divider()

        Button(role: .destructive) {
            requestDeletion(.items(batchItems))
        } label: {
            Label("Delete ^[\(batchItems.count) Model](inflect: true)…", systemImage: "trash")
        }
    }

    private func resolveItems(
        forTableRowIDs rowIDs: Set<String>,
        itemsByPath: [String: PrintFileItem]
    ) -> [PrintFileItem] {
        var seen = Set<String>()
        var resolved: [PrintFileItem] = []
        for id in rowIDs {
            if id.hasPrefix("group:") {
                let gid = String(id.dropFirst("group:".count))
                if let group = projection.groupByID[gid] {
                    for part in group.items where seen.insert(part.filePath).inserted {
                        resolved.append(part)
                    }
                }
            } else if let item = itemsByPath[id], seen.insert(item.filePath).inserted {
                resolved.append(item)
            }
        }
        return resolved
    }

    private func handleTablePrimaryAction(
        selectedIDs: Set<String>,
        itemsByPath: [String: PrintFileItem]
    ) {
        guard selectedIDs.count == 1, let onlyID = selectedIDs.first else { return }
        if onlyID.hasPrefix("group:"),
           let group = projection.groupByID[String(onlyID.dropFirst("group:".count))] {
            openGroup(group)
        } else if let item = itemsByPath[onlyID] {
            openPreviewWindow(for: item)
        }
    }

    private func applyTableSelectionChange(_ rowIDs: Set<String>) {
        if rowIDs.isEmpty {
            selectedGroupID = nil
            selectedItemPaths.removeAll()
            primarySelectedPath = nil
            selectionAnchorEntryID = nil
            return
        }

        if rowIDs.count == 1, let onlyID = rowIDs.first, onlyID.hasPrefix("group:") {
            let gid = String(onlyID.dropFirst("group:".count))
            if let group = projection.groupByID[gid] {
                selectedGroupID = group.id
                selectedItemPaths = [group.primaryItem.filePath]
                primarySelectedPath = group.primaryItem.filePath
                selectionAnchorEntryID = group.id
                return
            }
        }

        var expandedPaths = Set<String>()
        for id in rowIDs {
            if id.hasPrefix("group:") {
                let gid = String(id.dropFirst("group:".count))
                if let group = projection.groupByID[gid] {
                    expandedPaths.formUnion(group.items.map(\.filePath))
                }
            } else {
                expandedPaths.insert(id)
            }
        }

        selectedGroupID = nil
        selectedItemPaths = expandedPaths
        if let currentPrimary = primarySelectedPath, expandedPaths.contains(currentPrimary) {
            // Keep current primary item stable during multi-selection
        } else {
            primarySelectedPath = expandedPaths.first
        }
        if rowIDs.count == 1, let onlyID = rowIDs.first {
            selectionAnchorEntryID = onlyID.hasPrefix("group:")
                ? String(onlyID.dropFirst("group:".count))
                : VisibleBrowserEntry.single(filePath: onlyID).id
        }
    }

    private func syncTableSortOrder(from browserSort: BrowserSortOrder) {
        let desired: KeyPathComparator<BrowserTableRow>
        switch browserSort {
        case .dateModified:
            desired = KeyPathComparator(\.sortDateModified, order: .reverse)
        case .printStatus:
            desired = KeyPathComparator(\.sortPrintStatusRank, order: .forward)
        case .name:
            desired = KeyPathComparator(\.sortTitle, order: .forward)
        case .fileSize:
            desired = KeyPathComparator(\.sortFileSize, order: .reverse)
        case .triangles:
            desired = KeyPathComparator(\.sortTriangles, order: .reverse)
        }
        if tableSortOrder.first != desired {
            tableSortOrder = [desired]
        }
    }

    private func syncBrowserSortOrder(from comparators: [KeyPathComparator<BrowserTableRow>]) {
        guard let first = comparators.first else { return }
        switch first.keyPath {
        case \BrowserTableRow.sortDateModified:
            if sortOrder != .dateModified { sortOrder = .dateModified }
        case \BrowserTableRow.sortPrintStatusRank:
            if sortOrder != .printStatus { sortOrder = .printStatus }
        case \BrowserTableRow.sortTitle:
            if sortOrder != .name { sortOrder = .name }
        case \BrowserTableRow.sortFileSize:
            if sortOrder != .fileSize { sortOrder = .fileSize }
        case \BrowserTableRow.sortTriangles:
            if sortOrder != .triangles { sortOrder = .triangles }
        default:
            break
        }
    }

    @ViewBuilder
    private func tableRowContextMenu(for item: PrintFileItem) -> some View {
        Button {
            Task {
                _ = await slicerService.sendToSlicer(items: [item])
            }
        } label: {
            Label("Send to \(slicerService.defaultProfile.name)", systemImage: "paperplane.fill")
        }

        Menu("Send to Specific Slicer") {
            ForEach(slicerService.profiles) { profile in
                Button(profile.name) {
                    Task {
                        _ = await slicerService.sendToSlicer(items: [item], using: profile)
                    }
                }
            }
        }

        Button {
            openPreviewWindow(for: item)
        } label: {
            Label("Expand 3D Preview", systemImage: "cube.transparent")
        }

        Divider()

        Menu("Assign Category") {
            Button("Uncategorized") {
                item.category = nil
                try? modelContext.save()
            }
            Divider()
            ForEach(categories) { category in
                Button {
                    item.category = category
                    try? modelContext.save()
                } label: {
                    Label(category.name, systemImage: category.iconName)
                }
            }
        }

        Menu("Set Print Status") {
            ForEach(PrintStatus.allCases) { status in
                Button {
                    item.printStatus = status
                    try? modelContext.save()
                } label: {
                    Label(status.label, systemImage: status.systemImage)
                }
            }
        }

        Button {
            item.isFavorite.toggle()
            try? modelContext.save()
        } label: {
            Label(item.isFavorite ? "Remove from Favorites" : "Add to Favorites", systemImage: "heart")
        }

        Divider()

        if let sourceURL = item.resolvedSourceURL {
            Button(
                item.isSourceURLBareOrigin ? "Open \(item.sourceHostDisplayName ?? "Source Site")" : "Open Source Page",
                systemImage: "arrow.up.right.square"
            ) {
                NSWorkspace.shared.open(sourceURL)
            }
        }

        Button {
            NSWorkspace.shared.activateFileViewerSelecting([item.fileURL])
        } label: {
            Label("Reveal in Finder", systemImage: "folder")
        }

        Button(role: .destructive) {
            requestDeletion(.single(item))
        } label: {
            Label("Delete...", systemImage: "trash")
        }
    }

    private func openGroup(_ group: ModelGroup) {
        openedGroupID = group.id
        applySelectionState(
            BrowserSelectionState(
                selectedItemPaths: [group.primaryItem.filePath],
                primarySelectedPath: group.primaryItem.filePath,
                selectedGroupID: nil,
                anchorEntryID: VisibleBrowserEntry.single(filePath: group.primaryItem.filePath).id
            )
        )
        browserFocusController.focus()
    }

    private func handleEntrySelection(
        entryID: String,
        in entries: [VisibleBrowserEntry],
        isCommand: Bool,
        isShift: Bool
    ) {
        guard let index = entries.firstIndex(where: { $0.id == entryID }) else { return }
        let next = BrowserSelectionLogic.select(
            entryIndex: index,
            in: entries,
            current: selectionState,
            isCommand: isCommand,
            isShift: isShift
        )
        applySelectionState(next)
        browserFocusController.focus()
    }

    private func handleGridArrowDirection(
        _ direction: BrowserNavigationDirection,
        extendSelection: Bool,
        in entries: [VisibleBrowserEntry],
        scrollProxy: ScrollViewProxy
    ) -> Bool {
        let columns = BrowserSelectionLogic.gridColumnCount(containerWidth: gridContainerSize.width)
        guard let result = BrowserSelectionLogic.move(
            direction: direction,
            in: entries,
            current: selectionState,
            columnCount: columns,
            extendSelection: extendSelection
        ) else {
            return false
        }

        applySelectionState(result.state)

        if let targetY = BrowserSelectionLogic.targetScrollY(
            forIndex: result.targetIndex,
            totalCount: entries.count,
            columnCount: columns,
            metrics: gridScrollMetrics
        ) {
            withAnimation(.easeOut(duration: 0.14)) {
                gridScrollPosition.scrollTo(y: targetY)
            }
        } else if gridScrollMetrics.viewportHeight <= 0 {
            withAnimation(.easeOut(duration: 0.14)) {
                scrollProxy.scrollTo(result.targetEntryID)
            }
        }
        return true
    }

    private func openPreviewWindow(for item: PrintFileItem) {
        previewWindowState.filePath = item.filePath
        openWindow(id: "preview")
    }

    private func handleSpacePreview(activeItem: PrintFileItem?) -> KeyPress.Result {
        guard let activeItem else { return .ignored }
        if previewWindowState.isWindowVisible && previewWindowState.filePath == activeItem.filePath {
            dismissWindow(id: "preview")
        } else {
            openPreviewWindow(for: activeItem)
        }
        return .handled
    }

    private func handleReturnKey(activeItem: PrintFileItem?) -> KeyPress.Result {
        if openedGroupID == nil,
           let gid = selectedGroupID,
           let group = projection.groupByID[gid] {
            openGroup(group)
            return .handled
        }
        guard let activeItem else { return .ignored }
        openPreviewWindow(for: activeItem)
        return .handled
    }

    private func handleEscapeKey() -> KeyPress.Result {
        if !selectedItemPaths.isEmpty || selectedGroupID != nil {
            clearSelection()
            return .handled
        }
        if openedGroupID != nil {
            openedGroupID = nil
            syncTableSelectionFromBrowser()
            return .handled
        }
        return .ignored
    }

    private func requestDeletion(_ request: ModelDeletionRequest?) {
        guard !isDeletingModels, let request else { return }
        pendingDeletion = request
    }

    private func handleDeleteSelectedCommand() {
        guard controlActiveState == .key,
              !isDeletingModels,
              pendingDeletion == nil,
              deletionErrorMessage == nil,
              !showClearMetadataConfirmation,
              !showCategorySheet,
              !showAICategorizeSheet else {
            return
        }
        if let textView = NSApp.keyWindow?.firstResponder as? NSTextView, textView.isEditable {
            return
        }

        if openedGroupID == nil {
            if let gid = selectedGroupID, let group = projection.groupByID[gid] {
                requestDeletion(.group(group))
                return
            }
            let items = resolveSelectedItems(in: projection.displayedItems)
            guard !items.isEmpty else { return }
            requestDeletion(.items(items))
        } else {
            let currentScope = openedGroupID.flatMap { projection.groupByID[$0]?.items } ?? projection.displayedItems
            let items = resolveSelectedItems(in: currentScope)
            guard !items.isEmpty else { return }
            requestDeletion(.items(items))
        }
    }

    private func executeDeletion(_ request: ModelDeletionRequest) {
        guard !isDeletingModels else { return }
        isDeletingModels = true
        pendingDeletion = nil

        Task {
            defer { isDeletingModels = false }
            let result = await ModelDeletionService.delete(
                request,
                context: modelContext
            )

            handleRemovedModelPaths(result.deletedPaths)

            scanner.statusMessage = result.statusSummary

            if let errorMessage = result.failureAlertMessage {
                deletionErrorMessage = errorMessage
            }
        }
    }

    private func handleRemovedModelPaths(_ removedPaths: Set<String>) {
        guard !removedPaths.isEmpty else { return }
        thumbnailService.invalidateThumbnails(for: removedPaths)
        vlmService.suggestions.removeAll { removedPaths.contains($0.itemFilePath) }
        if let previewPath = previewWindowState.filePath, removedPaths.contains(previewPath) {
            previewWindowState.filePath = nil
            dismissWindow(id: "preview")
        }
        selectedItemPaths.subtract(removedPaths)
        if let primary = primarySelectedPath, removedPaths.contains(primary) {
            primarySelectedPath = selectedItemPaths.first
        }
        if let gid = selectedGroupID,
           let group = projection.groupByID[gid],
           group.items.allSatisfy({ removedPaths.contains($0.filePath) }) {
            selectedGroupID = nil
        }
        if let gid = openedGroupID,
           let group = projection.groupByID[gid],
           group.items.allSatisfy({ removedPaths.contains($0.filePath) }) {
            openedGroupID = nil
        }
        if selectedItemPaths.isEmpty {
            selectionAnchorEntryID = nil
        }
        syncTableSelectionFromBrowser()
    }

    private var emptyBrowserView: some View {
        VStack(spacing: 14) {
            Image(systemName: "cube.transparent")
                .font(.system(size: 48))
                .foregroundStyle(.secondary)

            Text("No 3D Print Models Match This Filter")
                .font(.title3.weight(.semibold))

            Text("Drop .STL or .3MF files here, add a Watched Folder, scan Spotlight, or generate sample 3D models to test.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)

            HStack(spacing: 10) {
                Button {
                    Task {
                        await performLibraryRefreshScan()
                    }
                } label: {
                    Label("Scan Spotlight & Folders", systemImage: "magnifyingglass")
                }
                .buttonStyle(.borderedProminent)

                Button {
                    Task {
                        let urls = SampleMeshGenerator.createSampleModelsOnDisk()
                        _ = await scanner.importURLs(urls, into: modelContext)
                        if let first = projection.displayedItems.first ?? allItems.first {
                            applySelectionState(
                                BrowserSelectionState(
                                    selectedItemPaths: [first.filePath],
                                    primarySelectedPath: first.filePath,
                                    selectedGroupID: nil,
                                    anchorEntryID: VisibleBrowserEntry.single(filePath: first.filePath).id
                                )
                            )
                        }
                    }
                } label: {
                    Label("Create Sample .STL & .3MF Models", systemImage: "sparkles")
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding()
    }

    private var emptyInspectorPlaceholder: some View {
        VStack(spacing: 10) {
            Image(systemName: "cube.box")
                .font(.system(size: 36))
                .foregroundStyle(.secondary)
            Text("Select a 3D Model")
                .font(.headline)
            Text("Inspect interactive 3D geometry, categorize, sync Finder tags, and send directly to your slicer.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder
    private func toolbarContent(activeOpenedGroup: ModelGroup?) -> some ToolbarContent {
        if activeOpenedGroup != nil {
            ToolbarItem(placement: .navigation) {
                Button {
                    openedGroupID = nil
                    syncTableSelectionFromBrowser()
                } label: {
                    Label("Back to Library", systemImage: "chevron.left")
                }
                .help("Back to Library (⌘[)")
            }
        }

        // Centered button group: Display, Sort/Group & Library Actions
        ToolbarItemGroup(placement: .principal) {
            Picker("View Mode", selection: $viewMode) {
                Label("Grid View", systemImage: "square.grid.2x2")
                    .tag(BrowserViewMode.grid)
                Label("Table View", systemImage: "list.bullet")
                    .tag(BrowserViewMode.table)
            }
            .pickerStyle(.segmented)
            .help("Switch between Grid and Table view (⌘1 / ⌘2)")

            if let opened = activeOpenedGroup {
                Menu {
                    Button {
                        Task {
                            _ = await slicerService.sendToSlicer(items: opened.items)
                        }
                    } label: {
                        Label(
                            "Send All \(opened.items.count) to \(slicerService.defaultProfile.name)",
                            systemImage: "paperplane.fill"
                        )
                    }

                    Menu("Categorize All \(opened.items.count)") {
                        Button("Uncategorized") {
                            for item in opened.items { item.category = nil }
                            try? modelContext.save()
                        }
                        Divider()
                        ForEach(categories) { category in
                            Button {
                                for item in opened.items { item.category = category }
                                try? modelContext.save()
                            } label: {
                                Label(category.name, systemImage: category.iconName)
                            }
                        }
                    }

                    Divider()

                    Button {
                        NSWorkspace.shared.open(opened.containerFolderURL)
                    } label: {
                        Label("Reveal Folder in Finder", systemImage: "folder")
                    }

                    Divider()

                    Button(role: .destructive) {
                        requestDeletion(.group(opened))
                    } label: {
                        Label("Delete Group (^[\(opened.items.count) Model](inflect: true))…", systemImage: "trash")
                    }
                } label: {
                    Label("Group Actions", systemImage: "square.stack.3d.up")
                }
                .help("Actions for all \(opened.items.count) parts in \(opened.title)")
            }

            Menu {
                Section("Sort By") {
                    Picker("Sort By", selection: $sortOrder) {
                        ForEach(BrowserSortOrder.allCases) { order in
                            Text(order.rawValue).tag(order)
                        }
                    }
                    .pickerStyle(.inline)
                }

                if activeOpenedGroup == nil {
                    Divider()
                    Toggle("Group Related Models", isOn: $groupRelatedModels)
                }
            } label: {
                Label("Sort & Group", systemImage: "arrow.up.arrow.down")
            }
            .help("Sort By: \(sortOrder.rawValue)")

            Button {
                showAICategorizeSheet = true
            } label: {
                Label("AI Auto-Categorize", systemImage: "wand.and.stars")
            }
            .disabled(allItems.isEmpty)
            .help("Categorize 3D models visually using a local Vision-Language Model")

            ScanToolbarButton(scanner: scanner) {
                Task {
                    await performLibraryRefreshScan()
                }
            }

            Menu {
                Button {
                    promptImportFilesOrFolders()
                } label: {
                    Label("Import 3D Files or Folder…", systemImage: "plus.rectangle.on.folder")
                }

                Button {
                    openSettings()
                } label: {
                    Label("Slicer Settings & Hooks…", systemImage: "printer")
                }

                Divider()

                Button {
                    Task {
                        let urls = SampleMeshGenerator.createSampleModelsOnDisk()
                        _ = await scanner.importURLs(urls, into: modelContext)
                        if primarySelectedPath == nil, let first = allItems.first {
                            applySelectionState(
                                BrowserSelectionState(
                                    selectedItemPaths: [first.filePath],
                                    primarySelectedPath: first.filePath,
                                    selectedGroupID: nil,
                                    anchorEntryID: VisibleBrowserEntry.single(filePath: first.filePath).id
                                )
                            )
                        }
                    }
                } label: {
                    Label("Generate Sample .STL & .3MF Models", systemImage: "sparkles")
                }

                Divider()

                Button {
                    let removedPaths = scanner.pruneMissingFilePaths(context: modelContext)
                    handleRemovedModelPaths(removedPaths)
                    if !removedPaths.isEmpty {
                        projectionRefreshGeneration += 1
                    }
                } label: {
                    Label("Prune Missing Files from Library", systemImage: "trash.slash")
                }

                Button {
                    let (removed, moved) = VLMCategorizerService.mergeDuplicateCategories(context: modelContext)
                    scanner.statusMessage = removed > 0
                        ? "Merged ^[\(removed) duplicate category](inflect: true) (^[\(moved) model](inflect: true) moved)."
                        : "No duplicate categories found."
                } label: {
                    Label("Merge Duplicate Categories", systemImage: "arrow.triangle.merge")
                }

                Button {
                    let nextValue = !thumbnailService.preferEmbedded3MFThumbnails
                    thumbnailService.preferEmbedded3MFThumbnails = nextValue
                    thumbnailService.clearCache()
                    thumbnailGeneration += 1
                    scanner.statusMessage = nextValue
                        ? "Showing embedded .3MF preview images."
                        : "Rendering uniform 3D studio thumbnails for all models."
                } label: {
                    Label(
                        thumbnailService.preferEmbedded3MFThumbnails ? "Use Uniform 3D Thumbnails for .3MF" : "Use Embedded .3MF Previews",
                        systemImage: thumbnailService.preferEmbedded3MFThumbnails ? "cube.fill" : "photo"
                    )
                }

                Button {
                    ThumbnailService.shared.clearCache()
                    thumbnailGeneration += 1
                    scanner.statusMessage = "Cleared thumbnail cache."
                } label: {
                    Label("Clear Thumbnail Cache", systemImage: "photo.stack")
                }

                Divider()

                Button(role: .destructive) {
                    showClearMetadataConfirmation = true
                } label: {
                    Label("Clear All Categories, Tags & Notes…", systemImage: "trash")
                }
                .disabled(allItems.isEmpty && categories.isEmpty)
            } label: {
                Label("Library Tools", systemImage: "ellipsis.circle")
            }
            .help("Import, Slicer Settings & Library Maintenance")
        }

        // Standalone Search Field at trailing edge of Detail toolbar
        ToolbarItem(placement: .primaryAction) {
            ToolbarSearchField(
                text: $searchText,
                prompt: "Search",
                controller: searchFocusController,
                onExitSearch: {
                    browserFocusController.focus()
                }
            )
            .frame(width: 185)
            .help("Search STL, 3MF, tags, designer, or source (⌘F)")
        }
        .sharedBackgroundVisibility(.hidden)
    }

    // MARK: - Create / Edit Category Sheet

    private func performClearAllOrganizationMetadata(restoreDefaults: Bool) {
        vlmService.cancelBatch()
        vlmService.suggestions = []
        if case .category = sidebarFilter {
            sidebarFilter = .all
        } else if case .tag = sidebarFilter {
            sidebarFilter = .all
        }
        openedGroupID = nil
        _ = scanner.clearAllOrganizationMetadata(
            context: modelContext,
            restoreDefaultCategories: restoreDefaults
        )
    }

    private func beginCreateCategory() {
        editingCategory = nil
        categoryNameDraft = ""
        categoryIconDraft = SidebarIconSupport.defaultCategorySymbol
        categoryColorHexDraft = nil
        showCategorySheet = true
    }

    private func beginEditCategory(_ category: PrintCategory) {
        editingCategory = category
        categoryNameDraft = category.name
        categoryIconDraft = SidebarIconSupport.normalizedCategorySymbol(category.iconName)
        categoryColorHexDraft = category.customColor != nil ? category.colorHex : nil
        showCategorySheet = true
    }

    private var categoryEditorSheet: some View {
        CategoryEditorSheetView(
            isEditing: editingCategory != nil,
            name: $categoryNameDraft,
            iconName: $categoryIconDraft,
            customColorHex: $categoryColorHexDraft,
            onCancel: {
                showCategorySheet = false
            },
            onSave: {
                let trimmed = categoryNameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { return }
                let normalizedIcon = SidebarIconSupport.normalizedCategorySymbol(categoryIconDraft)
                let colorHex = categoryColorHexDraft ?? PrintCategory.defaultColorHex
                if let existing = editingCategory {
                    existing.name = trimmed
                    existing.iconName = normalizedIcon
                    existing.colorHex = colorHex
                } else {
                    let cat = PrintCategory(
                        name: trimmed,
                        iconName: normalizedIcon,
                        colorHex: colorHex,
                        sortOrder: categories.count
                    )
                    modelContext.insert(cat)
                }
                try? modelContext.save()
                projection.updateSidebarStats(
                    items: allItems,
                    categories: categories,
                    folders: watchedFolders
                )
                showCategorySheet = false
            }
        )
    }

    // MARK: - Bootstrap & File Dialog Helpers

    private static let bootstrappedDefaultsKey = "PrintVault.HasBootstrappedDefaults.v1"
    private static let migratedDefaultCategoryColorsKey = "PrintVault.HasMigratedDefaultCategoryColors.v1"

    private func bootstrapInitialDataAndScan() async {
        // Remove any previously indexed unsupported formats (e.g. .obj, .ply) and collapse slug duplicate categories
        _ = scanner.pruneUnsupportedFormats(context: modelContext)
        _ = VLMCategorizerService.mergeDuplicateCategories(context: modelContext)

        let existingCategories = (try? modelContext.fetch(FetchDescriptor<PrintCategory>())) ?? []
        let shouldMigrateLegacyColors = !UserDefaults.standard.bool(forKey: Self.migratedDefaultCategoryColorsKey)
        var updatedExistingCategories = false
        for category in existingCategories {
            let normalized = SidebarIconSupport.normalizedCategorySymbol(category.iconName)
            if category.iconName != normalized {
                category.iconName = normalized
                updatedExistingCategories = true
            }
            if shouldMigrateLegacyColors,
               PrintCategory.legacySeedColorHexes.contains(category.colorHex.uppercased()) {
                category.colorHex = PrintCategory.defaultColorHex
                updatedExistingCategories = true
            }
        }
        if updatedExistingCategories {
            try? modelContext.save()
        }
        if shouldMigrateLegacyColors {
            UserDefaults.standard.set(true, forKey: Self.migratedDefaultCategoryColorsKey)
        }
        let existingFolders = (try? modelContext.fetch(FetchDescriptor<WatchedFolder>())) ?? []
        let existingItems = (try? modelContext.fetch(FetchDescriptor<PrintFileItem>())) ?? []
        let hasBootstrapped = UserDefaults.standard.bool(forKey: Self.bootstrappedDefaultsKey)

        // Only seed default categories/folders/samples on first launch so explicit user clears are respected
        if !hasBootstrapped {
            if existingCategories.isEmpty {
                for (idx, seed) in PrintCategory.defaultSeeds.enumerated() {
                    let cat = PrintCategory(
                        name: seed.name,
                        iconName: seed.icon,
                        colorHex: seed.hex,
                        sortOrder: idx
                    )
                    modelContext.insert(cat)
                }
                try? modelContext.save()
            }

            if existingFolders.isEmpty {
                let fm = FileManager.default
                if let downloads = fm.urls(for: .downloadsDirectory, in: .userDomainMask).first {
                    modelContext.insert(WatchedFolder(path: downloads.path, displayName: "Downloads"))
                }
                if let documents = fm.urls(for: .documentDirectory, in: .userDomainMask).first {
                    modelContext.insert(WatchedFolder(path: documents.path, displayName: "Documents"))
                }
                try? modelContext.save()
            }

            if existingItems.isEmpty {
                let sampleURLs = SampleMeshGenerator.createSampleModelsOnDisk()
                _ = await scanner.importURLs(sampleURLs, into: modelContext)
            }

            UserDefaults.standard.set(true, forKey: Self.bootstrappedDefaultsKey)
        }

        await scanner.performFullScan(context: modelContext, includeSpotlight: true)
        handleRemovedModelPaths(scanner.lastScanRemovedPaths)
        if !scanner.lastScanRemovedPaths.isEmpty {
            projectionRefreshGeneration += 1
        }

        if primarySelectedPath == nil {
            let refreshed = (try? modelContext.fetch(
                FetchDescriptor<PrintFileItem>(sortBy: [SortDescriptor(\.dateModified, order: .reverse)])
            )) ?? []
            if let first = refreshed.first {
                applySelectionState(
                    BrowserSelectionState(
                        selectedItemPaths: [first.filePath],
                        primarySelectedPath: first.filePath,
                        selectedGroupID: nil,
                        anchorEntryID: VisibleBrowserEntry.single(filePath: first.filePath).id
                    )
                )
                browserFocusController.focus()
            }
        }
    }

    private func syncCommandController(with newState: MainWindowCommandState) {
        if commandController.state != newState {
            commandController.state = newState
        }
        commandController.onImportFiles = { promptImportFilesOrFolders() }
        commandController.onAddWatchedFolder = { promptAddWatchedFolder() }
        commandController.onScanFiles = {
            Task {
                await performLibraryRefreshScan()
            }
        }
        commandController.onFocusSearch = {
            searchFocusController.focus()
        }
        commandController.onSetViewMode = { mode in
            viewMode = mode
        }
        commandController.onSetSortOrder = { order in
            sortOrder = order
        }
        commandController.onSetGroupRelatedModels = { grouped in
            groupRelatedModels = grouped
        }
        commandController.onToggleInspector = {
            showInspector.toggle()
        }
        commandController.onGoBackFromGroup = {
            openedGroupID = nil
            syncTableSelectionFromBrowser()
        }
        commandController.onSendSelectedToSlicer = {
            if openedGroupID == nil,
               let gid = selectedGroupID,
               let group = projection.groupByID[gid] {
                Task {
                    _ = await slicerService.sendToSlicer(items: group.items)
                }
                return
            }
            let currentScope = openedGroupID.flatMap { projection.groupByID[$0]?.items } ?? projection.displayedItems
            let items = resolveSelectedItems(in: currentScope)
            guard !items.isEmpty else { return }
            Task {
                _ = await slicerService.sendToSlicer(items: items)
            }
        }
        commandController.onExpandPreview = {
            let currentScope = openedGroupID.flatMap { projection.groupByID[$0]?.items } ?? projection.displayedItems
            if let active = resolveSelectedItem(in: currentScope) {
                openPreviewWindow(for: active)
            }
        }
        commandController.onOpenAICategorize = {
            guard !allItems.isEmpty else { return }
            showAICategorizeSheet = true
        }
        commandController.onDeleteSelected = {
            handleDeleteSelectedCommand()
        }
    }

    private func activePriorityScanFolders() -> [PriorityScanFolder] {
        var targets: [PriorityScanFolder] = []
        let activeGroup = openedGroupID.flatMap { projection.groupByID[$0] }
            ?? selectedGroupID.flatMap { projection.groupByID[$0] }
            ?? resolveSelectedItem(in: projection.displayedItems).flatMap { projection.groupByItemPath[$0.filePath] }

        if let group = activeGroup {
            targets.append(
                PriorityScanFolder(
                    url: group.containerFolderURL,
                    recursive: group.reason == .projectFolder
                )
            )
        } else if let activeItem = resolveSelectedItem(in: projection.displayedItems) {
            targets.append(
                PriorityScanFolder(
                    url: activeItem.fileURL.deletingLastPathComponent(),
                    recursive: false
                )
            )
        }

        if case .folder(let folderPath) = sidebarFilter {
            targets.append(
                PriorityScanFolder(
                    url: URL(fileURLWithPath: folderPath, isDirectory: true),
                    recursive: true
                )
            )
        }
        return targets
    }

    private func performLibraryRefreshScan() async {
        let priorityFolders = activePriorityScanFolders()
        await scanner.performFullScan(
            context: modelContext,
            includeSpotlight: true,
            priorityFolders: priorityFolders
        )
        handleRemovedModelPaths(scanner.lastScanRemovedPaths)
        projectionRefreshGeneration += 1
    }

    private func promptAddWatchedFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Watch Folder"
        WindowOpenPanel.present(panel) { urls in
            guard let url = urls.first else { return }
            if !watchedFolders.contains(where: { $0.path == url.path }) {
                let wf = WatchedFolder(path: url.path)
                modelContext.insert(wf)
                try? modelContext.save()
                Task {
                    await scanner.scanWatchedFolders(context: modelContext)
                    await scanner.analyzeUnprocessedMeshes(context: modelContext)
                }
            }
        }
    }

    private func promptImportFilesOrFolders() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = true
        panel.prompt = "Import 3D Files"
        WindowOpenPanel.present(panel) { urls in
            guard !urls.isEmpty else { return }
            Task {
                _ = await scanner.importURLs(urls, into: modelContext)
            }
        }
    }

    private func handleDroppedProviders(_ providers: [NSItemProvider]) {
        Task {
            var collectedURLs: [URL] = []
            for provider in providers {
                if let url = await loadFileURL(from: provider) {
                    collectedURLs.append(url)
                }
            }
            if !collectedURLs.isEmpty {
                _ = await scanner.importURLs(collectedURLs, into: modelContext)
            }
        }
    }

    private func loadFileURL(from provider: NSItemProvider) async -> URL? {
        await withCheckedContinuation { continuation in
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                if let data = item as? Data,
                   let url = URL(dataRepresentation: data, relativeTo: nil) {
                    continuation.resume(returning: url)
                } else if let url = item as? URL {
                    continuation.resume(returning: url)
                } else {
                    continuation.resume(returning: nil)
                }
            }
        }
    }
}

// MARK: - Isolated Subviews (Prevent Status/Scan Updates from Re-rendering Model Grid)

private struct StatusFooterBar: View {
    let scanner: FileScannerService
    let slicerService: SlicerService

    var body: some View {
        HStack(spacing: 10) {
            if scanner.isBusy || scanner.isAnalyzingMeshes {
                ProgressView()
                    .controlSize(.small)
            } else {
                Circle()
                    .fill(Color.green)
                    .frame(width: 7, height: 7)
            }

            Text(scanner.statusMessage)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)

            Spacer()

            if let banner = slicerService.lastStatusBanner {
                Text(banner)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Text("Default Slicer: \(slicerService.defaultProfile.name)")
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

private struct ScanToolbarButton: View {
    let scanner: FileScannerService
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label("Scan Files", systemImage: "arrow.clockwise")
        }
        .disabled(scanner.isBusy)
        .help("Scan Watched Folders and macOS Spotlight for .stl and .3mf files")
    }
}

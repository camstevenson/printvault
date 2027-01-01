import Foundation
import SwiftData
import Observation
import os

// MARK: - Discovered Candidate

public struct DiscoveredFileCandidate: Sendable {
    public let filePath: String
    public let fileName: String
    public let fileExtension: String
    public let fileSize: Int64
    public let dateModified: Date
    public let source: DiscoverySource
    public let finderTags: [String]
    public let sourceURL: String?
    public let designer: String?
    public let license: String?

    public init(
        filePath: String,
        fileName: String,
        fileExtension: String,
        fileSize: Int64,
        dateModified: Date,
        source: DiscoverySource,
        finderTags: [String],
        sourceURL: String? = nil,
        designer: String? = nil,
        license: String? = nil
    ) {
        self.filePath = filePath
        self.fileName = fileName
        self.fileExtension = fileExtension
        self.fileSize = fileSize
        self.dateModified = dateModified
        self.source = source
        self.finderTags = finderTags
        self.sourceURL = sourceURL
        self.designer = designer
        self.license = license
    }
}

// MARK: - Priority Scan Folder

public struct PriorityScanFolder: Hashable, Sendable {
    public let url: URL
    public let recursive: Bool

    public init(url: URL, recursive: Bool = true) {
        self.url = url.standardizedFileURL
        self.recursive = recursive
    }
}

// MARK: - FileScannerService

@MainActor
@Observable
public final class FileScannerService {
    private static let logger = Logger(subsystem: "com.printvault.PrintVault", category: "FileScanner")

    public var isScanningSpotlight: Bool = false
    public var isScanningFolders: Bool = false
    public var isAnalyzingMeshes: Bool = false
    public var statusMessage: LocalizedStringResource = "Ready"
    public var lastScanNewCount: Int = 0
    public var lastScanRemovedPaths: Set<String> = []
    public var analyzedProgress: Double = 0

    private var metadataQuery: NSMetadataQuery?

    public init() {}

    public var isBusy: Bool {
        isScanningSpotlight || isScanningFolders
    }

    public var lastScanRemovedCount: Int {
        lastScanRemovedPaths.count
    }

    private func saveContext(_ context: ModelContext, operation: String) {
        do {
            try context.save()
        } catch {
            Self.logger.error("Failed to save SwiftData context during \(operation, privacy: .public): \(error.localizedDescription, privacy: .public)")
            statusMessage = "Save error during \(operation): \(error.localizedDescription)"
        }
    }

    // MARK: - Folder Path Boundary Helper

    /// Checks whether `filePath` is strictly inside `folderPath` (avoiding prefix collisions like `/Downloads2` matching `/Downloads`).
    public nonisolated static func matchesFolder(_ filePath: String, folderPath: String) -> Bool {
        let normalizedFolder = folderPath.hasSuffix("/") ? folderPath : folderPath + "/"
        return filePath == folderPath || filePath.hasPrefix(normalizedFolder)
    }

    // MARK: - Combined Scan (Priority Folders + Watched Folders + Spotlight)

    public func performFullScan(
        context: ModelContext,
        includeSpotlight: Bool = true,
        priorityFolders: [PriorityScanFolder] = []
    ) async {
        guard !isBusy else { return }
        lastScanNewCount = 0
        lastScanRemovedPaths = []
        if !priorityFolders.isEmpty {
            await scanPriorityFolders(priorityFolders, context: context)
        }
        await scanWatchedFolders(context: context)
        if includeSpotlight {
            await runSpotlightQuery(context: context)
        }
        let prunedPaths = await pruneMissingFilesAsync(
            context: context,
            scopeFolderPaths: nil,
            respectUnavailableVolumes: true,
            updateStatusMessage: false
        )
        if !prunedPaths.isEmpty {
            lastScanRemovedPaths.formUnion(prunedPaths)
        }
        if !lastScanRemovedPaths.isEmpty {
            let removedCount = lastScanRemovedPaths.count
            if lastScanNewCount > 0 {
                statusMessage = "Scan finished (\(lastScanNewCount) added, \(removedCount) removed)."
            } else {
                statusMessage = "Removed ^[\(removedCount) missing file](inflect: true) from library."
            }
        }
        await analyzeUnprocessedMeshes(context: context)
    }

    // MARK: - Priority Folder Scanner (Active / Selected Group Folders)

    @discardableResult
    public func scanPriorityFolders(
        _ targets: [PriorityScanFolder],
        context: ModelContext
    ) async -> Int {
        guard !isScanningFolders, !targets.isEmpty else { return 0 }
        isScanningFolders = true
        defer { isScanningFolders = false }

        // Deduplicate by standardized path, preferring recursive when both appear.
        var orderedKeys: [String] = []
        var mergedByPath: [String: PriorityScanFolder] = [:]
        for target in targets {
            let key = (target.url.path as NSString).standardizingPath
            if let existing = mergedByPath[key] {
                if target.recursive && !existing.recursive {
                    mergedByPath[key] = target
                }
            } else {
                orderedKeys.append(key)
                mergedByPath[key] = target
            }
        }
        let deduplicated = orderedKeys.compactMap { mergedByPath[$0] }

        let watchedFolders = (try? context.fetch(
            FetchDescriptor<WatchedFolder>(predicate: #Predicate { $0.isEnabled == true })
        )) ?? []
        let watchedPaths = watchedFolders.map(\.path)

        var totalAdded = 0
        for target in deduplicated {
            if Task.isCancelled { break }
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: target.url.path, isDirectory: &isDir),
                  isDir.boolValue else {
                continue
            }

            let displayName = target.url.lastPathComponent
            statusMessage = "Scanning \(displayName)..."

            let isInsideWatched = watchedPaths.contains { Self.matchesFolder(target.url.path, folderPath: $0) }
            let source: DiscoverySource = isInsideWatched ? .watchedFolder : .manual
            let candidates = await Self.enumerateFolderAsync(
                at: target.url,
                recursive: target.recursive,
                source: source
            )
            if Task.isCancelled { break }

            let added = ingestCandidates(candidates, into: context)
            totalAdded += added
        }

        if context.hasChanges {
            saveContext(context, operation: "priority folder scan")
        }
        if totalAdded > 0 {
            lastScanNewCount += totalAdded
            statusMessage = "Added ^[\(totalAdded) new 3D model](inflect: true) from folders."
        } else {
            statusMessage = "Folder up to date."
        }
        return totalAdded
    }

    // MARK: - Watched Folders Scanner

    public func scanWatchedFolders(context: ModelContext) async {
        guard !isScanningFolders else { return }
        isScanningFolders = true
        defer { isScanningFolders = false }
        statusMessage = "Scanning watched folders..."

        let descriptor = FetchDescriptor<WatchedFolder>(
            predicate: #Predicate { $0.isEnabled == true }
        )
        let folders: [WatchedFolder]
        do {
            folders = try context.fetch(descriptor)
        } catch {
            Self.logger.error("Failed to fetch watched folders: \(error.localizedDescription, privacy: .public)")
            statusMessage = "Failed to load watched folders."
            return
        }

        var totalAdded = 0
        var scannedFolderPaths: [String] = []
        for folder in folders {
            if Task.isCancelled { break }
            let folderURL = folder.url
            guard FileManager.default.fileExists(atPath: folder.path) else { continue }
            scannedFolderPaths.append(folder.path)
            statusMessage = "Scanning \(folder.displayName)..."

            let candidates = await Self.enumerateFolderRecursivelyAsync(at: folderURL, source: .watchedFolder)
            if Task.isCancelled { break }

            folder.lastScannedAt = Date()
            folder.discoveredFileCount = candidates.count

            let added = ingestCandidates(candidates, into: context)
            totalAdded += added
        }

        let prunedPaths = await pruneMissingFilesAsync(
            context: context,
            scopeFolderPaths: scannedFolderPaths,
            respectUnavailableVolumes: true,
            updateStatusMessage: false
        )
        if !prunedPaths.isEmpty {
            lastScanRemovedPaths.formUnion(prunedPaths)
        }

        saveContext(context, operation: "watched folder scan")
        lastScanNewCount += totalAdded
        let removedCount = lastScanRemovedPaths.count
        if lastScanNewCount > 0 && removedCount > 0 {
            statusMessage = "Updated library (\(lastScanNewCount) added, \(removedCount) removed)."
        } else if lastScanNewCount > 0 {
            statusMessage = "Added ^[\(lastScanNewCount) new 3D model](inflect: true) from folders."
        } else if removedCount > 0 {
            statusMessage = "Removed ^[\(removedCount) missing file](inflect: true) from library."
        } else {
            statusMessage = "Watched folders up to date."
        }
    }

    // MARK: - Spotlight (NSMetadataQuery) System-Wide Discovery

    public func runSpotlightQuery(context: ModelContext, timeoutSeconds: Double = 15.0) async {
        guard !isScanningSpotlight else { return }
        isScanningSpotlight = true
        defer {
            isScanningSpotlight = false
            self.metadataQuery = nil
        }
        statusMessage = "Searching macOS Spotlight for .stl and .3mf files..."

        let query = NSMetadataQuery()
        self.metadataQuery = query
        query.predicate = NSPredicate(
            format: "kMDItemFSName LIKE[c] '*.stl' OR kMDItemFSName LIKE[c] '*.3mf'"
        )
        query.searchScopes = [NSMetadataQueryUserHomeScope]

        var rawItems: [(path: String, size: Int64, modDate: Date, whereFroms: [String])] = []

        if !Task.isCancelled && query.start() {
            @MainActor
            final class WaitState {
                var hasResumed = false
                var query: NSMetadataQuery?
                var observer: NSObjectProtocol?
                var timeoutTask: Task<Void, Never>?
                var continuation: CheckedContinuation<Void, Never>?

                init(query: NSMetadataQuery) {
                    self.query = query
                }

                func finish(stopQuery: Bool = false) {
                    guard !hasResumed else { return }
                    hasResumed = true
                    if stopQuery {
                        query?.disableUpdates()
                        query?.stop()
                    }
                    query = nil
                    if let observer {
                        NotificationCenter.default.removeObserver(observer)
                    }
                    observer = nil
                    timeoutTask?.cancel()
                    timeoutTask = nil
                    let cont = continuation
                    continuation = nil
                    cont?.resume()
                }
            }

            let state = WaitState(query: query)

            await withTaskCancellationHandler {
                await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                    if Task.isCancelled {
                        state.query = nil
                        continuation.resume()
                        return
                    }
                    state.continuation = continuation
                    state.observer = NotificationCenter.default.addObserver(
                        forName: .NSMetadataQueryDidFinishGathering,
                        object: query,
                        queue: .main
                    ) { _ in
                        MainActor.assumeIsolated {
                            state.finish()
                        }
                    }

                    state.timeoutTask = Task { @MainActor in
                        try? await Task.sleep(for: .seconds(timeoutSeconds))
                        state.finish()
                    }
                }
            } onCancel: {
                Task { @MainActor in
                    state.finish(stopQuery: true)
                }
            }

            query.disableUpdates()
            query.stop()

            if !Task.isCancelled {
                let count = min(query.resultCount, 2500)
                rawItems.reserveCapacity(count)
                for i in 0..<count {
                    guard let item = query.result(at: i) as? NSMetadataItem,
                          let path = item.value(forAttribute: NSMetadataItemPathKey) as? String else {
                        continue
                    }
                    if Self.shouldSkipPath(path) { continue }
                    let ext = (path as NSString).pathExtension.lowercased()
                    guard PrintFileFormat.supportedExtensions.contains(ext) else { continue }

                    let size = (item.value(forAttribute: NSMetadataItemFSSizeKey) as? NSNumber)?.int64Value ?? 0
                    let modDate = (item.value(forAttribute: NSMetadataItemFSContentChangeDateKey) as? Date) ?? Date()
                    let whereFroms = (item.value(forAttribute: "kMDItemWhereFroms") as? [String]) ?? []
                    rawItems.append((path, size, modDate, whereFroms))
                }
            }
        }
        self.metadataQuery = nil

        guard !Task.isCancelled else {
            statusMessage = "Spotlight scan cancelled."
            return
        }

        // Read Finder tags off the main actor while cooperating with cancellation
        let candidates = await Self.buildSpotlightCandidatesAsync(from: rawItems)
        guard !Task.isCancelled else {
            statusMessage = "Spotlight scan cancelled."
            return
        }

        let added = ingestCandidates(candidates, into: context)
        saveContext(context, operation: "Spotlight scan")
        lastScanNewCount += added
        if lastScanNewCount > added {
            statusMessage = "Scan finished (\(candidates.count) found, \(lastScanNewCount) new)."
        } else {
            statusMessage = "Spotlight scan finished (\(candidates.count) found, \(added) new)."
        }
    }

    // MARK: - Manual File / Folder Import

    @discardableResult
    public func importURLs(_ urls: [URL], into context: ModelContext) async -> Int {
        var allCandidates: [DiscoveredFileCandidate] = []
        for url in urls {
            if Task.isCancelled { break }
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) else { continue }
            if isDir.boolValue {
                let sub = await Self.enumerateFolderRecursivelyAsync(at: url, source: .manual)
                allCandidates.append(contentsOf: sub)
            } else {
                let ext = url.pathExtension.lowercased()
                guard PrintFileFormat.supportedExtensions.contains(ext) else { continue }
                if let candidate = Self.makeCandidate(from: url, source: .manual) {
                    allCandidates.append(candidate)
                }
            }
        }

        let added = ingestCandidates(allCandidates, into: context)
        saveContext(context, operation: "file import")
        await analyzeUnprocessedMeshes(context: context)
        return added
    }

    // MARK: - Prune Missing & Unsupported Files

    @discardableResult
    public func pruneUnsupportedFormats(context: ModelContext) -> Int {
        let items = (try? context.fetch(FetchDescriptor<PrintFileItem>())) ?? []
        var removed = 0
        for item in items where !PrintFileFormat.supportedExtensions.contains(item.fileExtension.lowercased()) {
            context.delete(item)
            removed += 1
        }
        if removed > 0 {
            saveContext(context, operation: "pruning unsupported formats")
        }
        return removed
    }

    /// Normalizes `/private/var`, `/private/tmp`, and `/private/etc` prefixes so paths returned by
    /// `FileManager.enumerator` still match user-selected folder URLs even after a file is deleted on disk.
    private nonisolated static func normalizedComparisonPath(_ path: String) -> String {
        let standardized = (path as NSString).standardizingPath
        if standardized.hasPrefix("/private/var/") || standardized == "/private/var"
            || standardized.hasPrefix("/private/tmp/") || standardized == "/private/tmp"
            || standardized.hasPrefix("/private/etc/") || standardized == "/private/etc" {
            return String(standardized.dropFirst("/private".count))
        }
        return standardized
    }

    /// Expands folder paths to include their normalized and symlink-resolved forms so boundary checks match
    /// paths produced by `FileManager.enumerator` as well as user-selected URLs.
    private nonisolated static func expandedFolderPaths(_ folderPaths: [String]) -> [String] {
        var expanded: [String] = []
        expanded.reserveCapacity(folderPaths.count * 2)
        var seen = Set<String>()
        for path in folderPaths {
            let normalized = normalizedComparisonPath(path)
            if seen.insert(normalized).inserted {
                expanded.append(normalized)
            }
            let resolved = normalizedComparisonPath(URL(fileURLWithPath: path).resolvingSymlinksInPath().path)
            if seen.insert(resolved).inserted {
                expanded.append(resolved)
            }
        }
        return expanded
    }

    private nonisolated static func matchesAnyFolder(_ filePath: String, expandedFolders: [String]) -> Bool {
        let normalizedFile = normalizedComparisonPath(filePath)
        if expandedFolders.contains(where: { matchesFolder(normalizedFile, folderPath: $0) }) {
            return true
        }
        let resolvedFile = normalizedComparisonPath(URL(fileURLWithPath: filePath).resolvingSymlinksInPath().path)
        if resolvedFile != normalizedFile {
            return expandedFolders.contains(where: { matchesFolder(resolvedFile, folderPath: $0) })
        }
        return false
    }

    /// Returns `true` when `filePath` is safe to auto-prune during refresh scans:
    /// - The file does not exist on disk and has no macOS iCloud evicted placeholder (`.\(name).icloud`).
    /// - If it lives on an external/network volume (`/Volumes/<Name>/...`), that volume is still mounted.
    /// - If it belongs to one or more configured watched folders, at least one matching watched folder root still exists on disk.
    public nonisolated static func shouldAutoPruneMissingFile(
        at filePath: String,
        watchedFolderPaths: [String] = []
    ) -> Bool {
        let fm = FileManager.default
        guard !fm.fileExists(atPath: filePath) else { return false }

        let url = URL(fileURLWithPath: filePath)
        let icloudPlaceholder = url
            .deletingLastPathComponent()
            .appendingPathComponent(".\(url.lastPathComponent).icloud")
            .path
        if fm.fileExists(atPath: icloudPlaceholder) {
            return false
        }

        let standardized = normalizedComparisonPath(filePath)
        if standardized.hasPrefix("/Volumes/") {
            let remainder = standardized.dropFirst("/Volumes/".count)
            if let volumeName = remainder.split(separator: "/", maxSplits: 1).first, !volumeName.isEmpty {
                let volumeRoot = "/Volumes/\(volumeName)"
                if !fm.fileExists(atPath: volumeRoot) {
                    return false
                }
            }
        }

        let expandedWatched = expandedFolderPaths(watchedFolderPaths)
        let resolvedFile = normalizedComparisonPath(url.resolvingSymlinksInPath().path)
        let matchingWatchedRoots = expandedWatched.filter {
            matchesFolder(standardized, folderPath: $0) || matchesFolder(resolvedFile, folderPath: $0)
        }
        if !matchingWatchedRoots.isEmpty {
            let hasAccessibleRoot = matchingWatchedRoots.contains { fm.fileExists(atPath: $0) }
            if !hasAccessibleRoot {
                return false
            }
        }

        return true
    }

    @discardableResult
    public func pruneMissingFiles(context: ModelContext) -> Int {
        pruneMissingFilePaths(
            context: context,
            respectUnavailableVolumes: false,
            updateStatusMessage: true
        ).count
    }

    @discardableResult
    public func pruneMissingFilePaths(
        context: ModelContext,
        scopeFolderPaths: [String]? = nil,
        respectUnavailableVolumes: Bool = false,
        updateStatusMessage: Bool = true
    ) -> Set<String> {
        let items = (try? context.fetch(FetchDescriptor<PrintFileItem>())) ?? []
        let watchedPaths = (try? context.fetch(FetchDescriptor<WatchedFolder>()))?.map(\.path) ?? []
        let expandedScope = scopeFolderPaths.map { Self.expandedFolderPaths($0) }
        let fm = FileManager.default
        var removedPaths = Set<String>()

        for item in items {
            if let expandedScope {
                guard !expandedScope.isEmpty,
                      Self.matchesAnyFolder(item.filePath, expandedFolders: expandedScope) else {
                    continue
                }
            }
            let shouldRemove: Bool = respectUnavailableVolumes
                ? Self.shouldAutoPruneMissingFile(at: item.filePath, watchedFolderPaths: watchedPaths)
                : !fm.fileExists(atPath: item.filePath)
            if shouldRemove {
                removedPaths.insert(item.filePath)
                context.delete(item)
            }
        }

        if !removedPaths.isEmpty {
            saveContext(context, operation: "pruning missing files")
            if updateStatusMessage {
                statusMessage = "Removed ^[\(removedPaths.count) missing file](inflect: true) from library."
            }
        } else if updateStatusMessage {
            statusMessage = "All library files are present on disk."
        }
        return removedPaths
    }

    @discardableResult
    public func pruneMissingFilesAsync(
        context: ModelContext,
        scopeFolderPaths: [String]? = nil,
        respectUnavailableVolumes: Bool = true,
        updateStatusMessage: Bool = false
    ) async -> Set<String> {
        if let scopeFolderPaths, scopeFolderPaths.isEmpty {
            return []
        }

        let items = (try? context.fetch(FetchDescriptor<PrintFileItem>())) ?? []
        guard !items.isEmpty else { return [] }

        let watchedPaths = (try? context.fetch(FetchDescriptor<WatchedFolder>()))?.map(\.path) ?? []
        let expandedScope = scopeFolderPaths.map { Self.expandedFolderPaths($0) }
        let candidatePaths: [String] = items.compactMap { item in
            if let expandedScope,
               !Self.matchesAnyFolder(item.filePath, expandedFolders: expandedScope) {
                return nil
            }
            return item.filePath
        }
        guard !candidatePaths.isEmpty else { return [] }

        let missingPaths = await Self.findMissingFilePathsAsync(
            filePaths: candidatePaths,
            watchedFolderPaths: watchedPaths,
            respectUnavailableVolumes: respectUnavailableVolumes
        )
        guard !Task.isCancelled, !missingPaths.isEmpty else {
            if updateStatusMessage && !Task.isCancelled {
                statusMessage = "All library files are present on disk."
            }
            return []
        }

        let currentItems = (try? context.fetch(FetchDescriptor<PrintFileItem>())) ?? []
        var removedPaths = Set<String>()
        for item in currentItems where missingPaths.contains(item.filePath) {
            removedPaths.insert(item.filePath)
            context.delete(item)
        }

        if !removedPaths.isEmpty {
            saveContext(context, operation: "pruning missing files")
            if updateStatusMessage {
                statusMessage = "Removed ^[\(removedPaths.count) missing file](inflect: true) from library."
            }
        }
        return removedPaths
    }

    // MARK: - Candidate Ingestion & Smart Auto-Categorization

    private func ingestCandidates(_ candidates: [DiscoveredFileCandidate], into context: ModelContext) -> Int {
        guard !candidates.isEmpty else { return 0 }

        let existingItems: [PrintFileItem]
        do {
            existingItems = try context.fetch(FetchDescriptor<PrintFileItem>())
        } catch {
            Self.logger.error("Failed to fetch existing items before ingestion: \(error.localizedDescription, privacy: .public)")
            return 0
        }
        var existingByPath = Dictionary(uniqueKeysWithValues: existingItems.map { ($0.filePath, $0) })
        var existingByCanonicalPath: [String: PrintFileItem] = [:]
        existingByCanonicalPath.reserveCapacity(existingItems.count)
        for item in existingItems {
            let canonical = URL(fileURLWithPath: item.filePath).resolvingSymlinksInPath().path
            existingByCanonicalPath[canonical] = item
        }

        let categories = (try? context.fetch(FetchDescriptor<PrintCategory>())) ?? []
        var addedCount = 0

        for candidate in candidates {
            let canonicalCandidatePath = URL(fileURLWithPath: candidate.filePath).resolvingSymlinksInPath().path
            if let existing = existingByPath[candidate.filePath] ?? existingByCanonicalPath[canonicalCandidatePath] {
                if existing.fileSize != candidate.fileSize || existing.dateModified != candidate.dateModified {
                    existing.fileSize = candidate.fileSize
                    existing.dateModified = candidate.dateModified
                    existing.meshAnalyzed = false
                    existing.surfaceAreaCm2 = 0
                }
                if !candidate.finderTags.isEmpty {
                    let merged = Set(existing.tags).union(candidate.finderTags)
                    existing.tags = Array(merged).sorted()
                }
                let existingURLBlank = existing.sourceURL?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true
                if let discoveredURL = candidate.sourceURL {
                    let canUpgradeBareOrigin = DownloadProvenanceService.isBareOriginURL(existing.sourceURL)
                        && !DownloadProvenanceService.isBareOriginURL(discoveredURL)
                    if existingURLBlank || canUpgradeBareOrigin {
                        existing.sourceURL = discoveredURL
                    }
                }
                if (existing.designer?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true),
                   let discoveredDesigner = candidate.designer {
                    existing.designer = discoveredDesigner
                }
                if (existing.license?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true),
                   let discoveredLicense = candidate.license {
                    existing.license = discoveredLicense
                }
            } else {
                let autoCat = Self.suggestCategory(
                    fileName: candidate.fileName,
                    filePath: candidate.filePath,
                    finderTags: candidate.finderTags,
                    availableCategories: categories
                )
                let newItem = PrintFileItem(
                    filePath: candidate.filePath,
                    fileName: candidate.fileName,
                    fileExtension: candidate.fileExtension,
                    fileSize: candidate.fileSize,
                    dateModified: candidate.dateModified,
                    discoverySource: candidate.source,
                    category: autoCat,
                    tags: candidate.finderTags,
                    sourceURL: candidate.sourceURL,
                    designer: candidate.designer,
                    license: candidate.license
                )
                context.insert(newItem)
                existingByPath[candidate.filePath] = newItem
                existingByCanonicalPath[canonicalCandidatePath] = newItem
                addedCount += 1
            }
        }
        return addedCount
    }

    /// Runs keyword heuristics to auto-categorize uncategorized items.
    @discardableResult
    public func autoCategorizeUncategorized(context: ModelContext) -> Int {
        let items = (try? context.fetch(FetchDescriptor<PrintFileItem>())) ?? []
        let categories = (try? context.fetch(FetchDescriptor<PrintCategory>())) ?? []
        var updatedCount = 0

        for item in items where item.category == nil {
            if let match = Self.suggestCategory(
                fileName: item.fileName,
                filePath: item.filePath,
                finderTags: item.tags,
                availableCategories: categories
            ) {
                item.category = match
                updatedCount += 1
            }
        }
        saveContext(context, operation: "auto-categorization")
        return updatedCount
    }

    public static func suggestCategory(
        fileName: String,
        filePath: String,
        finderTags: [String],
        availableCategories: [PrintCategory]
    ) -> PrintCategory? {
        let haystack = "\(fileName) \(URL(fileURLWithPath: filePath).deletingLastPathComponent().lastPathComponent) \(finderTags.joined(separator: " "))".lowercased()

        // First check if a Finder tag directly matches a category name
        for cat in availableCategories {
            if finderTags.contains(where: { $0.caseInsensitiveCompare(cat.name) == .orderedSame }) {
                return cat
            }
        }

        let rules: [(categorySubstring: String, keywords: [String])] = [
            ("Organizers", ["gridfinity", "multiboard", "bin", "organizer", "tray", "drawer", "box", "holder", "container", "divider", "rack", "spool"]),
            ("Calibration", ["benchy", "calibration", "calicat", "temp_tower", "temptower", "retraction", "tolerance", "xyz", "test", "first_layer"]),
            ("Miniatures", ["mini", "miniature", "dragon", "figurine", "statue", "bust", "dnd", "tabletop", "character", "monster", "articulated"]),
            ("Functional", ["gear", "bracket", "adapter", "clip", "hinge", "clamp", "bushing", "spacer", "bolt", "nut", "knob", "enclosure", "duct", "fan"]),
            ("Household", ["mount", "wall", "hook", "stand", "planter", "vase", "coaster", "lamp", "cable", "kitchen", "bath", "phone"]),
            ("Cosplay", ["helmet", "mask", "sword", "armor", "prop", "blaster", "cosplay", "shield", "wand"])
        ]

        for rule in rules {
            if rule.keywords.contains(where: { haystack.contains($0) }) {
                if let match = availableCategories.first(where: { $0.name.localizedCaseInsensitiveContains(rule.categorySubstring) }) {
                    return match
                }
            }
        }
        return nil
    }

    // MARK: - Background 3D Mesh Geometry Analyzer

    public func analyzeUnprocessedMeshes(context: ModelContext) async {
        guard !isAnalyzingMeshes else { return }
        let descriptor = FetchDescriptor<PrintFileItem>(
            predicate: #Predicate { $0.meshAnalyzed == false || $0.surfaceAreaCm2 == 0 }
        )
        let pending: [PrintFileItem]
        do {
            pending = try context.fetch(descriptor)
        } catch {
            Self.logger.error("Failed to fetch pending meshes for analysis: \(error.localizedDescription, privacy: .public)")
            return
        }
        guard !pending.isEmpty else { return }

        isAnalyzingMeshes = true
        defer { isAnalyzingMeshes = false }
        analyzedProgress = 0
        let total = pending.count
        let chunkSize = 12

        var processed = 0
        while processed < total {
            if Task.isCancelled { break }
            let end = min(processed + chunkSize, total)
            let chunk = Array(pending[processed..<end])
            let urls = chunk.map(\.fileURL)

            // Analyze chunk off the main actor while inheriting cancellation from the parent task
            let results = await Self.analyzeMetadataChunkAsync(urls: urls)

            for (offset, meta) in results.enumerated() {
                let item = chunk[offset]
                guard !item.isDeleted else { continue }
                if let meta {
                    item.vertexCount = meta.vertexCount
                    item.triangleCount = meta.triangleCount
                    item.dimensionX = meta.dimensionX
                    item.dimensionY = meta.dimensionY
                    item.dimensionZ = meta.dimensionZ
                    item.estimatedVolumeCm3 = meta.volumeCm3
                    // Use -1 sentinel when surface area is unavailable (e.g. ModelIO fallback) so this item is not re-analyzed forever
                    item.surfaceAreaCm2 = meta.surfaceAreaCm2 > 0 ? meta.surfaceAreaCm2 : -1
                    item.embeddedSubModelCount = meta.subModelCount
                } else {
                    item.surfaceAreaCm2 = -1
                }
                item.meshAnalyzed = true
            }

            processed += results.count
            analyzedProgress = Double(processed) / Double(total)
            saveContext(context, operation: "mesh analysis")
            if Task.isCancelled { break }
            await Task.yield()
        }

        statusMessage = "Ready"
    }

    // MARK: - Off-Main-Actor Cooperative Async Helpers

    private nonisolated static func enumerateFolderRecursivelyAsync(
        at folderURL: URL,
        source: DiscoverySource
    ) async -> [DiscoveredFileCandidate] {
        enumerateFolder(at: folderURL, recursive: true, source: source)
    }

    private nonisolated static func enumerateFolderAsync(
        at folderURL: URL,
        recursive: Bool,
        source: DiscoverySource
    ) async -> [DiscoveredFileCandidate] {
        enumerateFolder(at: folderURL, recursive: recursive, source: source)
    }

    private nonisolated static func findMissingFilePathsAsync(
        filePaths: [String],
        watchedFolderPaths: [String],
        respectUnavailableVolumes: Bool
    ) async -> Set<String> {
        var missing = Set<String>()
        let fm = FileManager.default
        for path in filePaths {
            if Task.isCancelled { break }
            let shouldRemove: Bool = respectUnavailableVolumes
                ? shouldAutoPruneMissingFile(at: path, watchedFolderPaths: watchedFolderPaths)
                : !fm.fileExists(atPath: path)
            if shouldRemove {
                missing.insert(path)
            }
        }
        return missing
    }

    private nonisolated static func buildSpotlightCandidatesAsync(
        from rawItems: [(path: String, size: Int64, modDate: Date, whereFroms: [String])]
    ) async -> [DiscoveredFileCandidate] {
        var candidates: [DiscoveredFileCandidate] = []
        candidates.reserveCapacity(rawItems.count)
        let fm = FileManager.default
        for entry in rawItems {
            if Task.isCancelled { break }
            guard fm.fileExists(atPath: entry.path) else { continue }
            let url = URL(fileURLWithPath: entry.path)
            let tags = FinderTagService.readTags(for: url)
            let provenance = DownloadProvenanceService.readProvenance(
                for: url,
                spotlightWhereFroms: entry.whereFroms
            )
            candidates.append(
                DiscoveredFileCandidate(
                    filePath: entry.path,
                    fileName: url.lastPathComponent,
                    fileExtension: url.pathExtension.lowercased(),
                    fileSize: entry.size,
                    dateModified: entry.modDate,
                    source: .spotlight,
                    finderTags: tags,
                    sourceURL: provenance.sourceURL,
                    designer: provenance.designer,
                    license: provenance.license
                )
            )
        }
        return candidates
    }

    private nonisolated static func analyzeMetadataChunkAsync(urls: [URL]) async -> [MeshMetadata?] {
        var out: [MeshMetadata?] = []
        out.reserveCapacity(urls.count)
        for url in urls {
            if Task.isCancelled { break }
            out.append(await MeshLoaderService.analyzeMetadata(at: url))
        }
        return out
    }

    // MARK: - File System Enumeration Helpers

    public nonisolated static func enumerateFolderRecursively(
        at folderURL: URL,
        source: DiscoverySource
    ) -> [DiscoveredFileCandidate] {
        enumerateFolder(at: folderURL, recursive: true, source: source)
    }

    public nonisolated static func enumerateFolder(
        at folderURL: URL,
        recursive: Bool,
        source: DiscoverySource
    ) -> [DiscoveredFileCandidate] {
        var results: [DiscoveredFileCandidate] = []
        let keys: [URLResourceKey] = [.isRegularFileKey, .isDirectoryKey, .fileSizeKey, .contentModificationDateKey]
        var options: FileManager.DirectoryEnumerationOptions = [.skipsHiddenFiles, .skipsPackageDescendants]
        if !recursive {
            options.insert(.skipsSubdirectoryDescendants)
        }
        guard let enumerator = FileManager.default.enumerator(
            at: folderURL,
            includingPropertiesForKeys: keys,
            options: options
        ) else {
            return []
        }

        for case let fileURL as URL in enumerator {
            if Task.isCancelled { break }
            let path = fileURL.path
            if shouldSkipPath(path) {
                if recursive {
                    enumerator.skipDescendants()
                }
                continue
            }
            let ext = fileURL.pathExtension.lowercased()
            guard PrintFileFormat.supportedExtensions.contains(ext) else { continue }
            if let candidate = makeCandidate(from: fileURL, source: source) {
                results.append(candidate)
            }
        }
        return results
    }

    public nonisolated static func makeCandidate(from url: URL, source: DiscoverySource) -> DiscoveredFileCandidate? {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]
        guard let values = try? url.resourceValues(forKeys: keys),
              values.isRegularFile == true else {
            return nil
        }
        let size = Int64(values.fileSize ?? 0)
        let modified = values.contentModificationDate ?? Date()
        let tags = FinderTagService.readTags(for: url)
        let provenance = DownloadProvenanceService.readProvenance(for: url)
        return DiscoveredFileCandidate(
            filePath: url.path,
            fileName: url.lastPathComponent,
            fileExtension: url.pathExtension.lowercased(),
            fileSize: size,
            dateModified: modified,
            source: source,
            finderTags: tags,
            sourceURL: provenance.sourceURL,
            designer: provenance.designer,
            license: provenance.license
        )
    }

    /// Clears all category assignments, tags, and notes from every indexed model and deletes all categories.
    /// Optionally restores the default category seeds immediately. Never modifies or deletes 3D files on disk.
    @discardableResult
    public func clearAllOrganizationMetadata(
        context: ModelContext,
        restoreDefaultCategories: Bool = false
    ) -> (clearedItems: Int, deletedCategories: Int) {
        let items = (try? context.fetch(FetchDescriptor<PrintFileItem>())) ?? []
        var clearedItems = 0
        for item in items {
            let hadMetadata = item.category != nil || !item.tags.isEmpty || !item.notes.isEmpty
            item.category = nil
            item.tags = []
            item.notes = ""
            if hadMetadata {
                clearedItems += 1
            }
        }

        let existingCategories = (try? context.fetch(FetchDescriptor<PrintCategory>())) ?? []
        let deletedCategories = existingCategories.count
        for category in existingCategories {
            context.delete(category)
        }

        if restoreDefaultCategories {
            for (idx, seed) in PrintCategory.defaultSeeds.enumerated() {
                let cat = PrintCategory(
                    name: seed.name,
                    iconName: seed.icon,
                    colorHex: seed.hex,
                    sortOrder: idx
                )
                context.insert(cat)
            }
        }

        saveContext(context, operation: "clearing organization metadata")
        statusMessage = restoreDefaultCategories
            ? "Cleared metadata on ^[\(clearedItems) model](inflect: true) and restored ^[\(PrintCategory.defaultSeeds.count) default category](inflect: true)."
            : "Cleared metadata on ^[\(clearedItems) model](inflect: true) and removed ^[\(deletedCategories) category](inflect: true)."
        return (clearedItems, deletedCategories)
    }

    public nonisolated static func shouldSkipPath(_ path: String) -> Bool {
        let ignoredSegments = [
            "/.Trash/",
            "/.Trashes/",
            "/Library/Caches/",
            "/Library/Application Support/CrashReporter/",
            "/node_modules/",
            "/.git/",
            "/.build/",
            "/DerivedData/"
        ]
        return ignoredSegments.contains { path.contains($0) }
    }
}

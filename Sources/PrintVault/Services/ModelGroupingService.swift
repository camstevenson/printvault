import Foundation

// MARK: - Model Group & Browser Entry

public enum ModelGroupReason: String, Sendable, Equatable {
    case projectFolder = "Project Folder"
    case sharedStem = "Multi-Part Set"
}

public struct ModelGroup: Identifiable {
    public let id: String
    public let title: String
    public let items: [PrintFileItem]
    public let primaryItem: PrintFileItem
    public let reason: ModelGroupReason

    public var totalFileSize: Int64 {
        items.reduce(0) { $0 + $1.fileSize }
    }

    public var formattedTotalFileSize: String {
        ByteCountFormatter.string(fromByteCount: totalFileSize, countStyle: .file)
    }

    public var sharedCategory: PrintCategory? {
        let nonNil = items.compactMap(\.category)
        guard let first = nonNil.first else { return nil }
        let allSame = nonNil.allSatisfy { $0.id == first.id }
        return allSame ? first : nil
    }

    public var hasFavorite: Bool {
        items.contains(where: \.isFavorite)
    }

    public var printStatusSummary: GroupPrintStatusSummary {
        GroupPrintStatusSummary(items: items)
    }

    public var formats: [PrintFileFormat] {
        var seen = Set<PrintFileFormat>()
        var out: [PrintFileFormat] = []
        for item in items where seen.insert(item.format).inserted {
            out.append(item.format)
        }
        return out
    }

    /// The resolved project root folder URL for `.projectFolder` groups (even when parts live inside
    /// nested color, print-variant, or sub-assembly folders), falling back to the primary item's parent directory.
    public var containerFolderURL: URL {
        if reason == .projectFolder, id.hasPrefix("folder:") {
            let folderPath = String(id.dropFirst("folder:".count))
            if !folderPath.isEmpty {
                return URL(fileURLWithPath: folderPath, isDirectory: true)
            }
        }
        return primaryItem.fileURL.deletingLastPathComponent()
    }
}

public enum BrowserEntry: Identifiable {
    case single(PrintFileItem)
    case group(ModelGroup)

    public var id: String {
        switch self {
        case .single(let item): return "single:\(item.filePath)"
        case .group(let group): return group.id
        }
    }

    public var primaryItem: PrintFileItem {
        switch self {
        case .single(let item): return item
        case .group(let group): return group.primaryItem
        }
    }

    public var allItems: [PrintFileItem] {
        switch self {
        case .single(let item): return [item]
        case .group(let group): return group.items
        }
    }
}

// MARK: - ModelGroupingService

public enum ModelGroupingService {

    /// Wrapper subfolders commonly created by Thingiverse, Printables, MakerWorld, Cults3D, and multi-part project archives.
    private static let wrapperFolderNames: Set<String> = [
        "files", "stl", "stls", "stl files", "3mf", "3mfs", "3mf files", "models", "parts", "meshes",
        "presupported", "pre-supported", "pre_supported", "supported", "unsupported",
        "no supports", "no_supports", "no-supports", "with supports", "with_supports", "without supports", "without_supports",
        "plates", "print files", "model files", "components", "pieces",
        "v1", "v2", "v3", "print", "prints", "resources",
        "optional", "extras", "extra", "hardware", "accessories", "assembly", "assemblies",
        "test", "tests", "testing", "test prints", "test_prints", "sizing", "calibration",
        "split", "cut", "hollow", "solid", "fixed", "repaired", "original", "modified",
        "alt", "alternate", "options", "variants"
    ]

    /// Filament colors and materials commonly used as per-color/per-material print subfolders inside a multi-part project.
    private static let filamentColorOrMaterialCoreWords: Set<String> = [
        "black", "white", "gold", "silver", "gray", "grey", "red", "blue", "green",
        "yellow", "orange", "purple", "pink", "brown", "tan", "beige", "ivory", "cream",
        "cyan", "magenta", "teal", "navy", "maroon", "olive", "lime", "indigo", "violet",
        "bronze", "copper", "brass", "chrome", "clear", "transparent", "translucent", "glow",
        "wood", "marble",
        "pla", "pla+", "petg", "abs", "asa", "tpu", "nylon", "pc", "hips", "pva", "cf"
    ]

    /// Modifiers that may accompany filament color/material subfolder names (e.g. `Matte Black`, `Silk Gold`, `Color 1 Gold`).
    private static let filamentColorOrMaterialModifiers: Set<String> = [
        "dark", "light", "bright", "deep", "pale", "matte", "silk", "glossy", "shiny",
        "metallic", "sparkle", "glitter", "galaxy", "pastel", "neon", "solid",
        "color", "colour", "colors", "colours", "filament", "accent", "primary", "secondary"
    ]

    /// Generic catch-all folders whose direct contents should never be blindly grouped together.
    private static let genericContainerNames: Set<String> = [
        "downloads", "documents", "desktop", "home", "users", "shared",
        "3d prints", "3d printing", "3d print", "3d models", "3d", "prints", "models",
        "stl", "stls", "stl files", "3mf", "3mf files", "gcode", "gcodes", "thing", "things", "workspaces",
        "misc", "miscellaneous", "other", "unsorted", "temp", "tmp", "new folder",
        "to print", "printvault sample models", "icloud drive", "dropbox",
        "google drive", "onedrive", "archive", "backups", "files", "parts",
        "my prints", "my models", "all models", "collections", "library"
    ]

    /// Common assembly/multi-part tokens indicating parts of a single build rather than unrelated models.
    private static let assemblyPartTokens: Set<String> = [
        "part", "piece", "plate", "assembly", "complete", "full", "combined",
        "left", "right", "top", "bottom", "front", "back", "upper", "lower",
        "inner", "outer", "mid", "middle", "center", "side", "end",
        "body", "base", "lid", "cover", "cap", "frame", "shell", "core", "housing",
        "head", "torso", "chest", "arm", "leg", "hand", "foot", "wing", "tail", "horn",
        "visor", "jaw", "neck", "stand", "insert", "tray", "drawer", "divider",
        "pin", "peg", "clip", "ring", "rim", "handle", "grip", "blade", "hilt", "guard",
        "pommel", "door", "panel", "wall", "roof", "floor", "gate", "arch", "pillar",
        "nut", "bolt", "screw", "clamp", "knob", "bracket", "hinge", "plug", "track",
        "joint", "button", "mount", "spacer", "washer", "gear", "shaft", "axle", "collar",
        "connector", "latch", "socket", "chassis", "rail", "brace", "wheel",
        "forearm", "shoulder", "elbow", "knee", "waist", "belly", "pelvis", "thigh", "shin",
        "seat", "dome", "faceplate", "pad", "case", "screen", "tester",
        "supported", "presupported", "unsupported", "hollow", "solid", "split", "cut",
        "solo", "mini", "copy", "flat", "recessed", "no-support", "nosupport"
    ]

    /// Tokens that are valid explicit part suffixes (e.g. `tower_top`, `dragon_base`) when stripping stems.
    private static let stemSuffixTokens: Set<String> = [
        "part", "pt", "piece", "plate", "assembly", "complete", "full", "combined",
        "left", "right", "top", "bottom", "front", "back", "upper", "lower",
        "inner", "outer", "mid", "middle", "center", "side", "end",
        "body", "base", "lid", "cover", "cap", "frame", "shell", "core",
        "head", "torso", "arm", "leg", "hand", "foot", "wing", "tail",
        "stand", "insert", "tray", "divider", "clip", "handle", "blade", "pommel",
        "door", "wall", "roof", "floor", "plug", "hinge", "clips", "solo",
        "supported", "presupported", "unsupported", "hollow", "solid", "split", "cut",
        "fdm", "mmu", "copy", "version", "ver", "rev", "final", "fixed", "remix", "alt"
    ]

    /// Non-distinctive stop words excluded when testing token overlap between filenames and folder names.
    private static let stopWords: Set<String> = [
        "the", "and", "for", "with", "from", "stl", "3mf", "file", "files",
        "model", "models", "print", "prints", "3d", "mesh", "object", "new",
        "final", "fixed", "repaired", "scaled", "remix", "version", "ver", "rev",
        "mm", "cm", "inch", "mini", "big", "small", "large", "medium", "test",
        "fdm", "unsupported", "supported", "presupported", "free", "pack", "all"
    ]

    /// Lightweight `Sendable` snapshot of a `PrintFileItem` so grouping heuristics and disk companion checks
    /// can execute completely off the main actor without touching SwiftData `@Model` instances off-thread.
    private struct GroupingItemSnapshot: Sendable {
        let index: Int
        let filePath: String
        let fileName: String
        let displayTitle: String
        let fileSize: Int64
        let categoryID: UUID?

        var fileURL: URL {
            URL(fileURLWithPath: filePath)
        }
    }

    private struct ResolvedGroupPlan: Sendable {
        let id: String
        let title: String
        let memberIndices: [Int]
        let primaryIndex: Int
        let reason: ModelGroupReason
        let sortRank: Int
    }

    private enum ResolvedEntryPlan: Sendable {
        case single(index: Int, sortRank: Int)
        case group(ResolvedGroupPlan)

        var sortRank: Int {
            switch self {
            case .single(_, let rank): return rank
            case .group(let plan): return plan.sortRank
            }
        }
    }

    private nonisolated static func makeExcludedRoots(watchedFolderPaths: [String]) -> Set<String> {
        let normalizedWatchedRoots = Set(watchedFolderPaths.map { normalizeDirPath($0) })
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return normalizedWatchedRoots.union([
            normalizeDirPath(home),
            normalizeDirPath("\(home)/Downloads"),
            normalizeDirPath("\(home)/Documents"),
            normalizeDirPath("\(home)/Desktop")
        ])
    }

    /// Groups related 3D print files asynchronously off the main actor (keeping regexes and companion-file
    /// disk checks off the UI thread) while preserving the incoming sort order of `items`.
    @MainActor
    public static func groupItemsAsync(
        _ items: [PrintFileItem],
        watchedFolderPaths: [String]
    ) async -> [BrowserEntry] {
        guard items.count > 1 else {
            return items.map { .single($0) }
        }
        let snapshots = items.enumerated().map { idx, item in
            GroupingItemSnapshot(
                index: idx,
                filePath: item.filePath,
                fileName: item.fileName,
                displayTitle: item.displayTitle,
                fileSize: item.fileSize,
                categoryID: item.category?.id
            )
        }
        let plans = await computeGroupPlansOffMain(
            snapshots: snapshots,
            watchedFolderPaths: watchedFolderPaths
        )
        guard !Task.isCancelled else { return [] }
        return materializeEntries(from: plans, items: items)
    }

    /// Groups related 3D print files into multi-part `ModelGroup`s while keeping dissimilar files standalone.
    /// Preserves the incoming sort order of `items`.
    @MainActor
    public static func groupItems(
        _ items: [PrintFileItem],
        watchedFolderPaths: [String]
    ) -> [BrowserEntry] {
        guard items.count > 1 else {
            return items.map { .single($0) }
        }
        let snapshots = items.enumerated().map { idx, item in
            GroupingItemSnapshot(
                index: idx,
                filePath: item.filePath,
                fileName: item.fileName,
                displayTitle: item.displayTitle,
                fileSize: item.fileSize,
                categoryID: item.category?.id
            )
        }
        let plans = computeGroupPlans(
            snapshots: snapshots,
            watchedFolderPaths: watchedFolderPaths
        )
        return materializeEntries(from: plans, items: items)
    }

    @MainActor
    private static func materializeEntries(
        from plans: [ResolvedEntryPlan],
        items: [PrintFileItem]
    ) -> [BrowserEntry] {
        plans.compactMap { plan in
            switch plan {
            case .single(let idx, _):
                guard idx < items.count else { return nil }
                return .single(items[idx])
            case .group(let groupPlan):
                let members = groupPlan.memberIndices.compactMap { $0 < items.count ? items[$0] : nil }
                guard !members.isEmpty else { return nil }
                let primary = groupPlan.primaryIndex < items.count ? items[groupPlan.primaryIndex] : members[0]
                return .group(
                    ModelGroup(
                        id: groupPlan.id,
                        title: groupPlan.title,
                        items: members,
                        primaryItem: primary,
                        reason: groupPlan.reason
                    )
                )
            }
        }
    }

    private nonisolated static func computeGroupPlansOffMain(
        snapshots: [GroupingItemSnapshot],
        watchedFolderPaths: [String]
    ) async -> [ResolvedEntryPlan] {
        computeGroupPlans(snapshots: snapshots, watchedFolderPaths: watchedFolderPaths)
    }

    private nonisolated static func computeGroupPlans(
        snapshots: [GroupingItemSnapshot],
        watchedFolderPaths: [String]
    ) -> [ResolvedEntryPlan] {
        guard snapshots.count > 1 else {
            return snapshots.map { .single(index: $0.index, sortRank: $0.index) }
        }

        let excludedRoots = makeExcludedRoots(watchedFolderPaths: watchedFolderPaths)

        // Step 1: Bucket items by their resolved "project folder"
        // (unwrapping archive `files/`/`STLs/`, print-variant `FDM_Multi_Color/`, filament color `gold/`/`black/`, plate/test wrappers)
        struct FolderBucket {
            let folderPath: String
            let folderName: String
            var items: [GroupingItemSnapshot] = []
            var hadWrapperSubfolder: Bool = false
        }

        var buckets: [String: FolderBucket] = [:]
        for item in snapshots {
            if Task.isCancelled { return [] }
            let (projectFolderURL, unwrapped) = resolveProjectFolder(
                for: item.fileURL,
                excludedRoots: excludedRoots
            )
            let key = normalizeDirPath(projectFolderURL.path)
            var bucket = buckets[key] ?? FolderBucket(
                folderPath: key,
                folderName: projectFolderURL.lastPathComponent
            )
            bucket.items.append(item)
            if unwrapped { bucket.hadWrapperSubfolder = true }
            buckets[key] = bucket
        }

        var formedGroups: [ResolvedGroupPlan] = []
        var groupedIndices = Set<Int>()
        var companionFileCache: [String: Bool] = [:]
        var claimedProjectPaths = Set<String>()
        var collectionBoundaryPaths = Set<String>()

        func markAncestorsAsCollectionBoundary(of folderPath: String) {
            var current = URL(fileURLWithPath: folderPath).deletingLastPathComponent()
            for _ in 0..<12 {
                let norm = normalizeDirPath(current.path)
                if norm == "/" || norm == folderPath { break }
                if !collectionBoundaryPaths.insert(norm).inserted { break }
                if excludedRoots.contains(norm) { break }
                current = current.deletingLastPathComponent()
            }
        }

        func appendProjectGroup(
            folderPath: String,
            folderName: String,
            members: [GroupingItemSnapshot]
        ) {
            let sortedMembers = sortPartsInsideGroup(members)
            let primary = pickPrimaryItem(from: sortedMembers)
            let bestRank = sortedMembers.map(\.index).min() ?? Int.max
            let group = ResolvedGroupPlan(
                id: "folder:\(folderPath)",
                title: cleanDisplayTitle(folderName),
                memberIndices: sortedMembers.map(\.index),
                primaryIndex: primary.index,
                reason: .projectFolder,
                sortRank: bestRank
            )
            formedGroups.append(group)
            for member in sortedMembers { groupedIndices.insert(member.index) }
        }

        func cachedHasArchiveCompanions(at path: String) -> Bool {
            if let cached = companionFileCache[path] { return cached }
            let checked = hasArchiveCompanionFiles(at: path)
            companionFileCache[path] = checked
            return checked
        }

        func validStrictAncestors(of folderPath: String) -> [(path: String, name: String)] {
            var result: [(path: String, name: String)] = []
            var current = URL(fileURLWithPath: folderPath).deletingLastPathComponent()
            for _ in 0..<6 {
                let norm = normalizeDirPath(current.path)
                let name = current.lastPathComponent
                if norm == "/" || norm == folderPath { break }
                if isNonProjectContainer(path: norm, name: name, excludedRoots: excludedRoots)
                    || claimedProjectPaths.contains(norm)
                    || collectionBoundaryPaths.contains(norm) {
                    break
                }
                result.append((norm, name))
                current = current.deletingLastPathComponent()
            }
            return result
        }

        // Step 2a (Pass A): Claim Strong Independent Leaf Project Folders deepest-first.
        // Includes explicit archives, companion-backed folders, and self-titled single/multi-file model folders
        // (e.g. `DorotheaThorn_32mm_3mf/DorotheaThorn_32mm_3mf.3mf`) so collection folders like `1-Heroes`
        // never collapse independent sibling models together.
        let sortedLeafBuckets = buckets.values.sorted { a, b in
            let depthA = pathDepth(a.folderPath)
            let depthB = pathDepth(b.folderPath)
            if depthA != depthB { return depthA > depthB }
            return a.folderPath < b.folderPath
        }

        func hasClaimedAncestor(of childPath: String, below ancestorPath: String) -> Bool {
            var current = URL(fileURLWithPath: childPath)
            for _ in 0..<12 {
                let norm = normalizeDirPath(current.path)
                if norm == ancestorPath || norm == "/" { return false }
                if claimedProjectPaths.contains(norm) { return true }
                let parent = current.deletingLastPathComponent()
                if normalizeDirPath(parent.path) == norm { return false }
                current = parent
            }
            return false
        }

        func unclaimedDescendantItems(under folderPath: String) -> [GroupingItemSnapshot] {
            let prefix = folderPath.hasSuffix("/") ? folderPath : folderPath + "/"
            var collected: [GroupingItemSnapshot] = []
            for other in sortedLeafBuckets {
                guard other.folderPath.hasPrefix(prefix) else { continue }
                guard !hasClaimedAncestor(of: other.folderPath, below: folderPath) else { continue }
                let ungrouped = other.items.filter { !groupedIndices.contains($0.index) }
                if !ungrouped.isEmpty {
                    collected.append(contentsOf: ungrouped)
                }
            }
            return collected
        }

        for bucket in sortedLeafBuckets {
            if Task.isCancelled { return [] }
            if isNonProjectContainer(path: bucket.folderPath, name: bucket.folderName, excludedRoots: excludedRoots) {
                continue
            }

            let isExplicitArchive = bucket.hadWrapperSubfolder
                || hasModelRepositoryIDSuffix(bucket.folderName)
                || hasModelFilesSuffix(bucket.folderName)
            let directRemaining = bucket.items.filter { !groupedIndices.contains($0.index) }
            let descendantItems = (!collectionBoundaryPaths.contains(bucket.folderPath) || isExplicitArchive)
                ? unclaimedDescendantItems(under: bucket.folderPath)
                : []
            let candidateItems = directRemaining + descendantItems
            guard !candidateItems.isEmpty else { continue }

            let hasStrongAffinity = hasNonAssemblyFolderAffinity(candidateItems, folderName: bucket.folderName)
            let distinctCats = Set(candidateItems.compactMap(\.categoryID))
            let hasStrongCompanions = distinctCats.count <= 1
                && candidateItems.count <= 60
                && cachedHasArchiveCompanions(at: bucket.folderPath)

            guard isExplicitArchive || hasStrongAffinity || hasStrongCompanions else { continue }

            claimedProjectPaths.insert(bucket.folderPath)
            markAncestorsAsCollectionBoundary(of: bucket.folderPath)

            guard candidateItems.count >= 2 else { continue }

            if let cohesiveMembers = cohesiveProjectMembers(
                candidateItems,
                folderPath: bucket.folderPath,
                folderName: bucket.folderName,
                hadWrapperSubfolder: bucket.hadWrapperSubfolder,
                companionFileCache: &companionFileCache
            ), cohesiveMembers.count >= 2 {
                appendProjectGroup(
                    folderPath: bucket.folderPath,
                    folderName: bucket.folderName,
                    members: cohesiveMembers
                )
            }
        }

        // Step 2b (Pass A2): Claim Multi-Level Strong Ancestor Projects deepest-first
        // (e.g. `Collection/Castle/Walls/castle_wall.stl` + `Collection/Castle/Towers/castle_tower.stl` -> `Castle`).
        var strongAncestorCandidates: [String: FolderBucket] = [:]
        for bucket in sortedLeafBuckets {
            if claimedProjectPaths.contains(bucket.folderPath) { continue }
            if isNonProjectContainer(path: bucket.folderPath, name: bucket.folderName, excludedRoots: excludedRoots) { continue }
            let remaining = bucket.items.filter { !groupedIndices.contains($0.index) }
            guard !remaining.isEmpty else { continue }

            let ancestors = validStrictAncestors(of: bucket.folderPath)
            for ancestor in ancestors {
                var candidate = strongAncestorCandidates[ancestor.path] ?? FolderBucket(
                    folderPath: ancestor.path,
                    folderName: ancestor.name
                )
                candidate.items.append(contentsOf: remaining)
                strongAncestorCandidates[ancestor.path] = candidate
            }
        }

        // Also include direct ungrouped items living inside a candidate ancestor folder itself
        for (ancestorPath, var candidate) in strongAncestorCandidates {
            if let directBucket = buckets[ancestorPath], !claimedProjectPaths.contains(ancestorPath) {
                let directRemaining = directBucket.items.filter { !groupedIndices.contains($0.index) }
                if !directRemaining.isEmpty {
                    candidate.items.append(contentsOf: directRemaining)
                    strongAncestorCandidates[ancestorPath] = candidate
                }
            }
        }

        let sortedStrongAncestors = strongAncestorCandidates.values.sorted { a, b in
            let depthA = pathDepth(a.folderPath)
            let depthB = pathDepth(b.folderPath)
            if depthA != depthB { return depthA > depthB }
            return a.folderPath < b.folderPath
        }

        for ancestor in sortedStrongAncestors {
            if Task.isCancelled { return [] }
            if claimedProjectPaths.contains(ancestor.folderPath) || collectionBoundaryPaths.contains(ancestor.folderPath) {
                continue
            }
            let remaining = ancestor.items.filter { !groupedIndices.contains($0.index) }
            guard remaining.count >= 2 else { continue }

            let isExplicitArchive = hasModelRepositoryIDSuffix(ancestor.folderName)
                || hasModelFilesSuffix(ancestor.folderName)
            let hasStrongAffinity = hasNonAssemblyFolderAffinity(remaining, folderName: ancestor.folderName)
            let distinctCats = Set(remaining.compactMap(\.categoryID))
            let hasStrongCompanions = distinctCats.count <= 1
                && remaining.count <= 60
                && cachedHasArchiveCompanions(at: ancestor.folderPath)

            guard isExplicitArchive || hasStrongAffinity || hasStrongCompanions else { continue }

            if let cohesiveMembers = cohesiveProjectMembers(
                remaining,
                folderPath: ancestor.folderPath,
                folderName: ancestor.folderName,
                hadWrapperSubfolder: false,
                companionFileCache: &companionFileCache
            ), cohesiveMembers.count >= 2 {
                claimedProjectPaths.insert(ancestor.folderPath)
                markAncestorsAsCollectionBoundary(of: ancestor.folderPath)
                appendProjectGroup(
                    folderPath: ancestor.folderPath,
                    folderName: ancestor.folderName,
                    members: cohesiveMembers
                )
            }
        }

        // Step 3 (Pass B): Evaluate remaining multi-level cohesive projects top-down (shallowest non-collection ancestor -> leaf).
        // Allows multi-level projects with custom sub-assembly folders (e.g. `IronMan_Mark85/Armor/Upper/Chest.stl` +
        // `IronMan_Mark85/Helmet/Jaw.stl`) to group under their project root, while falling back to deeper folders
        // if the ancestor is mixed/unrelated.
        var multiLevelCandidates: [String: FolderBucket] = [:]
        for bucket in sortedLeafBuckets {
            if claimedProjectPaths.contains(bucket.folderPath) { continue }
            if isNonProjectContainer(path: bucket.folderPath, name: bucket.folderName, excludedRoots: excludedRoots) { continue }
            let remaining = bucket.items.filter { !groupedIndices.contains($0.index) }
            guard !remaining.isEmpty else { continue }

            var leafCandidate = multiLevelCandidates[bucket.folderPath] ?? FolderBucket(
                folderPath: bucket.folderPath,
                folderName: bucket.folderName,
                hadWrapperSubfolder: bucket.hadWrapperSubfolder
            )
            leafCandidate.items.append(contentsOf: remaining)
            multiLevelCandidates[bucket.folderPath] = leafCandidate

            for ancestor in validStrictAncestors(of: bucket.folderPath) {
                var ancCandidate = multiLevelCandidates[ancestor.path] ?? FolderBucket(
                    folderPath: ancestor.path,
                    folderName: ancestor.name
                )
                ancCandidate.items.append(contentsOf: remaining)
                multiLevelCandidates[ancestor.path] = ancCandidate
            }
        }

        let sortedMultiLevelCandidates = multiLevelCandidates.values.sorted { a, b in
            let depthA = pathDepth(a.folderPath)
            let depthB = pathDepth(b.folderPath)
            if depthA != depthB { return depthA < depthB }
            return a.folderPath < b.folderPath
        }

        for candidate in sortedMultiLevelCandidates {
            if Task.isCancelled { return [] }
            let remaining = candidate.items.filter { !groupedIndices.contains($0.index) }
            guard remaining.count >= 2 else { continue }

            if let cohesiveMembers = cohesiveProjectMembers(
                remaining,
                folderPath: candidate.folderPath,
                folderName: candidate.folderName,
                hadWrapperSubfolder: candidate.hadWrapperSubfolder,
                companionFileCache: &companionFileCache
            ), cohesiveMembers.count >= 2 {
                appendProjectGroup(
                    folderPath: candidate.folderPath,
                    folderName: candidate.folderName,
                    members: cohesiveMembers
                )
            }
        }

        // Step 4 (Pass C): For any remaining ungrouped items (generic roots, mixed subfolders, or excluded strays),
        // group strictly by unmistakable shared multi-part filename stem within the same directory.
        for bucket in sortedLeafBuckets {
            if Task.isCancelled { return [] }
            let remaining = bucket.items.filter { !groupedIndices.contains($0.index) }
            guard remaining.count >= 2 else { continue }

            let stemGroups = groupBySharedMultiPartStem(remaining, containerPath: bucket.folderPath)
            for g in stemGroups {
                formedGroups.append(g)
                for idx in g.memberIndices { groupedIndices.insert(idx) }
            }
        }

        // Step 5: Merge groups and remaining standalone items back in the caller's sort order
        var orderedEntries: [ResolvedEntryPlan] = []
        orderedEntries.reserveCapacity(formedGroups.count + (snapshots.count - groupedIndices.count))

        for group in formedGroups {
            orderedEntries.append(.group(group))
        }
        for item in snapshots where !groupedIndices.contains(item.index) {
            orderedEntries.append(.single(index: item.index, sortRank: item.index))
        }

        orderedEntries.sort { $0.sortRank < $1.sortRank }
        return orderedEntries
    }

    /// Print-variant subfolder names that should be unwrapped when resolving project folders and AI classification context.
    private static let printVariantFolderNames: Set<String> = [
        "fdm", "fdm_monochrome", "fdm_multi_color", "fdm monochrome", "fdm multi color",
        "resin", "sla", "dlp",
        "multicolor", "multi-color", "multi color", "multi_color",
        "multicolour", "multi-colour", "multi colour", "multi_colour",
        "monochrome", "single color", "single_color", "single-color",
        "singlecolor", "single colour", "single_colour", "single-colour",
        "ams", "mmu", "bambu", "prusa", "lychee", "chitubox"
    ]

    /// System/internal ancestor directory names that carry no semantic meaning for 3D model classification.
    private static let systemNoiseFolderNames: Set<String> = [
        "users", "library", "application support", "plugins", "presets", "system", "ota",
        "caches", "var", "private", "tmp", "volumes"
    ]

    /// Resolves a clean, semantic enclosing project folder (and optional meaningful ancestor folder) for AI classification.
    /// Unwraps archive wrappers (`files/`, `STLs/`), print-variant folders (`FDM_Multi_Color/`), and color/plate/test subfolders (`gold/`, `black/`, `test/`).
    public nonisolated static func meaningfulProjectContext(
        for fileURL: URL,
        watchedFolderPaths: [String] = []
    ) -> (projectFolder: String?, ancestorFolder: String?) {
        let excludedRoots = makeExcludedRoots(watchedFolderPaths: watchedFolderPaths)

        let (dir, _) = resolveProjectFolder(for: fileURL, excludedRoots: excludedRoots)

        let resolvedNorm = normalizeDirPath(dir.path)
        let resolvedName = dir.lastPathComponent
        let resolvedLower = resolvedName.lowercased()

        // If the resolved folder itself is a root, generic dump, wrapper, or system noise dir, return nil
        if isNonProjectContainer(path: resolvedNorm, name: resolvedName, excludedRoots: excludedRoots)
            || isProjectWrapperFolder(resolvedName) {
            return (nil, nil)
        }

        let projectTitle = cleanDisplayTitle(resolvedName)

        // Optionally inspect the immediate parent for a meaningful collection/theme folder (e.g. `4-Environment` or `Terrain`)
        let parent = dir.deletingLastPathComponent()
        let parentNorm = normalizeDirPath(parent.path)
        let parentName = parent.lastPathComponent
        let parentLower = parentName.lowercased()

        var ancestorTitle: String? = nil
        if parentNorm != resolvedNorm
            && !isNonProjectContainer(path: parentNorm, name: parentName, excludedRoots: excludedRoots)
            && !isProjectWrapperFolder(parentName)
            && parentLower != resolvedLower {
            let cleaned = cleanDisplayTitle(parentName)
            if cleaned.lowercased() != projectTitle.lowercased() && cleaned.count >= 3 {
                ancestorTitle = cleaned
            }
        }

        return (projectTitle, ancestorTitle)
    }

    // MARK: - Project Folder Resolution

    private nonisolated static func isNonProjectContainer(
        path: String,
        name: String,
        excludedRoots: Set<String>
    ) -> Bool {
        let lower = name.lowercased()
        return path == "/"
            || excludedRoots.contains(path)
            || genericContainerNames.contains(lower)
            || systemNoiseFolderNames.contains(lower)
    }

    /// Returns `true` when `folderName` is a known project organization subfolder (archive wrapper, print variant,
    /// filament color/material, version, plate/part/stage index, or test-print folder) rather than a standalone model name.
    private nonisolated static func isProjectWrapperFolder(_ folderName: String) -> Bool {
        let trimmed = folderName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        let lower = trimmed.lowercased()

        if wrapperFolderNames.contains(lower)
            || printVariantFolderNames.contains(lower)
            || filamentColorOrMaterialCoreWords.contains(lower) {
            return true
        }

        let words = lower
            .replacingOccurrences(of: "_", with: " ")
            .replacingOccurrences(of: "-", with: " ")
            .split(whereSeparator: \.isWhitespace)
            .map(String.init)
        guard !words.isEmpty else { return false }

        let spaceNormalized = words.joined(separator: " ")
        if wrapperFolderNames.contains(spaceNormalized)
            || printVariantFolderNames.contains(spaceNormalized)
            || filamentColorOrMaterialCoreWords.contains(spaceNormalized) {
            return true
        }

        if matchesVersionFolder(words) { return true }
        if matchesIndexedWrapperFolder(words) { return true }
        if matchesColorOrMaterialPhrase(words) { return true }

        return false
    }

    private nonisolated static func matchesVersionFolder(_ words: [String]) -> Bool {
        func isVersionNumber(_ s: String) -> Bool {
            guard let first = s.first, first.isNumber else { return false }
            return s.allSatisfy { $0.isNumber || $0 == "." }
        }

        if words.count == 1 {
            let w = words[0]
            if w.hasPrefix("v"), w.count >= 2, isVersionNumber(String(w.dropFirst())) {
                return true
            }
            if (w.hasPrefix("ver") || w.hasPrefix("rev")), w.count >= 4, isVersionNumber(String(w.dropFirst(3))) {
                return true
            }
            return false
        }
        if words.count == 2 {
            let prefix = words[0]
            if (prefix == "v" || prefix == "ver" || prefix == "rev" || prefix == "version" || prefix == "revision"),
               isVersionNumber(words[1]) {
                return true
            }
        }
        return false
    }

    private nonisolated static func matchesIndexedWrapperFolder(_ words: [String]) -> Bool {
        let prefixes: Set<String> = [
            "plate", "part", "pt", "stage", "step", "set", "option",
            "color", "colour", "filament", "group", "batch", "nozzle"
        ]

        func isShortIndex(_ s: String, allowSingleLetter: Bool) -> Bool {
            if s.allSatisfy(\.isNumber) && !s.isEmpty && s.count <= 3 { return true }
            if allowSingleLetter && s.count == 1 && s.first!.isLetter { return true }
            return false
        }

        if words.count == 1 {
            let w = words[0]
            for prefix in prefixes where w.hasPrefix(prefix) && w.count > prefix.count {
                let suffix = String(w.dropFirst(prefix.count))
                if isShortIndex(suffix, allowSingleLetter: false) {
                    return true
                }
            }
            return false
        }

        if words.count == 2 {
            let prefix = words[0]
            let idx = words[1]
            guard prefixes.contains(prefix) else { return false }
            if isShortIndex(idx, allowSingleLetter: true) { return true }
            if prefix == "nozzle" {
                let stripped = idx.hasSuffix("mm") ? String(idx.dropLast(2)) : idx
                if let first = stripped.first, first.isNumber, stripped.allSatisfy({ $0.isNumber || $0 == "." }) {
                    return true
                }
            }
            return false
        }

        if words.count == 3 {
            let leadModifiers: Set<String> = ["print", "part", "test", "color", "colour", "filament"]
            if leadModifiers.contains(words[0]) {
                return matchesIndexedWrapperFolder([words[1], words[2]])
            }
        }
        return false
    }

    private nonisolated static func matchesColorOrMaterialPhrase(_ words: [String]) -> Bool {
        guard words.count >= 2 && words.count <= 4 else { return false }
        var hasCoreWord = false
        for w in words {
            if filamentColorOrMaterialCoreWords.contains(w) {
                hasCoreWord = true
            } else if filamentColorOrMaterialModifiers.contains(w) {
                continue
            } else if w.allSatisfy(\.isNumber) && w.count <= 2 {
                continue
            } else {
                return false
            }
        }
        return hasCoreWord
    }

    private nonisolated static func pathDepth(_ normalizedPath: String) -> Int {
        normalizedPath.split(separator: "/").count
    }

    private nonisolated static func hasNonAssemblyFolderAffinity(
        _ items: [GroupingItemSnapshot],
        folderName: String
    ) -> Bool {
        let nonAssemblyFolderTokens = meaningfulTokens(from: folderName).subtracting(assemblyPartTokens)
        guard !nonAssemblyFolderTokens.isEmpty, !items.isEmpty else { return false }
        let matchingCount = items.filter { item in
            !meaningfulTokens(from: item.displayTitle).isDisjoint(with: nonAssemblyFolderTokens)
        }.count
        return Double(matchingCount) / Double(items.count) >= 0.50
    }

    private static func resolveProjectFolder(
        for fileURL: URL,
        excludedRoots: Set<String>
    ) -> (folderURL: URL, unwrappedWrapper: Bool) {
        let originalDir = fileURL.deletingLastPathComponent()
        var candidate = originalDir
        var steps = 0

        // Walk up past consecutive archive wrapper, print-variant, filament color/material, plate, and version subfolders
        // (up to 6 levels, e.g., `MyBot/v2/STLs/presupported/plate_1/chassis.stl` -> `MyBot`).
        // Commit the walk only when the final landing folder is a real project folder (not a watched root, generic dump, or system dir).
        for _ in 0..<6 {
            let norm = normalizeDirPath(candidate.path)
            if excludedRoots.contains(norm) || norm == "/" { break }
            guard isProjectWrapperFolder(candidate.lastPathComponent) else { break }

            let parent = candidate.deletingLastPathComponent()
            let parentNorm = normalizeDirPath(parent.path)
            if parentNorm == norm { break }
            candidate = parent
            steps += 1
        }

        guard steps > 0 else {
            return (originalDir, false)
        }

        let landingNorm = normalizeDirPath(candidate.path)
        if isNonProjectContainer(path: landingNorm, name: candidate.lastPathComponent, excludedRoots: excludedRoots) {
            return (originalDir, false)
        }

        return (candidate, true)
    }

    // MARK: - Subfolder Cohesion Check (Anti-False-Positive Guard)

    private nonisolated static func cohesiveProjectMembers(
        _ items: [GroupingItemSnapshot],
        folderPath: String,
        folderName: String,
        hadWrapperSubfolder: Bool,
        companionFileCache: inout [String: Bool]
    ) -> [GroupingItemSnapshot]? {
        let distinctCategoryIDs = Set(items.compactMap { $0.categoryID })
        let hasConflictingCategories = distinctCategoryIDs.count > 1

        let folderTokens = meaningfulTokens(from: folderName)
        let perFileTokens = items.map { meaningfulTokens(from: $0.displayTitle) }

        // Strong Signal 1: Known 3D Print Archive Package Signature
        // (e.g. `<Model>/files/*.stl`, Thingiverse/Printables numeric ID suffix, or Printables `-model_files` folder).
        // Individual parts of a single archive (e.g. handle vs blade, clips vs terrain) often receive different AI categories,
        // so explicit archive packages are trusted up to 60 parts without a category veto.
        let isExplicitModelArchive = hadWrapperSubfolder
            || hasModelRepositoryIDSuffix(folderName)
            || hasModelFilesSuffix(folderName)

        if isExplicitModelArchive && items.count <= 250 {
            return items
        }

        // Compute dominant non-assembly inter-file token
        var tokenDocFreq: [String: Int] = [:]
        for tokens in perFileTokens {
            for t in tokens where !assemblyPartTokens.contains(t) {
                tokenDocFreq[t, default: 0] += 1
            }
        }
        let dominantEntry = tokenDocFreq.max { $0.value < $1.value }
        let hasDominantSharedToken = (dominantEntry?.value ?? 0) >= 2
            && Double(dominantEntry?.value ?? 0) / Double(items.count) >= 0.60

        // Strong Signal 2: Folder-to-Filename Token Affinity (>= 50% of files share a distinctive token with the folder name)
        // Strong Signal 3: Inter-File Shared Token Affinity (a single distinctive non-assembly token appears in >= 60% of files)
        let folderMatchFlags = perFileTokens.map { !folderTokens.isEmpty && !$0.isDisjoint(with: folderTokens) }
        let matchingFolderCount = folderMatchFlags.filter { $0 }.count
        let hasFolderAffinity = !folderTokens.isEmpty
            && Double(matchingFolderCount) / Double(items.count) >= 0.50

        if hasFolderAffinity || hasDominantSharedToken {
            let dominantToken = hasDominantSharedToken ? dominantEntry?.key : nil
            var coreIndices = Set<Int>()
            for idx in items.indices {
                let matchesFolder = folderMatchFlags[idx]
                let matchesDominant = dominantToken.map { perFileTokens[idx].contains($0) } ?? false
                if matchesFolder || matchesDominant {
                    coreIndices.insert(idx)
                }
            }
            let coreCategoryIDs = Set(coreIndices.compactMap { items[$0].categoryID })

            // Exclude obvious stray unrelated files dropped into a non-archive project folder
            // (zero token overlap + no assembly vocabulary + different category from the matching model files).
            let kept = items.enumerated().compactMap { idx, item -> GroupingItemSnapshot? in
                if coreIndices.contains(idx) { return item }
                if hasAssemblyVocabulary(item.displayTitle) { return item }
                if let catID = item.categoryID, !coreCategoryIDs.isEmpty, !coreCategoryIDs.contains(catID) {
                    return nil
                }
                return item
            }
            return kept.count >= 2 ? kept : nil
        }

        // Weak Signal 4 (Category-Vetoed): Multi-Part Assembly Vocabulary or Companion README/LICENSE
        // Without a strong folder/filename/archive match, conflicting categories veto grouping so grab-bag subfolders
        // with unrelated parts stay ungrouped.
        if hasConflictingCategories {
            return nil
        }

        if items.count <= 30 {
            let assemblyCount = items.filter { hasAssemblyVocabulary($0.displayTitle) }.count
            if Double(assemblyCount) / Double(items.count) >= 0.60 {
                return items
            }
        }

        if items.count <= 60 {
            let hasCompanions: Bool
            if let cached = companionFileCache[folderPath] {
                hasCompanions = cached
            } else {
                let checked = hasArchiveCompanionFiles(at: folderPath)
                companionFileCache[folderPath] = checked
                hasCompanions = checked
            }
            if hasCompanions {
                return items
            }
        }

        return nil
    }

    // MARK: - Strict Shared Multi-Part Stem Grouping (for Generic / Mixed Folders)

    private nonisolated static func groupBySharedMultiPartStem(
        _ items: [GroupingItemSnapshot],
        containerPath: String
    ) -> [ResolvedGroupPlan] {
        // Group strictly by (immediateParentDir, extractedMultiPartStem)
        struct StemKey: Hashable {
            let dir: String
            let stem: String
        }

        var stemBuckets: [StemKey: [(item: GroupingItemSnapshot, displayStem: String, hadExplicitSuffix: Bool)]] = [:]
        var unmatchedItems: [(dir: String, normalizedTitle: String, item: GroupingItemSnapshot)] = []

        for item in items {
            let dir = normalizeDirPath(item.fileURL.deletingLastPathComponent().path)
            if let (normalizedStem, displayStem) = extractExplicitMultiPartStem(from: item.displayTitle) {
                stemBuckets[StemKey(dir: dir, stem: normalizedStem), default: []].append((item, displayStem, true))
            } else {
                let normalizedTitle = normalizedWordSequence(from: stripSecondaryMeshExtension(item.displayTitle))
                unmatchedItems.append((dir, normalizedTitle, item))
            }
        }

        // Allow an exact base-name sibling (e.g. `Planter.stl` alongside `Planter_tray.stl`,
        // `AK_lichking.3mf` alongside `AK_lichking-center.3mf`, or `tower.stl` alongside `tower_top.stl`)
        // to join its matching explicit-suffix stem bucket in the same directory.
        // Also group identical base names in different formats (e.g. `Model.stl` + `Model.3mf`).
        var exactNameBuckets: [StemKey: [GroupingItemSnapshot]] = [:]
        for candidate in unmatchedItems where candidate.normalizedTitle.count >= 4 {
            let key = StemKey(dir: candidate.dir, stem: candidate.normalizedTitle)
            if stemBuckets[key] != nil {
                stemBuckets[key]?.append((candidate.item, candidate.item.displayTitle, false))
            } else {
                exactNameBuckets[key, default: []].append(candidate.item)
            }
        }

        for (key, sameNameItems) in exactNameBuckets where sameNameItems.count >= 2 {
            // Only group identical base titles (e.g. `.stl` + `.3mf` export of the same model)
            let display = sameNameItems.first?.displayTitle ?? key.stem
            stemBuckets[key] = sameNameItems.map { ($0, display, true) }
        }

        var groups: [ResolvedGroupPlan] = []
        for (key, entries) in stemBuckets where entries.count >= 2 && entries.contains(where: \.hadExplicitSuffix) {
            let bucketItems = entries.map(\.item)
            let sortedMembers = sortPartsInsideGroup(bucketItems)
            let primary = pickPrimaryItem(from: sortedMembers)
            let bestRank = sortedMembers.map(\.index).min() ?? Int.max
            let title = cleanDisplayTitle(entries.first(where: \.hadExplicitSuffix)?.displayStem ?? key.stem)
            groups.append(
                ResolvedGroupPlan(
                    id: "stem:\(containerPath)|\(key.dir)|\(key.stem)",
                    title: title,
                    memberIndices: sortedMembers.map(\.index),
                    primaryIndex: primary.index,
                    reason: .sharedStem,
                    sortRank: bestRank
                )
            )
        }
        return groups
    }

    private static func stripSecondaryMeshExtension(_ title: String) -> String {
        let lower = title.lowercased()
        if lower.hasSuffix(".3mf") || lower.hasSuffix(".stl") {
            return String(title.dropLast(4))
        }
        return title
    }

    private static func normalizedWordSequence(from title: String) -> String {
        title
            .replacingOccurrences(of: "_", with: " ")
            .replacingOccurrences(of: "-", with: " ")
            .replacingOccurrences(of: "+", with: " ")
            .split(whereSeparator: \.isWhitespace)
            .map { $0.lowercased() }
            .joined(separator: " ")
    }

    /// Extracts a shared multi-part stem ONLY when the filename has an explicit part/plate/side/version suffix
    /// (e.g. `Hogwarts_-_part_1` -> `hogwarts`, `Hogwarts_-_assembly` -> `hogwarts`, `AK_lichking-center-1.3mf` -> `ak lichking`).
    public nonisolated static func extractExplicitMultiPartStem(from displayTitle: String) -> (normalized: String, display: String)? {
        let cleanedTitle = stripSecondaryMeshExtension(displayTitle)
        // Tokenize preserving word boundaries around `_`, `-`, `+`, parentheses, spaces
        let rawTokens = cleanedTitle
            .replacingOccurrences(of: "_", with: " ")
            .replacingOccurrences(of: "-", with: " ")
            .replacingOccurrences(of: "+", with: " ")
            .replacingOccurrences(of: "(", with: " ")
            .replacingOccurrences(of: ")", with: " ")
            .split(whereSeparator: \.isWhitespace)
            .map(String.init)

        guard !rawTokens.isEmpty else { return nil }

        // Handle single-token trailing digits like `tower1` -> (`tower`, `tower`)
        if rawTokens.count == 1 {
            let single = rawTokens[0]
            let trimmedDigits = single.reversed().drop(while: \.isNumber).reversed()
            let base = String(trimmedDigits)
            if base.count >= 4 && base.count < single.count && !stopWords.contains(base.lowercased()) {
                return (base.lowercased(), base)
            }
            return nil
        }

        var end = rawTokens.count
        var strippedExplicitSuffix = false

        // Strip trailing multi-part tokens (e.g. `part`, `1`, `v2`, `assembly`, `left`, `center`, `plate`, `01`)
        while end > 1 {
            let token = rawTokens[end - 1].lowercased()
            let isPureDigits = token.allSatisfy(\.isNumber) && token.count <= 3
            let isPartNumber = (token.hasPrefix("part") && token.dropFirst(4).allSatisfy(\.isNumber))
                || (token.hasPrefix("pt") && token.count >= 3 && token.dropFirst(2).allSatisfy(\.isNumber))
            let isPlateNumber = token.hasPrefix("plate") && token.dropFirst(5).allSatisfy(\.isNumber)
            let isVersion = (token.hasPrefix("v") || token.hasPrefix("p"))
                && token.count >= 2 && token.count <= 4
                && token.dropFirst().allSatisfy(\.isNumber)
            let isSingleLetterPart = token.count == 1 && token.first!.isLetter && end == rawTokens.count
            let isSuffixWord = stemSuffixTokens.contains(token)

            if isSuffixWord || isPartNumber || isPlateNumber || isVersion || isPureDigits || isSingleLetterPart {
                end -= 1
                strippedExplicitSuffix = true
            } else {
                break
            }
        }

        guard strippedExplicitSuffix, end >= 1 else { return nil }

        let stemWords = Array(rawTokens[0..<end])
        let normalized = stemWords.map { $0.lowercased() }.joined(separator: " ")
        let meaningful = stemWords
            .map { $0.lowercased() }
            .filter { $0.count >= 3 && !stopWords.contains($0) && !$0.allSatisfy(\.isNumber) }

        // Require a distinctive stem (at least 4 chars total and at least one meaningful non-stopword)
        guard normalized.count >= 4, !meaningful.isEmpty else { return nil }
        return (normalized, stemWords.joined(separator: " "))
    }

    // MARK: - Helpers

    /// Splits an identifier or filename into lowercase alphanumeric tokens, breaking on punctuation,
    /// whitespace, and CamelCase boundaries (`LampBase` -> `["lamp", "base"]`, `LEDLight` -> `["led", "light"]`).
    private nonisolated static func splitIdentifierTokens(_ text: String) -> [String] {
        var tokens: [String] = []
        var current: [Character] = []
        let chars = Array(text)

        func flush() {
            if !current.isEmpty {
                tokens.append(String(current).lowercased())
                current.removeAll(keepingCapacity: true)
            }
        }

        for i in chars.indices {
            let c = chars[i]
            if !c.isLetter && !c.isNumber {
                flush()
                continue
            }
            if !current.isEmpty {
                let prev = chars[i - 1]
                let next: Character? = (i + 1 < chars.count) ? chars[i + 1] : nil
                let lowerToUpper = prev.isLowercase && c.isUppercase
                let acronymToWord = prev.isUppercase && c.isUppercase && (next?.isLowercase == true)
                if lowerToUpper || acronymToWord {
                    flush()
                }
            }
            current.append(c)
        }
        flush()
        return tokens
    }

    private static func meaningfulTokens(from text: String) -> Set<String> {
        // Include both unsplit alphanumeric segments (so `TinyEngineer` matches `tinyengineer`)
        // and CamelCase sub-tokens (so `LampBase` shares `lamp` with `LampCap`).
        let unsplit = text
            .lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
        let split = splitIdentifierTokens(text)
        var result = Set<String>()
        for token in unsplit + split {
            if token.count >= 3
                && !token.allSatisfy(\.isNumber)
                && !stopWords.contains(token) {
                result.insert(token)
            }
        }
        return result
    }

    private static func hasAssemblyVocabulary(_ title: String) -> Bool {
        let tokens = splitIdentifierTokens(title)
        for t in tokens {
            if assemblyPartTokens.contains(t) { return true }
            // Match assembly word with trailing part number (e.g. `part1`, `plate2`, `blade4`, `wall1`)
            let alphaPrefix = String(t.prefix(while: \.isLetter))
            if alphaPrefix.count >= 3, alphaPrefix.count < t.count {
                let trailing = t.dropFirst(alphaPrefix.count)
                if trailing.allSatisfy(\.isNumber) && assemblyPartTokens.contains(alphaPrefix) {
                    return true
                }
            }
        }
        return false
    }

    /// Matches common Thingiverse / Printables / MakerWorld folder ID patterns like `Hogwarts-482910`, `Model_123456`, or `Feet_5407836(1)`.
    private static func hasModelRepositoryIDSuffix(_ folderName: String) -> Bool {
        let strippedCopy = folderName.replacingOccurrences(
            of: #"\s*\(\d+\)\s*$"#,
            with: "",
            options: .regularExpression
        )
        let parts = strippedCopy.components(separatedBy: CharacterSet(charactersIn: "-_ "))
            .filter { !$0.isEmpty }
        guard parts.count >= 2, let last = parts.last else { return false }
        return last.count >= 5 && last.allSatisfy(\.isNumber)
    }

    /// Matches Printables archive extraction folder names like `barrel-chest-with-re-keyable-lock-model_files`.
    private static func hasModelFilesSuffix(_ folderName: String) -> Bool {
        let lower = folderName.lowercased()
        return lower.hasSuffix("-model_files") || lower.hasSuffix("_model_files") || lower.hasSuffix(" model_files")
    }

    private static func hasArchiveCompanionFiles(at folderPath: String) -> Bool {
        let fm = FileManager.default
        let markers = ["README.txt", "README.md", "LICENSE.txt", "images", "files", "STLs", "stls"]
        return markers.contains { fm.fileExists(atPath: (folderPath as NSString).appendingPathComponent($0)) }
    }

    private nonisolated static func sortPartsInsideGroup(_ items: [GroupingItemSnapshot]) -> [GroupingItemSnapshot] {
        items.sorted { a, b in
            let aScore = heroPriorityScore(a.displayTitle)
            let bScore = heroPriorityScore(b.displayTitle)
            if aScore != bScore { return aScore > bScore }
            return a.fileName.localizedStandardCompare(b.fileName) == .orderedAscending
        }
    }

    private nonisolated static func pickPrimaryItem(from items: [GroupingItemSnapshot]) -> GroupingItemSnapshot {
        items.max { a, b in
            let sa = heroPriorityScore(a.displayTitle)
            let sb = heroPriorityScore(b.displayTitle)
            if sa != sb { return sa < sb }
            if a.fileSize != b.fileSize { return a.fileSize < b.fileSize }
            return a.fileName.localizedStandardCompare(b.fileName) == .orderedDescending
        } ?? items[0]
    }

    private static func heroPriorityScore(_ title: String) -> Int {
        let lower = title.lowercased()
        if lower.contains("assembly") || lower.contains("complete") || lower.contains("combined") || lower.contains("full") {
            return 100
        }
        if lower.contains("plate_1") || lower.contains("plate 1") || lower.contains("plate1") {
            return 80
        }
        if lower.contains("main") || lower.contains("body") {
            return 60
        }
        if lower.contains("part_1") || lower.contains("part 1") || lower.contains("part1") {
            return 40
        }
        return 0
    }

    public nonisolated static func cleanDisplayTitle(_ raw: String) -> String {
        var cleaned = raw.replacingOccurrences(
            of: #"\s*\(\d+\)\s*$"#,
            with: "",
            options: .regularExpression
        )
        // Strip Printables `-model_files` / `_model_files` suffix
        cleaned = cleaned.replacingOccurrences(
            of: #"(?i)[-_\s]model_files$"#,
            with: "",
            options: .regularExpression
        )
        // Strip trailing `_Unsupported` / `_Supported` / `_Presupported`
        cleaned = cleaned.replacingOccurrences(
            of: #"(?i)[-_\s](?:pre-?supported|unsupported|supported)$"#,
            with: "",
            options: .regularExpression
        )
        // Strip trailing Thingiverse/Printables numeric ID suffix (e.g. `Hogwarts_Castle_5852367` or `Guldan - 4122379`)
        cleaned = cleaned.replacingOccurrences(
            of: #"[-_\s]+\d{5,}$"#,
            with: "",
            options: .regularExpression
        )
        cleaned = cleaned
            .replacingOccurrences(of: "_", with: " ")
            .replacingOccurrences(of: "+", with: " ")
            .replacingOccurrences(of: " - ", with: " ")
            .replacingOccurrences(of: "-", with: " ")

        let words = cleaned.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !words.isEmpty else { return raw }
        let joined = words.joined(separator: " ")
        if joined == joined.lowercased() {
            return words.map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
        }
        return joined
    }

    private static func normalizeDirPath(_ path: String) -> String {
        var p = (path as NSString).standardizingPath
        while p.count > 1 && p.hasSuffix("/") {
            p.removeLast()
        }
        return p
    }
}

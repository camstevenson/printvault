import AppKit
import Foundation

/// Resolves and normalizes idiomatic macOS SF Symbols for sidebar navigation rows.
public enum SidebarIconSupport {
    public static let defaultCategorySymbol = "cube.box"

    /// Curated outlined SF Symbols for the category editor picker.
    public static let categoryIconChoices: [String] = [
        "cube.box",
        "gearshape.2",
        "square.grid.3x3",
        "figure.stand",
        "house",
        "theatermasks",
        "ruler",
        "wrench.and.screwdriver",
        "gamecontroller",
        "cpu"
    ]

    /// Explicit legacy-to-outlined mappings where stripping `.fill` alone does not yield the base symbol.
    private static let legacySymbolMap: [String: String] = [
        "square.grid.3x3.topleft.filled": "square.grid.3x3",
        "square.grid.3x3.filled": "square.grid.3x3"
    ]

    /// Normalizes a category SF Symbol name to its idiomatic outlined macOS sidebar variant.
    public static func normalizedCategorySymbol(_ rawName: String) -> String {
        let trimmed = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return defaultCategorySymbol
        }

        if let mapped = legacySymbolMap[trimmed] {
            return mapped
        }

        if trimmed.hasSuffix(".fill") {
            let outlined = String(trimmed.dropLast(".fill".count))
            if !outlined.isEmpty, isValidSystemSymbol(outlined) {
                return outlined
            }
        }

        if isValidSystemSymbol(trimmed) {
            return trimmed
        }

        return defaultCategorySymbol
    }

    /// Standard macOS user directory paths used to match Finder-style sidebar folder symbols.
    public struct StandardFolderPaths: Sendable {
        public let home: String
        public let desktop: String?
        public let documents: String?
        public let downloads: String?
        public let movies: String?
        public let music: String?
        public let pictures: String?
        public let iCloudDrive: String

        public init(
            home: String,
            desktop: String?,
            documents: String?,
            downloads: String?,
            movies: String?,
            music: String?,
            pictures: String?,
            iCloudDrive: String
        ) {
            self.home = Self.canonicalPath(home)
            self.desktop = desktop.map(Self.canonicalPath)
            self.documents = documents.map(Self.canonicalPath)
            self.downloads = downloads.map(Self.canonicalPath)
            self.movies = movies.map(Self.canonicalPath)
            self.music = music.map(Self.canonicalPath)
            self.pictures = pictures.map(Self.canonicalPath)
            self.iCloudDrive = Self.canonicalPath(iCloudDrive)
        }

        public static func current(fileManager: FileManager = .default) -> StandardFolderPaths {
            let homeURL = fileManager.homeDirectoryForCurrentUser
            let iCloudURL = homeURL
                .appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs", isDirectory: true)
            return StandardFolderPaths(
                home: homeURL.path,
                desktop: fileManager.urls(for: .desktopDirectory, in: .userDomainMask).first?.path,
                documents: fileManager.urls(for: .documentDirectory, in: .userDomainMask).first?.path,
                downloads: fileManager.urls(for: .downloadsDirectory, in: .userDomainMask).first?.path,
                movies: fileManager.urls(for: .moviesDirectory, in: .userDomainMask).first?.path,
                music: fileManager.urls(for: .musicDirectory, in: .userDomainMask).first?.path,
                pictures: fileManager.urls(for: .picturesDirectory, in: .userDomainMask).first?.path,
                iCloudDrive: iCloudURL.path
            )
        }

        fileprivate static func canonicalPath(_ path: String) -> String {
            URL(fileURLWithPath: path).standardizedFileURL.path
        }
    }

    /// Returns Finder-idiomatic outlined SF Symbols for well-known macOS folders, falling back to `folder`.
    public static func watchedFolderSymbol(
        for path: String,
        standardFolders: StandardFolderPaths = .current()
    ) -> String {
        let normalized = StandardFolderPaths.canonicalPath(path)

        if normalized == standardFolders.downloads {
            return "arrow.down.circle"
        }
        if normalized == standardFolders.documents {
            return "doc"
        }
        if normalized == standardFolders.desktop {
            return "menubar.dock.rectangle"
        }
        if normalized == standardFolders.home {
            return "house"
        }
        if normalized == standardFolders.iCloudDrive {
            return "icloud"
        }
        if normalized == standardFolders.movies {
            return "film"
        }
        if normalized == standardFolders.music {
            return "music.note"
        }
        if normalized == standardFolders.pictures {
            return "photo"
        }
        return "folder"
    }

    public static func isValidSystemSymbol(_ name: String) -> Bool {
        NSImage(systemSymbolName: name, accessibilityDescription: nil) != nil
    }
}

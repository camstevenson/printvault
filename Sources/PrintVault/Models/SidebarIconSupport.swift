import AppKit
import Foundation
import SwiftUI

/// A single curated outlined SF Symbol option for category icons, with searchable metadata.
public struct CategoryIconOption: Identifiable, Hashable, Sendable {
    public let symbolName: String
    public let label: String
    public let keywords: [String]

    public var id: String { symbolName }

    public init(symbolName: String, label: String, keywords: [String] = []) {
        self.symbolName = symbolName
        self.label = label
        self.keywords = keywords
    }

    public func matches(query: String) -> Bool {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return true }
        return label.localizedStandardContains(trimmed)
            || symbolName.localizedStandardContains(trimmed)
            || keywords.contains(where: { $0.localizedStandardContains(trimmed) })
    }
}

/// A logical group of curated category SF Symbols shown in the category editor.
public struct CategoryIconGroup: Identifiable, Hashable, Sendable {
    public let title: String
    public let icons: [CategoryIconOption]

    public var id: String { title }

    public init(title: String, icons: [CategoryIconOption]) {
        self.title = title
        self.icons = icons
    }
}

/// A named preset swatch color for quick category color selection.
public struct CategoryColorPreset: Identifiable, Hashable, Sendable {
    public let name: String
    public let hex: String

    public var id: String { hex }

    public var color: Color {
        Color(hex: hex) ?? .accentColor
    }

    public init(name: String, hex: String) {
        self.name = name
        self.hex = hex
    }
}

/// Resolves and normalizes idiomatic macOS SF Symbols for sidebar navigation rows and category editing.
public enum SidebarIconSupport {
    public static let defaultCategorySymbol = "cube.box"

    /// Curated macOS-aligned color presets for categories (paired with custom ColorPicker).
    public static let categoryColorPresets: [CategoryColorPreset] = [
        CategoryColorPreset(name: "Blue", hex: "#3B82F6"),
        CategoryColorPreset(name: "Indigo", hex: "#6366F1"),
        CategoryColorPreset(name: "Purple", hex: "#8B5CF6"),
        CategoryColorPreset(name: "Pink", hex: "#EC4899"),
        CategoryColorPreset(name: "Red", hex: "#EF4444"),
        CategoryColorPreset(name: "Orange", hex: "#F97316"),
        CategoryColorPreset(name: "Amber", hex: "#F59E0B"),
        CategoryColorPreset(name: "Green", hex: "#10B981"),
        CategoryColorPreset(name: "Teal", hex: "#14B8A6"),
        CategoryColorPreset(name: "Cyan", hex: "#06B6D4"),
        CategoryColorPreset(name: "Brown", hex: "#A16207"),
        CategoryColorPreset(name: "Gray", hex: "#6B7280")
    ]

    /// Categorized, searchable catalog of idiomatic outlined SF Symbols tailored for 3D printing libraries.
    public static let categoryIconGroups: [CategoryIconGroup] = [
        CategoryIconGroup(
            title: "3D & Functional",
            icons: [
                CategoryIconOption(symbolName: "cube.box", label: "Model Box", keywords: ["3d", "cube", "part", "package"]),
                CategoryIconOption(symbolName: "cube", label: "Cube", keywords: ["3d", "mesh", "block", "calibration"]),
                CategoryIconOption(symbolName: "gearshape.2", label: "Functional Parts", keywords: ["gears", "mechanical", "voron", "printer"]),
                CategoryIconOption(symbolName: "gearshape", label: "Gear", keywords: ["mechanical", "cog", "hardware", "part"]),
                CategoryIconOption(symbolName: "wrench.and.screwdriver", label: "Tools", keywords: ["hardware", "workshop", "repair", "fix"]),
                CategoryIconOption(symbolName: "hammer", label: "Hammer", keywords: ["tool", "build", "workshop", "craft"]),
                CategoryIconOption(symbolName: "screwdriver", label: "Screwdriver", keywords: ["tool", "fastener", "assembly", "hardware"]),
                CategoryIconOption(symbolName: "ruler", label: "Calibration", keywords: ["test", "measure", "tolerance", "gauge"]),
                CategoryIconOption(symbolName: "level", label: "Level", keywords: ["alignment", "bed", "calibration", "tool"]),
                CategoryIconOption(symbolName: "printer", label: "3D Printer", keywords: ["upgrade", "mod", "extruder", "bambu", "prusa"]),
                CategoryIconOption(symbolName: "bolt", label: "Power & Fasteners", keywords: ["electric", "energy", "bolt", "lightning"]),
                CategoryIconOption(symbolName: "link", label: "Connectors", keywords: ["chain", "hinge", "joint", "clip", "hook"]),
                CategoryIconOption(symbolName: "scissors", label: "Craft", keywords: ["cut", "hobby", "trim", "tool"]),
                CategoryIconOption(symbolName: "scale.3d", label: "3D CAD", keywords: ["geometry", "prototype", "resize", "mesh"])
            ]
        ),
        CategoryIconGroup(
            title: "Organizers & Desk",
            icons: [
                CategoryIconOption(symbolName: "square.grid.3x3", label: "Gridfinity", keywords: ["grid", "organizer", "multiboard", "bins", "modular"]),
                CategoryIconOption(symbolName: "square.grid.2x2", label: "Modular Grid", keywords: ["tile", "pegboard", "skadis", "organizer"]),
                CategoryIconOption(symbolName: "tray.2", label: "Trays & Bins", keywords: ["drawer", "storage", "organizer", "caddy"]),
                CategoryIconOption(symbolName: "shippingbox", label: "Container", keywords: ["box", "storage", "case", "enclosure"]),
                CategoryIconOption(symbolName: "archivebox", label: "Storage Box", keywords: ["archive", "bin", "case", "organizer"]),
                CategoryIconOption(symbolName: "cabinet", label: "Drawers", keywords: ["cabinet", "shelf", "workshop", "storage"]),
                CategoryIconOption(symbolName: "books.vertical", label: "Books & Shelves", keywords: ["bookend", "shelf", "desk", "stand"]),
                CategoryIconOption(symbolName: "briefcase", label: "Cases", keywords: ["carry", "office", "work", "box"]),
                CategoryIconOption(symbolName: "paperclip", label: "Clips & Clamps", keywords: ["desk", "office", "holder", "clip"]),
                CategoryIconOption(symbolName: "pin", label: "Mounts & Hooks", keywords: ["wall", "hanger", "pegboard", "bracket"]),
                CategoryIconOption(symbolName: "bookmark", label: "Bookmarks", keywords: ["reading", "page", "holder"]),
                CategoryIconOption(symbolName: "tag", label: "Labels & Keychains", keywords: ["keychain", "badge", "nameplate", "tag"])
            ]
        ),
        CategoryIconGroup(
            title: "Tech & Electronics",
            icons: [
                CategoryIconOption(symbolName: "cpu", label: "Electronics", keywords: ["chip", "pcb", "arduino", "raspberry", "esp32"]),
                CategoryIconOption(symbolName: "memorychip", label: "Boards & Cases", keywords: ["mcu", "enclosure", "controller", "electronics"]),
                CategoryIconOption(symbolName: "keyboard", label: "Keyboards", keywords: ["keycap", "mechanical", "switch", "desk"]),
                CategoryIconOption(symbolName: "computermouse", label: "Mouse & Desk", keywords: ["stand", "ergonomic", "computer", "desk"]),
                CategoryIconOption(symbolName: "headphones", label: "Audio & Stands", keywords: ["headset", "hanger", "stand", "desk"]),
                CategoryIconOption(symbolName: "desktopcomputer", label: "Monitor & PC", keywords: ["setup", "mount", "vesa", "pc"]),
                CategoryIconOption(symbolName: "laptopcomputer", label: "Laptop", keywords: ["stand", "dock", "vertical", "desk"]),
                CategoryIconOption(symbolName: "iphone", label: "Phone Stands", keywords: ["dock", "charger", "magsafe", "holder"]),
                CategoryIconOption(symbolName: "applewatch", label: "Watch Docks", keywords: ["charger", "stand", "band", "holder"]),
                CategoryIconOption(symbolName: "cable.connector", label: "Cable Management", keywords: ["wire", "clip", "comb", "cord"]),
                CategoryIconOption(symbolName: "powerplug", label: "Power & Adapters", keywords: ["charger", "wall", "mount", "outlet"]),
                CategoryIconOption(symbolName: "camera", label: "Camera & Rig", keywords: ["photo", "tripod", "gopro", "lens", "mount"]),
                CategoryIconOption(symbolName: "lightbulb", label: "Lighting", keywords: ["lamp", "led", "lithophane", "light"]),
                CategoryIconOption(symbolName: "fan", label: "Cooling & Ducts", keywords: ["shroud", "blower", "vent", "fan"])
            ]
        ),
        CategoryIconGroup(
            title: "Miniatures, Games & Cosplay",
            icons: [
                CategoryIconOption(symbolName: "figure.stand", label: "Miniatures", keywords: ["figurine", "statue", "character", "tabletop", "dnd"]),
                CategoryIconOption(symbolName: "theatermasks", label: "Cosplay & Props", keywords: ["mask", "helmet", "costume", "prop"]),
                CategoryIconOption(symbolName: "gamecontroller", label: "Gaming", keywords: ["controller", "stand", "console", "switch", "xbox", "ps5"]),
                CategoryIconOption(symbolName: "dice", label: "Tabletop & RPG", keywords: ["dnd", "board game", "dice tower", "token"]),
                CategoryIconOption(symbolName: "mountain.2", label: "Terrain & Scenery", keywords: ["diorama", "landscape", "tabletop", "wargaming"]),
                CategoryIconOption(symbolName: "tree", label: "Foliage & Nature", keywords: ["terrain", "forest", "scenery", "tree"]),
                CategoryIconOption(symbolName: "building.2", label: "Architecture", keywords: ["buildings", "ruins", "city", "terrain", "scale"]),
                CategoryIconOption(symbolName: "crown", label: "Fantasy & Chess", keywords: ["king", "prop", "cosplay", "royal"]),
                CategoryIconOption(symbolName: "shield", label: "Armor & Emblems", keywords: ["cosplay", "fantasy", "badge", "crest"]),
                CategoryIconOption(symbolName: "trophy", label: "Trophies & Awards", keywords: ["prize", "display", "stand", "medal"]),
                CategoryIconOption(symbolName: "puzzlepiece", label: "Puzzles & Toys", keywords: ["fidget", "toy", "brainteaser", "game"]),
                CategoryIconOption(symbolName: "wand.and.stars", label: "Fantasy Props", keywords: ["magic", "wand", "cosplay", "prop"]),
                CategoryIconOption(symbolName: "sparkles", label: "Decor & Art", keywords: ["vase", "sculpture", "aesthetic", "decorative"]),
                CategoryIconOption(symbolName: "flame", label: "Lanterns & Dragons", keywords: ["candle", "fire", "dragon", "tea light"])
            ]
        ),
        CategoryIconGroup(
            title: "Home, Kitchen & Nature",
            icons: [
                CategoryIconOption(symbolName: "house", label: "Household", keywords: ["home", "mount", "bracket", "wall", "decor"]),
                CategoryIconOption(symbolName: "lamp.desk", label: "Lamps & Shades", keywords: ["desk", "lighting", "shade", "decor"]),
                CategoryIconOption(symbolName: "sofa", label: "Living Room", keywords: ["furniture", "remote", "holder", "home"]),
                CategoryIconOption(symbolName: "fork.knife", label: "Kitchen", keywords: ["utensil", "cooking", "drawer", "holder"]),
                CategoryIconOption(symbolName: "cup.and.saucer", label: "Coffee & Coasters", keywords: ["espresso", "coaster", "kitchen", "tamper"]),
                CategoryIconOption(symbolName: "mug", label: "Drinkware", keywords: ["coaster", "cup", "holder", "mug"]),
                CategoryIconOption(symbolName: "bathtub", label: "Bathroom", keywords: ["soap", "toothbrush", "holder", "bath"]),
                CategoryIconOption(symbolName: "leaf", label: "Planters & Garden", keywords: ["plant", "pot", "succulent", "botanical"]),
                CategoryIconOption(symbolName: "pawprint", label: "Pets", keywords: ["dog", "cat", "tag", "bowl", "animal"]),
                CategoryIconOption(symbolName: "bird", label: "Birds & Wildlife", keywords: ["animal", "feeder", "nature", "figurine"]),
                CategoryIconOption(symbolName: "hare", label: "Animals & Articulated", keywords: ["creature", "toy", "flexi", "figurine"]),
                CategoryIconOption(symbolName: "heart", label: "Gifts & Keepsakes", keywords: ["favorite", "love", "decor", "gift"]),
                CategoryIconOption(symbolName: "star", label: "Ornaments", keywords: ["holiday", "decor", "christmas", "star"]),
                CategoryIconOption(symbolName: "gift", label: "Seasonal & Gifts", keywords: ["box", "holiday", "present", "seasonal"])
            ]
        ),
        CategoryIconGroup(
            title: "Vehicles, Hobbies & Outdoors",
            icons: [
                CategoryIconOption(symbolName: "car", label: "Automotive & RC", keywords: ["vehicle", "garage", "rc", "car", "clip"]),
                CategoryIconOption(symbolName: "bicycle", label: "Cycling", keywords: ["bike", "mount", "light", "bracket", "outdoor"]),
                CategoryIconOption(symbolName: "airplane", label: "Drones & Aviation", keywords: ["fpv", "rc", "plane", "quadcopter", "wing"]),
                CategoryIconOption(symbolName: "sailboat", label: "Boats & Marine", keywords: ["benchy", "ship", "water", "rc"]),
                CategoryIconOption(symbolName: "tent", label: "Camping & Gear", keywords: ["outdoor", "hiking", "carabiner", "camp"]),
                CategoryIconOption(symbolName: "binoculars", label: "Optics & Field", keywords: ["astronomy", "telescope", "outdoor", "scope"]),
                CategoryIconOption(symbolName: "compass.drawing", label: "Drafting & Math", keywords: ["cad", "design", "engineering", "geometry"]),
                CategoryIconOption(symbolName: "dumbbell", label: "Fitness & Sports", keywords: ["gym", "workout", "rack", "sport"]),
                CategoryIconOption(symbolName: "music.note", label: "Music", keywords: ["audio", "instrument", "stand", "sound"]),
                CategoryIconOption(symbolName: "guitars", label: "Instruments", keywords: ["guitar", "hanger", "pick", "music"]),
                CategoryIconOption(symbolName: "paintbrush", label: "Model Painting", keywords: ["miniature", "hobby", "rack", "brush"]),
                CategoryIconOption(symbolName: "paintpalette", label: "Swatches & Art", keywords: ["filament", "color", "swatch", "craft"])
            ]
        )
    ]

    /// Flat ordered list of all curated outlined SF Symbols for the category editor picker.
    public static var categoryIconChoices: [String] {
        categoryIconGroups.flatMap { $0.icons.map(\.symbolName) }
    }

    /// Filters icon groups by search text (matches label, symbol name, or keywords).
    public static func filteredIconGroups(matching query: String) -> [CategoryIconGroup] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return categoryIconGroups
        }
        return categoryIconGroups.compactMap { group in
            let matches = group.icons.filter { $0.matches(query: trimmed) }
            guard !matches.isEmpty else { return nil }
            return CategoryIconGroup(title: group.title, icons: matches)
        }
    }

    /// Resolves a direct SF Symbol name typed in the search field if it is valid and not already in the curated catalog.
    public static func customSymbolCandidate(for query: String) -> String? {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains(" ") else { return nil }
        let normalized = normalizedCategorySymbol(trimmed)
        guard isValidSystemSymbol(trimmed) || isValidSystemSymbol(normalized) else { return nil }
        let candidate = isValidSystemSymbol(normalized) ? normalized : trimmed
        // Ensure it wasn't just the default fallback for an invalid string
        if candidate == defaultCategorySymbol && trimmed != defaultCategorySymbol && trimmed != "\(defaultCategorySymbol).fill" {
            return nil
        }
        return categoryIconChoices.contains(candidate) ? nil : candidate
    }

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

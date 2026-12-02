import AppKit
import Observation
import SwiftUI

// MARK: - Main Window Menu Command State

struct MainWindowCommandState: Equatable, Sendable {
    var viewMode: BrowserViewMode = .grid
    var sortOrder: BrowserSortOrder = .dateModified
    var groupRelatedModels: Bool = true
    var showInspector: Bool = true
    var isScanning: Bool = false
    var hasItems: Bool = false
    var hasActiveModal: Bool = false
    var canGoBackFromGroup: Bool = false
    var selectedItemCount: Int = 0
    var selectedGroupPartCount: Int? = nil
    var canExpandPreview: Bool = false
    var defaultSlicerName: String = "Slicer"

    var canSendToSlicer: Bool {
        !hasActiveModal && (selectedGroupPartCount != nil || selectedItemCount > 0)
    }

    var canDeleteSelected: Bool {
        !hasActiveModal && (selectedGroupPartCount != nil || selectedItemCount > 0)
    }

    var canOpenPreview: Bool {
        !hasActiveModal && canExpandPreview
    }

    var canRunAICategorize: Bool {
        !hasActiveModal && hasItems
    }

    var sendToSlicerMenuTitle: String {
        if let groupCount = selectedGroupPartCount {
            return "Send All \(groupCount) Parts to \(defaultSlicerName)"
        }
        if selectedItemCount > 1 {
            return "Send \(selectedItemCount) Models to \(defaultSlicerName)"
        }
        return "Send Selected to \(defaultSlicerName)"
    }

    var deleteMenuTitle: String {
        if let groupCount = selectedGroupPartCount {
            return "Delete Group (\(groupCount) Models)…"
        }
        if selectedItemCount > 1 {
            return "Delete \(selectedItemCount) Models…"
        }
        return "Delete Selected…"
    }

    var inspectorToggleMenuTitle: String {
        showInspector ? "Hide Inspector" : "Show Inspector"
    }
}

// MARK: - Focused Scene Command Controller

@MainActor
@Observable
final class MainWindowCommandController {
    var state = MainWindowCommandState()

    @ObservationIgnored var onImportFiles: () -> Void = {}
    @ObservationIgnored var onAddWatchedFolder: () -> Void = {}
    @ObservationIgnored var onScanFiles: () -> Void = {}
    @ObservationIgnored var onFocusSearch: () -> Void = {}
    @ObservationIgnored var onSetViewMode: (BrowserViewMode) -> Void = { _ in }
    @ObservationIgnored var onSetSortOrder: (BrowserSortOrder) -> Void = { _ in }
    @ObservationIgnored var onSetGroupRelatedModels: (Bool) -> Void = { _ in }
    @ObservationIgnored var onToggleInspector: () -> Void = {}
    @ObservationIgnored var onGoBackFromGroup: () -> Void = {}
    @ObservationIgnored var onSendSelectedToSlicer: () -> Void = {}
    @ObservationIgnored var onExpandPreview: () -> Void = {}
    @ObservationIgnored var onOpenAICategorize: () -> Void = {}
    @ObservationIgnored var onDeleteSelected: () -> Void = {}

    func importFiles() { onImportFiles() }
    func addWatchedFolder() { onAddWatchedFolder() }
    func scanFiles() { onScanFiles() }
    func focusSearch() { onFocusSearch() }
    func setViewMode(_ mode: BrowserViewMode) { onSetViewMode(mode) }
    func setSortOrder(_ order: BrowserSortOrder) { onSetSortOrder(order) }
    func toggleGroupRelatedModels() { onSetGroupRelatedModels(!state.groupRelatedModels) }
    func toggleInspector() { onToggleInspector() }
    func goBackFromGroup() { onGoBackFromGroup() }
    func sendSelectedToSlicer() { onSendSelectedToSlicer() }
    func expandPreview() { onExpandPreview() }
    func openAICategorize() { onOpenAICategorize() }
    func deleteSelected() { onDeleteSelected() }
}

extension FocusedValues {
    @Entry var printVaultCommands: MainWindowCommandController?
}

// MARK: - Canonical macOS Menu Bar Commands

struct PrintVaultCommands: Commands {
    @FocusedValue(\.printVaultCommands) private var commands
    let openAboutWindow: () -> Void

    var body: some Commands {
        CommandGroup(replacing: .appInfo) {
            Button("About PrintVault") {
                openAboutWindow()
            }
        }

        CommandGroup(replacing: .saveItem) {}

        CommandGroup(after: .newItem) {
            Button("Import 3D Files or Folder…") {
                commands?.importFiles()
            }
            .keyboardShortcut("i", modifiers: [.command, .shift])
            .disabled(commands == nil || commands?.state.hasActiveModal == true)

            Button("Add Watched Folder…") {
                commands?.addWatchedFolder()
            }
            .disabled(commands == nil || commands?.state.hasActiveModal == true)

            Divider()

            Button("Scan Watched Folders & Spotlight") {
                commands?.scanFiles()
            }
            .keyboardShortcut("r", modifiers: [.command])
            .disabled(commands == nil || commands?.state.isScanning == true)
        }

        CommandGroup(after: .pasteboard) {
            Divider()
            Button("Find…") {
                commands?.focusSearch()
            }
            .keyboardShortcut("f", modifiers: [.command])
            .disabled(commands == nil || commands?.state.hasActiveModal == true)
        }

        CommandGroup(before: .sidebar) {
            Button {
                commands?.setViewMode(.grid)
            } label: {
                if commands?.state.viewMode == .grid {
                    Label("as Grid", systemImage: "checkmark")
                } else {
                    Text("as Grid")
                }
            }
            .keyboardShortcut("1", modifiers: [.command])
            .disabled(commands == nil)

            Button {
                commands?.setViewMode(.table)
            } label: {
                if commands?.state.viewMode == .table {
                    Label("as Table", systemImage: "checkmark")
                } else {
                    Text("as Table")
                }
            }
            .keyboardShortcut("2", modifiers: [.command])
            .disabled(commands == nil)

            Divider()

            Button {
                commands?.toggleGroupRelatedModels()
            } label: {
                if commands?.state.groupRelatedModels == true {
                    Label("Group Related Models", systemImage: "checkmark")
                } else {
                    Text("Group Related Models")
                }
            }
            .disabled(commands == nil)

            Menu("Sort By") {
                ForEach(BrowserSortOrder.allCases) { order in
                    Button {
                        commands?.setSortOrder(order)
                    } label: {
                        if commands?.state.sortOrder == order {
                            Label(order.rawValue, systemImage: "checkmark")
                        } else {
                            Text(order.rawValue)
                        }
                    }
                }
            }
            .disabled(commands == nil)

            Divider()

            Button("Back to Library") {
                commands?.goBackFromGroup()
            }
            .keyboardShortcut("[", modifiers: [.command])
            .disabled(commands?.state.canGoBackFromGroup != true)

            Divider()
        }

        CommandGroup(after: .sidebar) {
            Button(commands?.state.inspectorToggleMenuTitle ?? "Show Inspector") {
                commands?.toggleInspector()
            }
            .keyboardShortcut("i", modifiers: [.command, .option])
            .disabled(commands == nil)
        }

        CommandMenu("Model") {
            Button(commands?.state.sendToSlicerMenuTitle ?? "Send Selected to Default Slicer") {
                commands?.sendSelectedToSlicer()
            }
            .keyboardShortcut(.return, modifiers: [.command])
            .disabled(commands?.state.canSendToSlicer != true)

            Button("Expand 3D Preview") {
                commands?.expandPreview()
            }
            .keyboardShortcut("y", modifiers: [.command])
            .disabled(commands?.state.canOpenPreview != true)

            Button("AI Auto-Categorize…") {
                commands?.openAICategorize()
            }
            .disabled(commands?.state.canRunAICategorize != true)

            Divider()

            Button(commands?.state.deleteMenuTitle ?? "Delete Selected…") {
                commands?.deleteSelected()
            }
            .keyboardShortcut(.delete, modifiers: [.command])
            .disabled(commands?.state.canDeleteSelected != true)
        }
    }
}

// MARK: - Window-Modal NSOpenPanel Helper

@MainActor
enum WindowOpenPanel {
    static func present(_ panel: NSOpenPanel, completion: @escaping @MainActor ([URL]) -> Void) {
        if let window = NSApp.keyWindow {
            panel.beginSheetModal(for: window) { response in
                guard response == .OK else { return }
                let urls = panel.urls
                MainActor.assumeIsolated {
                    completion(urls)
                }
            }
        } else if panel.runModal() == .OK {
            completion(panel.urls)
        }
    }
}

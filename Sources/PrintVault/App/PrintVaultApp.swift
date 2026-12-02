import SwiftUI
import SwiftData
import AppKit
import os

final class PrintVaultAppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}

@MainActor
private final class AboutWindowController: NSObject, NSWindowDelegate {
    static let shared = AboutWindowController()

    private var window: NSWindow?

    func show(modelContainer: ModelContainer) {
        if let existing = window, existing.isVisible {
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let hostingController = NSHostingController(
            rootView: AboutView().modelContainer(modelContainer)
        )
        let aboutWindow = NSWindow(contentViewController: hostingController)
        aboutWindow.title = "About PrintVault"
        aboutWindow.styleMask = [.titled, .closable]
        aboutWindow.isReleasedWhenClosed = false
        aboutWindow.isExcludedFromWindowsMenu = true
        aboutWindow.isRestorable = false
        aboutWindow.delegate = self
        aboutWindow.center()
        aboutWindow.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        self.window = aboutWindow
    }

    func windowWillClose(_ notification: Notification) {
        if (notification.object as? NSWindow) === window {
            window = nil
        }
    }
}

@main
struct PrintVaultApp: App {
    private static let logger = Logger(subsystem: "com.printvault.PrintVault", category: "App")

    @NSApplicationDelegateAdaptor(PrintVaultAppDelegate.self) private var appDelegate
    let sharedModelContainer: ModelContainer
    let persistenceWarning: String?

    init() {
        // Enforce single running instance BEFORE opening SwiftData SQLite store
        SingleInstanceGuard.shared.enforceSingleInstanceOrTerminate()
        let (container, warning) = Self.makeModelContainer()
        self.sharedModelContainer = container
        self.persistenceWarning = warning
        NSApplication.shared.setActivationPolicy(.regular)
        #if SWIFT_PACKAGE
        if let iconURL = Bundle.module.url(forResource: "AppIcon", withExtension: "icns"),
           let iconImage = NSImage(contentsOf: iconURL) {
            NSApplication.shared.applicationIconImage = iconImage
        }
        #endif
    }

    private static func makeModelContainer() -> (ModelContainer, String?) {
        let schema = Schema([
            PrintFileItem.self,
            PrintCategory.self,
            WatchedFolder.self
        ])
        let modelConfiguration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: false)
        do {
            let container = try ModelContainer(for: schema, configurations: [modelConfiguration])
            return (container, nil)
        } catch {
            logger.fault("Failed to open persistent SwiftData store: \(error.localizedDescription, privacy: .public). Falling back to temporary in-memory store.")
            let fallbackConfig = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
            do {
                let container = try ModelContainer(for: schema, configurations: [fallbackConfig])
                let warning = "Library database could not be opened (\(error.localizedDescription)). Running in temporary in-memory mode — changes will not be saved when you quit."
                return (container, warning)
            } catch let fallbackError {
                fatalError("Unable to initialize SwiftData ModelContainer (persistent: \(error), fallback: \(fallbackError))")
            }
        }
    }

    var body: some Scene {
        Window("PrintVault", id: "main") {
            ContentView(persistenceWarning: persistenceWarning)
                .frame(minWidth: 1080, minHeight: 680)
        }
        .modelContainer(sharedModelContainer)
        .windowStyle(.titleBar)
        .windowToolbarStyle(.unified)
        .commands {
            PrintVaultCommands {
                AboutWindowController.shared.show(modelContainer: sharedModelContainer)
            }
        }

        Window("3D Preview", id: "preview") {
            ExpandedPreview3DWindow(
                previewState: PreviewWindowState.shared,
                slicerService: SlicerService.shared
            )
            .frame(minWidth: 560, minHeight: 420)
        }
        .modelContainer(sharedModelContainer)
        .windowStyle(.titleBar)
        .windowToolbarStyle(.unified)
        .defaultSize(width: 920, height: 680)
        .restorationBehavior(.disabled)

        Settings {
            SlicerSettingsView(
                slicerService: SlicerService.shared,
                isEmbeddedInSettingsWindow: true
            )
        }
    }
}

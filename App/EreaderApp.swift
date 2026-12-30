import SwiftUI

@main
struct EreaderApp: App {
    /// Only for the reader's orientation lock (P5.4).
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var environment: AppEnvironment?
    @State private var importController: BookImportController?
    @State private var syncCoordinator: SyncCoordinator?
    @State private var comicsSync: SyncCoordinator?

    init() {
        do {
            let environment = try AppEnvironment.live()
            _environment = State(initialValue: environment)
            _importController = State(initialValue: BookImportController(importer: environment.importer))
            _syncCoordinator = State(
                initialValue: SyncCoordinator(engine: environment.syncEngine, bookSources: environment.bookSources)
            )
            _comicsSync = State(
                initialValue: SyncCoordinator(
                    engine: environment.comics.syncEngine,
                    bookSources: environment.comics.bookSources
                )
            )
        } catch {
            // Leaves both nil, so the body shows the "Can't Open Library" message.
        }
    }

    var body: some Scene {
        WindowGroup {
            if let environment, let importController, let syncCoordinator {
                RootView()
                    .environment(\.appEnvironment, environment)
                    .environment(importController)
                    .environment(syncCoordinator)
                    .environment(\.comicsSync, comicsSync)
                    // "Open in…" and Files-app taps on an EPUB (CFBundleDocumentTypes in Info.plist).
                    .onOpenURL { url in
                        Task { await importController.importBooks([url]) }
                    }
                    .task { await environment.prepareAtLaunch() }
                    #if DEBUG
                        // The reader leak check (P5.8): how many readers are still alive.
                        .overlay(alignment: .top) {
                            if ProcessInfo.processInfo.arguments.contains("-UITestLeakCheck") {
                                ReaderLifetimesLabel()
                            }
                        }
                    #endif
            } else {
                ContentUnavailableView(
                    "Can't Open Library",
                    systemImage: "exclamationmark.triangle",
                    description: Text("The library database couldn't be opened. Restart the app to try again.")
                        .foregroundStyle(.secondaryText)
                )
            }
        }
    }
}

/// The app's four top-level tabs. See docs/UI_SPEC.md.
struct RootView: View {
    @Environment(\.comicsSync) private var comicsSync

    var body: some View {
        TabView {
            LibraryView()
                .tabItem { Label("Library", systemImage: "books.vertical") }
            ComicsView()
                .forComics(sync: comicsSync)
                .tabItem { Label("Comics", systemImage: "book.pages") }
            CollectionsView()
                .tabItem { Label("Collections", systemImage: "rectangle.stack") }
            SettingsView()
                .tabItem { Label("Settings", systemImage: "gearshape") }
        }
        // Settings › Appearance: the palette, light or dark, and the button colour.
        .modifier(AppAppearanceModifier())
    }
}

import SwiftUI

/// Settings › About & Privacy (P4.4): the version, what the app does with data, the privacy policy (once it has a
/// URL), open-source licences, and *Delete All App Data* (App Store guideline 5.1.1(v)).
/// See docs/UI_SPEC.md#settings.
struct AboutPrivacyView: View {
    /// The hosted privacy policy: `site/privacy/index.html`, published to GitHub Pages by `.github/workflows/pages.yml`
    /// (docs/SECURITY_AND_APP_STORE.md). The row is hidden if this is nil.
    static let privacyPolicyURL = URL(string: "https://nick-mccarthy.github.io/Mobile-Ereader/privacy/")

    @Environment(\.appEnvironment) private var environment
    @Environment(SyncCoordinator.self) private var sync
    @Environment(\.comicsSync) private var comicsSync
    @Environment(\.dismiss) private var dismiss
    @State private var confirming = false
    @State private var deleting = false
    @State private var failed = false

    var body: some View {
        Form {
            ThemedRows {
                Section {
                    InfoRow(label: "Version", value: Self.appVersion)
                }
                Section {
                    Text(
                        """
                        Your library stays on this iPhone. The app reads files only from the services you link, \
                        and sends nothing anywhere else. There's no account and no tracking.
                        """
                    )
                    if let url = Self.privacyPolicyURL {
                        Link("Privacy Policy", destination: url)
                    }
                } header: {
                    Text("Privacy").foregroundStyle(.secondaryText)
                }
                Section {
                    NavigationLink("Open-Source Licences", value: SettingsRoute.licences)
                }
                Section {
                    if deleting {
                        ProgressView("Deleting…")
                    } else {
                        Button("Delete All App Data…") { confirming = true }
                            .foregroundStyle(.accessibleDestructive)
                    }
                }
            }
        }
        .themedScreen()
        .navigationTitle("About & Privacy")
        .confirmationDialog("Delete All App Data?", isPresented: $confirming, titleVisibility: .visible) {
            Button("Delete All Data", role: .destructive) { Task { await deleteAll() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(
                """
                Every book, comic, collection, series, bookmark, and setting on this iPhone is deleted, and all sources \
                are unlinked. Files in iCloud Drive, Dropbox, and OneDrive aren't changed. This can't be undone.
                """
            )
        }
        .alert("Couldn't Delete All Data", isPresented: $failed) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Some data couldn't be deleted. Try again.")
        }
    }

    /// Stops syncing, erases the library with its files and tokens, clears the app's settings, and goes back to
    /// Settings.
    private func deleteAll() async {
        guard let environment else { return }
        deleting = true
        defer { deleting = false }
        await sync.reset()
        await comicsSync?.reset()
        do {
            try await environment.eraser.eraseAll()
        } catch {
            failed = true
            return
        }
        if let domain = Bundle.main.bundleIdentifier {
            UserDefaults.standard.removePersistentDomain(forName: domain)
        }
        dismiss()
    }

    static var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "–"
    }
}

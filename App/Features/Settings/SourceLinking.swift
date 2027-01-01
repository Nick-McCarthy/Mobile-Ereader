import Core
import LibraryServices
import Persistence
import RemoteSources
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// A link in progress from Settings: the system's folder picker, or signing in to Dropbox or OneDrive and then choosing
/// a folder. The screen with `BookSourcesSection` owns it and shows its sheets with `View.linksSources`.
@MainActor @Observable
final class SourceLinking {
    var pickingFolder = false
    /// Dropbox or OneDrive, from tapping its row until the folder browser opens.
    private(set) var signingIn: SourceKind?
    /// Signed in to Dropbox or OneDrive; choosing the folder.
    var pendingLink: PendingLink?
    var errorMessage: String?

    /// Shows the service's sign-in page; once signed in, the folder browser.
    func signIn(to kind: SourceKind, with linking: BookSources) async {
        guard signingIn == nil else { return }
        signingIn = kind
        defer { signingIn = nil }
        do {
            let pending = try await linking.signIn(to: kind)
            await PresentedScreens.waitUntilClosed()
            pendingLink = pending
        } catch RemoteSourceError.cancelled {
            // The user closed the sign-in page.
        } catch {
            await show(
                error: String(
                    localized: "Couldn't sign in to \(kind.serviceName). Check your connection and try again."
                )
            )
        }
    }

    /// Shows the message once the picker, browser, or sign-in page before it has closed.
    func show(error message: String) async {
        await PresentedScreens.waitUntilClosed()
        errorMessage = message
    }
}

/// Screens shown over the app, such as the system's sign-in page.
@MainActor
enum PresentedScreens {
    /// The sign-in page hands back its result while it is still closing, and UIKit drops a sheet or alert that is
    /// presented then: signing in seemed to do nothing, and only a second try opened the folder browser (P7.3). So
    /// wait for it to go first. Gives up after `timeout`, so a screen that stays can't block the app.
    static func waitUntilClosed(timeout: Duration = .seconds(5)) async {
        let deadline = ContinuousClock.now + timeout
        while isShowingAny, ContinuousClock.now < deadline {
            do {
                try await Task.sleep(for: .milliseconds(50))
            } catch {
                return
            }
        }
    }

    /// Also true until the app is active again: it isn't while the system's sign-in alert is up.
    private static var isShowingAny: Bool {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let active = scenes.first(where: { $0.activationState == .foregroundActive }) else { return true }
        return active.windows.contains { $0.rootViewController?.presentedViewController != nil }
    }
}

extension View {
    /// Shows the folder picker, folder browser, and errors of linking a source. Goes on the whole screen, not on a
    /// section or row of its form: those come and go as the form updates, and take what they present with them.
    func linksSources(_ state: SourceLinking) -> some View {
        modifier(SourceLinkingSheets(state: state))
    }
}

private struct SourceLinkingSheets: ViewModifier {
    @Bindable var state: SourceLinking
    @Environment(\.appEnvironment) private var environment
    @Environment(\.libraryContent) private var content
    @Environment(SyncCoordinator.self) private var sync

    private var linking: BookSources? { environment?.sources(for: content).linking }

    func body(content view: Content) -> some View {
        view
            .fileImporter(isPresented: $state.pickingFolder, allowedContentTypes: [.folder]) { result in
                guard case .success(let url) = result else { return }
                Task { await link(url) }
            }
            .sheet(item: $state.pendingLink) { pending in
                RemoteFolderBrowser(
                    kind: pending.kind,
                    remote: pending.remote,
                    onChoose: { folder in finishLinking(pending, folder: folder) },
                    onCancel: { cancelLinking(pending) }
                )
            }
            .alert(
                "Couldn't Link Folder",
                isPresented: Binding(
                    get: { state.errorMessage != nil },
                    set: { if !$0 { state.errorMessage = nil } }
                )
            ) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(state.errorMessage ?? "")
            }
    }

    private func link(_ url: URL) async {
        let message = await FolderLinking.link(url, content: content, environment: environment, sync: sync)
        if let message { await state.show(error: message) }
    }

    private func finishLinking(_ pending: PendingLink, folder: RemoteFolder) {
        state.pendingLink = nil
        guard let linking else { return }
        Task {
            do {
                let source = try await linking.finishLinking(pending, folder: folder)
                await sync.sync(only: source.id)
            } catch {
                await state.show(error: String(localized: "\(pending.kind.serviceName) couldn't be linked. Try again."))
            }
        }
    }

    /// Backing out of the folder browser signs out again, so no tokens are left without a source.
    private func cancelLinking(_ pending: PendingLink) {
        state.pendingLink = nil
        guard let linking else { return }
        Task { await linking.cancelLinking(pending) }
    }
}

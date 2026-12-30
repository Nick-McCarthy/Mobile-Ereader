import Core
import Persistence
import SwiftUI

/// The slim banner at the top of the library and the Comics tab: sync progress while a sync runs, otherwise a prompt when a
/// source needs to be linked again. See docs/UI_SPEC.md (sync banner) and docs/REMOTE_SOURCES.md#robustness.
struct SyncBanner: View {
    @Environment(\.appEnvironment) private var environment
    @Environment(\.libraryContent) private var content
    @Environment(SyncCoordinator.self) private var sync
    @State private var needingRelink: [LibrarySource] = []

    var body: some View {
        Group {
            if let progress = sync.current, let status = SyncStatusText.running(progress, content: content) {
                banner {
                    ProgressView().controlSize(.small)
                    Text("\(progress.kind.serviceName): \(status)")
                }
            } else if let source = needingRelink.first {
                banner {
                    Image(systemName: "exclamationmark.triangle.fill").accessibilityHidden(true)
                    if source.kind == .iCloud {
                        Text("\(source.kind.serviceName) needs to be linked again. Open Settings to choose the folder.")
                    } else {
                        Text("\(source.kind.serviceName) needs to be linked again. Open Settings to sign in.")
                    }
                }
            }
        }
        .task {
            guard let environment else { return }
            do {
                for try await sources in environment.sources(for: content).repository.observeSources() {
                    needingRelink = sources.filter { $0.status == .needsRelink }
                }
            } catch {
                needingRelink = []
            }
        }
    }

    private func banner(@ViewBuilder content: () -> some View) -> some View {
        HStack(spacing: 8) {
            content()
        }
        .font(.footnote)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal)
        .padding(.vertical, 8)
        .background(.bar)
        .accessibilityElement(children: .combine)
    }
}

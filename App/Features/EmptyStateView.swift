import SwiftUI

/// An empty screen: an icon, a title, a description, and optional buttons, in a scroll view. Used instead of
/// `ContentUnavailableView`, which can't scroll: at large Dynamic Type sizes it grows taller than the screen and the
/// audit reports its text as clipped and not supporting Dynamic Type. See docs/UI_SPEC.md#all-screens.
struct EmptyStateView<Actions: View>: View {
    let title: LocalizedStringKey
    let systemImage: String
    let description: LocalizedStringKey
    @ViewBuilder let actions: Actions

    init(
        _ title: LocalizedStringKey,
        systemImage: String,
        description: LocalizedStringKey,
        @ViewBuilder actions: () -> Actions = { EmptyView() }
    ) {
        self.title = title
        self.systemImage = systemImage
        self.description = description
        self.actions = actions()
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                Image(systemName: systemImage)
                    .font(.largeTitle)
                    .imageScale(.large)
                    .foregroundStyle(.secondaryText)
                    .accessibilityHidden(true)
                Text(title)
                    .font(.title2.bold())
                    .accessibilityAddTraits(.isHeader)
                Text(description)
                    .foregroundStyle(.secondaryText)
                VStack(spacing: 12) {
                    actions
                }
                .padding(.top, 8)
                // Large bordered buttons: plain text buttons are under the audit's minimum hit area.
                .buttonStyle(.bordered)
                .controlSize(.large)
            }
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 32)
            .padding(.vertical, 48)
            .frame(maxWidth: .infinity)
        }
        .defaultScrollAnchor(.center)
    }
}

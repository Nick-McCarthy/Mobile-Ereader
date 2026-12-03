import SwiftUI

/// An open-source package the app includes, directly or through Readium, with its licence text (bundled from the
/// package's repository at the version in `Packages/EreaderKit/Package.resolved`).
struct Acknowledgement: Identifiable, Hashable {
    let name: String
    /// `App/Resources/Licenses/<file>.txt`.
    let file: String
    /// What VoiceOver reads, when the name looks like a file name to the accessibility audit ("SQLite.swift").
    var spokenName: String?

    var id: String { file }

    /// Every package in the resolved dependency graph. Update with `Package.resolved` (docs/CI_AND_BUILD.md).
    static let all: [Acknowledgement] = [
        Acknowledgement(name: "Readium Swift Toolkit", file: "swift-toolkit"),
        Acknowledgement(name: "GRDB", file: "grdb.swift"),
        Acknowledgement(name: "ZIPFoundation (Readium fork)", file: "zipfoundation"),
        Acknowledgement(name: "CryptoSwift", file: "cryptoswift"),
        Acknowledgement(name: "DifferenceKit", file: "differencekit"),
        Acknowledgement(name: "Fuzi (Readium fork)", file: "fuzi"),
        Acknowledgement(name: "GCDWebServer (Readium fork)", file: "gcdwebserver"),
        Acknowledgement(name: "SQLite.swift", file: "sqlite.swift", spokenName: "SQLite Swift"),
        Acknowledgement(name: "SwiftSoup", file: "swiftsoup"),
        Acknowledgement(name: "Zip", file: "zip"),
    ]

    /// The bundled licence text, or nil if it's missing from the bundle.
    var licenceText: String? {
        let url =
            Bundle.main.url(forResource: file, withExtension: "txt")
            ?? Bundle.main.url(forResource: file, withExtension: "txt", subdirectory: "Licenses")
        return url.flatMap { try? String(contentsOf: $0, encoding: .utf8) }
    }
}

/// Settings › About & Privacy › *Open-Source Licences* (P4.4).
struct LicencesView: View {
    var body: some View {
        List(Acknowledgement.all) { package in
            ThemedRows {
                NavigationLink(package.name, value: SettingsRoute.licence(package))
                    .accessibilityLabel(package.spokenName ?? package.name)
                    .accessibilityIdentifier("licence-row")
            }
        }
        .themedScreen()
        .navigationTitle("Licences")
    }
}

/// One package's licence, as published.
struct LicenceTextView: View {
    let package: Acknowledgement

    var body: some View {
        ScrollView {
            Text(package.licenceText ?? String(localized: "The licence text is missing from this build."))
                .font(.footnote)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
        }
        .themedScreen()
        .navigationTitle(package.name)
    }
}

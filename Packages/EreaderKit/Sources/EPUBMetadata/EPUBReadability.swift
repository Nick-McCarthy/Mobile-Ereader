import Foundation

/// Whether the reader can open a downloaded EPUB, checked before handing it to Readium (action plan P5.1).
public enum EPUBReadability: Equatable, Sendable {
    case readable
    /// LCP, Adobe ADEPT, or other DRM: the app doesn't decrypt books (docs/READER.md#performance--safety).
    case drmProtected
    /// Not an EPUB, a damaged archive, or no package document.
    case unreadable

    /// Font obfuscation (IDPF and Adobe) is allowed in `encryption.xml`: it hides embedded fonts, not the text.
    static let fontObfuscationAlgorithms: Set<String> = [
        "http://www.idpf.org/2008/embedding",
        "http://ns.adobe.com/pdf/enc#RC",
    ]

    /// Checks the EPUB at `url` without extracting it. Every EPUB is treated as untrusted: see `EPUBLimits`.
    public static func check(fileAt url: URL, limits: EPUBLimits = .standard) async -> EPUBReadability {
        guard let archive = try? await EPUBArchive(fileURL: url, limits: limits) else { return .unreadable }
        // LCP licences and Adobe ADEPT rights files sit beside the content they lock.
        let hasLicence = await archive.contains("META-INF/license.lcpl")
        let hasRights = await archive.contains("META-INF/rights.xml")
        if hasLicence || hasRights { return .drmProtected }
        if await archive.contains("META-INF/encryption.xml") {
            guard let data = try? await archive.data(at: "META-INF/encryption.xml"),
                let root = Markup.parse(data, maxDepth: limits.maxXMLDepth)
            else { return .unreadable }
            let algorithms = root.descendants(named: "EncryptionMethod").map { $0["Algorithm"] ?? "" }
            if algorithms.contains(where: { !fontObfuscationAlgorithms.contains($0) }) { return .drmProtected }
        }
        guard let packagePath = try? await EPUBMetadataReader.packageDocumentPath(in: archive, limits: limits)
        else { return .unreadable }
        return await archive.contains(packagePath) ? .readable : .unreadable
    }
}

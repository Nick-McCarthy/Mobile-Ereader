import Foundation

#if DEBUG
    /// Tiny EPUB 3 books (original text, two chapters) that the UI-test seed writes as the downloaded book's file, so
    /// the reader opens a real book. Generated with Python's zipfile; the mimetype entry is first and stored.
    enum UITestBook {
        static var epub: Data {
            data(plain)
        }

        /// Its first chapter runs a script that tries to reach https://example.com/ (and, 5 s later, to move the page
        /// there) and shows "Network blocked" or "Network reached", for the content-blocker test (A2.1).
        static var remoteLoadingEPUB: Data {
            data(remoteLoading)
        }

        private static func data(_ encoded: String) -> Data {
            Data(base64Encoded: encoded, options: .ignoreUnknownCharacters) ?? Data()
        }

        private static let plain = """
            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
            """

        private static let remoteLoading = """
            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
            """
    }
#endif

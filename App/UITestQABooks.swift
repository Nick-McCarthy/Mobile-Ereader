import Foundation

#if DEBUG
    import CoreGraphics
    import ImageIO
    import UniformTypeIdentifiers

    /// The reader QA books (P5.8), built at launch for UI tests with `-UITestQABook <name>`: the downloaded seed book's
    /// file becomes this book instead of the small two-chapter one. Every word and picture is generated here, so no
    /// copyrighted book is committed.
    enum UITestQABook: String, CaseIterable {
        /// EPUB 2: an NCX table of contents (with a nested entry), no navigation document.
        case epub2
        /// EPUB 3 fixed layout (`rendition:layout` `pre-paginated`): five pages laid out like print.
        case fixedLayout = "fixed-layout"
        /// EPUB 3 in Arabic, read right to left (`page-progression-direction="rtl"`).
        case rightToLeft = "rtl"
        /// Ten chapters with two large JPEG pictures each.
        case imageHeavy = "images"
        /// 40 parts of 10 chapters, each with 12 sections: 400 spine items and 5 240 contents entries, more than
        /// the contents drawer keeps (`ContentsEntry.maxEntries`).
        case long

        init?(arguments: [String]) {
            guard let flag = arguments.firstIndex(of: "-UITestQABook"), flag + 1 < arguments.count else { return nil }
            self.init(rawValue: arguments[flag + 1])
        }

        var epub: Data {
            var entries: [(path: String, data: Data)] = [
                ("mimetype", Data("application/epub+zip".utf8)),
                ("META-INF/container.xml", Data(Self.container.utf8)),
            ]
            for file in files {
                entries.append(("OEBPS/\(file.path)", file.data))
            }
            return UITestZip.archive(entries)
        }

        private var files: [(path: String, data: Data)] {
            switch self {
            case .epub2: Self.epub2Files
            case .fixedLayout: Self.fixedLayoutFiles
            case .rightToLeft: Self.rightToLeftFiles
            case .imageHeavy: Self.imageHeavyFiles
            case .long: Self.longFiles
            }
        }

        // MARK: EPUB 2

        private static var epub2Files: [(path: String, data: Data)] {
            let titles = ["The First Chapter", "The Second Chapter", "The Third Chapter"]
            var files: [(path: String, data: Data)] = []
            for (index, title) in titles.enumerated() {
                var body = "<h1>\(title)</h1>" + paragraphs(6, from: index)
                if index == 1 {
                    body += "<h2 id=\"later\">Later</h2>" + paragraphs(4, from: 3)
                }
                files.append(("chapter\(index + 1).xhtml", page(title: title, body: body, epub2: true)))
            }
            let later = NavPoint("Second, Later", "chapter2.xhtml#later")
            let points = [
                NavPoint("First", "chapter1.xhtml"),
                NavPoint("Second", "chapter2.xhtml", children: [later]),
                NavPoint("Third", "chapter3.xhtml"),
            ]
            var manifest = "<item id=\"ncx\" href=\"toc.ncx\" media-type=\"application/x-dtbncx+xml\"/>"
            var spine = ""
            for number in 1...3 {
                manifest += "<item id=\"c\(number)\" href=\"chapter\(number).xhtml\""
                manifest += " media-type=\"application/xhtml+xml\"/>"
                spine += "<itemref idref=\"c\(number)\"/>"
            }
            let package = """
                <?xml version="1.0" encoding="UTF-8"?>
                <package xmlns="http://www.idpf.org/2007/opf" version="2.0" unique-identifier="id">
                <metadata xmlns:dc="http://purl.org/dc/elements/1.1/" xmlns:opf="http://www.idpf.org/2007/opf">
                <dc:title>QA EPUB 2</dc:title>
                <dc:creator opf:role="aut">QA</dc:creator>
                <dc:language>en</dc:language>
                <dc:identifier id="id">urn:qa:epub2</dc:identifier>
                </metadata>
                <manifest>\(manifest)</manifest>
                <spine toc="ncx">\(spine)</spine>
                </package>
                """
            files.append(("content.opf", Data(package.utf8)))
            files.append(("toc.ncx", ncx(points)))
            return files
        }

        // MARK: Fixed layout

        private static let fixedLayoutStyle = """
            <meta name="viewport" content="width=600, height=900"/>
            <style>
            html, body { margin: 0; width: 600px; height: 900px; }
            body { background: #fdf6e3; color: #222; font-family: serif; }
            h1 { font-size: 64px; text-align: center; padding-top: 300px; margin: 0; }
            p { font-size: 28px; text-align: center; }
            </style>
            """

        private static var fixedLayoutFiles: [(path: String, data: Data)] {
            var files: [(path: String, data: Data)] = []
            var contents: [NavPoint] = []
            for number in 1...5 {
                let body = "<h1>Fixed Page \(number)</h1><p>A page laid out like print.</p>"
                let path = "page\(number).xhtml"
                files.append((path, page(title: "Page \(number)", body: body, head: fixedLayoutStyle)))
                contents.append(NavPoint("Page \(number)", path))
            }
            let metadata = """
                <meta property="rendition:layout">pre-paginated</meta>
                <meta property="rendition:spread">none</meta>
                """
            files += package3(
                title: "QA Fixed Layout",
                extraMetadata: metadata,
                spine: contents.map(\.href),
                contents: contents
            )
            return files
        }

        // MARK: Right to left

        /// Plain Arabic sentences, written for this test.
        private static let arabicSentences = [
            "كان البحر هادئاً في ذلك الصباح، وكانت الطيور تحلق فوق الميناء.",
            "جلس الصياد العجوز على الرصيف يصلح شباكه ببطء.",
            "مرت السفن الصغيرة واحدة تلو الأخرى نحو الأفق البعيد.",
            "وفي المساء عادت القوارب محملة بالسمك والحكايات.",
            "أشعل الأطفال الفوانيس على طول الشاطئ.",
            "ثم هبت ريح خفيفة من الغرب وحملت رائحة الملح.",
        ]

        private static var rightToLeftFiles: [(path: String, data: Data)] {
            let titles = ["الفصل الأول", "الفصل الثاني", "الفصل الثالث"]
            var files: [(path: String, data: Data)] = []
            var contents: [NavPoint] = []
            for (index, title) in titles.enumerated() {
                var body = "<h1>\(title)</h1>"
                for start in 0..<14 {
                    var sentences: [String] = []
                    for offset in 0..<5 {
                        sentences.append(arabicSentences[(start + offset + index) % arabicSentences.count])
                    }
                    body += "<p>\(sentences.joined(separator: " "))</p>"
                }
                let path = "chapter\(index + 1).xhtml"
                files.append((path, page(title: title, body: body, language: "ar", rightToLeft: true)))
                contents.append(NavPoint(title, path))
            }
            files += package3(
                title: "اختبار من اليمين إلى اليسار",
                language: "ar",
                spineAttributes: " page-progression-direction=\"rtl\"",
                spine: contents.map(\.href),
                contents: contents,
                rightToLeft: true
            )
            return files
        }

        // MARK: Pictures

        private static var imageHeavyFiles: [(path: String, data: Data)] {
            var files: [(path: String, data: Data)] = []
            var manifest: [String] = []
            var contents: [NavPoint] = []
            for chapter in 1...10 {
                var body = "<h1>Plates \(chapter)</h1>"
                for side in 0..<2 {
                    let number = (chapter - 1) * 2 + side + 1
                    let path = "images/plate\(number).jpg"
                    files.append((path, picture(number)))
                    manifest.append("<item id=\"i\(number)\" href=\"\(path)\" media-type=\"image/jpeg\"/>")
                    body += paragraphs(1, from: number)
                    body += "<p><img src=\"\(path)\" alt=\"Plate \(number)\" style=\"width: 100%;\"/></p>"
                }
                let path = "chapter\(chapter).xhtml"
                files.append((path, page(title: "Plates \(chapter)", body: body)))
                contents.append(NavPoint("Plates \(chapter)", path))
            }
            files += package3(
                title: "QA Pictures",
                manifestItems: manifest,
                spine: contents.map(\.href),
                contents: contents
            )
            return files
        }

        /// A 1000 × 1400 JPEG of coloured rings, different for each number.
        static func picture(_ number: Int) -> Data {
            let width = 1_000
            let height = 1_400
            let info = CGImageAlphaInfo.noneSkipLast.rawValue
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                let context = CGContext(
                    data: nil,
                    width: width,
                    height: height,
                    bitsPerComponent: 8,
                    bytesPerRow: 0,
                    space: space,
                    bitmapInfo: info
                )
            else { return Data() }
            context.setFillColor(colour(number, step: 0, brightness: 0.95))
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            context.setLineWidth(18)
            let square = CGRect(x: 0, y: 200, width: width, height: width)
            for ring in 0..<14 {
                context.setStrokeColor(colour(number, step: ring + 1, brightness: 0.7))
                let inset = CGFloat(ring) * 34
                context.strokeEllipse(in: square.insetBy(dx: inset, dy: inset))
            }
            guard let image = context.makeImage() else { return Data() }
            let data = NSMutableData()
            let type = UTType.jpeg.identifier as CFString
            guard let destination = CGImageDestinationCreateWithData(data as CFMutableData, type, 1, nil) else {
                return Data()
            }
            let options = [kCGImageDestinationLossyCompressionQuality: 0.7] as CFDictionary
            CGImageDestinationAddImage(destination, image, options)
            CGImageDestinationFinalize(destination)
            return data as Data
        }

        private static func colour(_ number: Int, step: Int, brightness: CGFloat) -> CGColor {
            let hue = CGFloat((number * 3 + step) % 20) / 20 * 2 * .pi
            let red = brightness * (0.5 + 0.5 * cos(hue))
            let green = brightness * (0.5 + 0.5 * cos(hue + 2.1))
            let blue = brightness * (0.5 + 0.5 * cos(hue + 4.2))
            return CGColor(red: red, green: green, blue: blue, alpha: 1)
        }

        // MARK: Long

        private static var longFiles: [(path: String, data: Data)] {
            var files: [(path: String, data: Data)] = []
            var spine: [String] = []
            var parts: [NavPoint] = []
            for part in 1...40 {
                var chapters: [NavPoint] = []
                let first = (part - 1) * 10 + 1
                for chapter in first..<first + 10 {
                    let path = "c\(chapter).xhtml"
                    var body = "<h1>Chapter \(chapter)</h1>"
                    var sections: [NavPoint] = []
                    for section in 1...12 {
                        body += "<h2 id=\"s\(section)\">Section \(section)</h2>"
                        body += paragraphs(1, from: chapter + section)
                        sections.append(NavPoint("Section \(section)", "\(path)#s\(section)"))
                    }
                    files.append((path, page(title: "Chapter \(chapter)", body: body)))
                    spine.append(path)
                    chapters.append(NavPoint("Chapter \(chapter)", path, children: sections))
                }
                parts.append(NavPoint("Part \(part)", chapters[0].href, children: chapters))
            }
            files += package3(title: "QA Long Book", spine: spine, contents: parts)
            return files
        }

        // MARK: Shared parts

        private static let container = """
            <?xml version="1.0" encoding="UTF-8"?>
            <container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
            <rootfiles>
            <rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/>
            </rootfiles>
            </container>
            """

        private static let epub2Doctype = """
            <!DOCTYPE html PUBLIC "-//W3C//DTD XHTML 1.1//EN" "http://www.w3.org/TR/xhtml11/DTD/xhtml11.dtd">
            """

        /// Plain English sentences, written for these tests.
        private static let sentences = [
            "The tide came in slowly over the grey stones of the harbour.",
            "A keeper climbed the lighthouse stairs each evening to trim the wick.",
            "Gulls argued over the nets that were spread to dry along the wall.",
            "Far out, a fishing boat turned for home with its lantern swinging.",
            "The baker on the hill opened his shutters before the sun was up.",
            "Children ran along the sea wall, counting the boats as they came in.",
            "Rain moved across the bay in long curtains and then was gone.",
            "By nightfall the village was quiet except for the sound of the waves.",
        ]

        /// `count` paragraphs of five sentences each, starting at sentence `seed`.
        private static func paragraphs(_ count: Int, from seed: Int) -> String {
            var html = ""
            for paragraph in 0..<count {
                var text: [String] = []
                for offset in 0..<5 {
                    text.append(sentences[(seed + paragraph + offset) % sentences.count])
                }
                html += "<p>\(text.joined(separator: " "))</p>"
            }
            return html
        }

        private struct NavPoint {
            let title: String
            let href: String
            let children: [NavPoint]

            init(_ title: String, _ href: String, children: [NavPoint] = []) {
                self.title = title
                self.href = href
                self.children = children
            }
        }

        private static func page(
            title: String,
            body: String,
            language: String = "en",
            rightToLeft: Bool = false,
            head: String = "",
            epub2: Bool = false
        ) -> Data {
            let doctype = epub2 ? epub2Doctype : "<!DOCTYPE html>"
            let direction = rightToLeft ? " dir=\"rtl\"" : ""
            let html = """
                <?xml version="1.0" encoding="UTF-8"?>
                \(doctype)
                <html xmlns="http://www.w3.org/1999/xhtml" xml:lang="\(language)" lang="\(language)"\(direction)>
                <head><title>\(title)</title>\(head)</head>
                <body>\(body)</body>
                </html>
                """
            return Data(html.utf8)
        }

        /// An EPUB 3 package document and navigation document.
        private static func package3(
            title: String,
            language: String = "en",
            extraMetadata: String = "",
            manifestItems: [String] = [],
            spineAttributes: String = "",
            spine: [String],
            contents: [NavPoint],
            rightToLeft: Bool = false
        ) -> [(path: String, data: Data)] {
            var manifest = "<item id=\"nav\" href=\"nav.xhtml\" properties=\"nav\""
            manifest += " media-type=\"application/xhtml+xml\"/>"
            var itemrefs = ""
            for (index, path) in spine.enumerated() {
                manifest += "<item id=\"s\(index)\" href=\"\(path)\" media-type=\"application/xhtml+xml\"/>"
                itemrefs += "<itemref idref=\"s\(index)\"/>"
            }
            manifest += manifestItems.joined()
            let package = """
                <?xml version="1.0" encoding="UTF-8"?>
                <package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="id">
                <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
                <dc:title>\(title)</dc:title>
                <dc:creator>QA</dc:creator>
                <dc:language>\(language)</dc:language>
                <dc:identifier id="id">urn:qa:\(spine.count)-\(contents.count)</dc:identifier>
                <meta property="dcterms:modified">2026-01-01T00:00:00Z</meta>
                \(extraMetadata)
                </metadata>
                <manifest>\(manifest)</manifest>
                <spine\(spineAttributes)>\(itemrefs)</spine>
                </package>
                """
            let body = "<nav xmlns:epub=\"http://www.idpf.org/2007/ops\" epub:type=\"toc\">\(list(contents))</nav>"
            let nav = page(title: title, body: body, language: language, rightToLeft: rightToLeft)
            return [("content.opf", Data(package.utf8)), ("nav.xhtml", nav)]
        }

        /// A navigation document's nested list.
        private static func list(_ points: [NavPoint]) -> String {
            var html = "<ol>"
            for point in points {
                html += "<li><a href=\"\(point.href)\">\(point.title)</a>"
                if !point.children.isEmpty { html += list(point.children) }
                html += "</li>"
            }
            return html + "</ol>"
        }

        /// An EPUB 2 NCX table of contents.
        private static func ncx(_ points: [NavPoint]) -> Data {
            var order = 0
            let navMap = navPoints(points, order: &order)
            let ncx = """
                <?xml version="1.0" encoding="UTF-8"?>
                <ncx xmlns="http://www.daisy.org/z3986/2005/ncx/" version="2005-1">
                <head><meta name="dtb:uid" content="urn:qa:epub2"/></head>
                <docTitle><text>QA EPUB 2</text></docTitle>
                <navMap>\(navMap)</navMap>
                </ncx>
                """
            return Data(ncx.utf8)
        }

        private static func navPoints(_ points: [NavPoint], order: inout Int) -> String {
            var xml = ""
            for point in points {
                order += 1
                xml += "<navPoint id=\"n\(order)\" playOrder=\"\(order)\">"
                xml += "<navLabel><text>\(point.title)</text></navLabel><content src=\"\(point.href)\"/>"
                xml += navPoints(point.children, order: &order)
                xml += "</navPoint>"
            }
            return xml
        }
    }

    /// The comics folder UI tests link with `-UITestLinkedComics` (P7): "Moth Tales" with three chapters, whose names
    /// only a natural sort puts in order, and a loose file, "One Shot". The pages are generated pictures.
    enum UITestComics {
        static func write(to folder: URL) throws {
            let tales = folder.appendingPathComponent("Moth Tales", isDirectory: true)
            try FileManager.default.createDirectory(at: tales, withIntermediateDirectories: true)
            for (index, name) in ["Chapter 1", "Chapter 2", "Chapter 10"].enumerated() {
                try chapter(index).write(to: tales.appendingPathComponent("\(name).cbz"))
            }
            try chapter(3).write(to: folder.appendingPathComponent("One Shot.cbz"))
        }

        private static func chapter(_ number: Int) -> Data {
            UITestZip.archive(
                (1...4).map { page in
                    (path: "page \(page).jpg", data: UITestQABook.picture(number * 4 + page))
                }
            )
        }
    }

    /// Writes a ZIP archive with every entry stored (not compressed), in the order given: enough for an EPUB, whose
    /// `mimetype` entry must come first and be stored.
    enum UITestZip {
        static func archive(_ entries: [(path: String, data: Data)]) -> Data {
            var archive = Data()
            var directory = Data()
            for entry in entries {
                let name = Data(entry.path.utf8)
                let fields = entryFields(crc: crc32(entry.data), size: entry.data.count, nameLength: name.count)
                let offset = UInt32(archive.count)
                // Local file header.
                archive.appendLittleEndian(UInt32(0x0403_4b50))
                archive.append(fields)
                archive.append(name)
                archive.append(entry.data)
                // Central directory record: made by, then the same fields, comment length, disk number, internal
                // and external attributes, and where the local header is.
                directory.appendLittleEndian(UInt32(0x0201_4b50))
                directory.appendLittleEndian(UInt16(20))
                directory.append(fields)
                directory.appendLittleEndian(UInt16(0))
                directory.appendLittleEndian(UInt16(0))
                directory.appendLittleEndian(UInt16(0))
                directory.appendLittleEndian(UInt32(0))
                directory.appendLittleEndian(offset)
                directory.append(name)
            }
            let directoryOffset = UInt32(archive.count)
            archive.append(directory)
            // End of central directory.
            archive.appendLittleEndian(UInt32(0x0605_4b50))
            archive.appendLittleEndian(UInt16(0))
            archive.appendLittleEndian(UInt16(0))
            archive.appendLittleEndian(UInt16(entries.count))
            archive.appendLittleEndian(UInt16(entries.count))
            archive.appendLittleEndian(UInt32(directory.count))
            archive.appendLittleEndian(directoryOffset)
            archive.appendLittleEndian(UInt16(0))
            return archive
        }

        /// Version needed, flags, method (stored), time, date (1 January 1980), CRC, both sizes, and the name and
        /// extra-field lengths.
        private static func entryFields(crc: UInt32, size: Int, nameLength: Int) -> Data {
            var fields = Data()
            fields.appendLittleEndian(UInt16(20))
            fields.appendLittleEndian(UInt16(0))
            fields.appendLittleEndian(UInt16(0))
            fields.appendLittleEndian(UInt16(0))
            fields.appendLittleEndian(UInt16(0x21))
            fields.appendLittleEndian(crc)
            fields.appendLittleEndian(UInt32(size))
            fields.appendLittleEndian(UInt32(size))
            fields.appendLittleEndian(UInt16(nameLength))
            fields.appendLittleEndian(UInt16(0))
            return fields
        }

        private static let table: [UInt32] = (0..<256).map { value in
            var crc = UInt32(value)
            for _ in 0..<8 {
                crc = crc & 1 == 1 ? 0xEDB8_8320 ^ (crc >> 1) : crc >> 1
            }
            return crc
        }

        private static func crc32(_ data: Data) -> UInt32 {
            var crc: UInt32 = 0xFFFF_FFFF
            for byte in data {
                crc = table[Int((crc ^ UInt32(byte)) & 0xFF)] ^ (crc >> 8)
            }
            return crc ^ 0xFFFF_FFFF
        }
    }

    extension Data {
        fileprivate mutating func appendLittleEndian<Value: FixedWidthInteger>(_ value: Value) {
            Swift.withUnsafeBytes(of: value.littleEndian) { append(contentsOf: $0) }
        }
    }
#endif

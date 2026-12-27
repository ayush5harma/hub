import PDFKit
import UIKit
import HubCore

/// What the app needs to know about a résumé PDF: its pages, what a job site would read from it, when it
/// was made, and a picture of its first page.
enum ResumePDF {
    struct Reading: Equatable, Sendable {
        var pages: Int
        var check: ResumeTextCheck
        /// The date the PDF says it was made, when it says.
        var made: Date?
    }

    /// Nil for anything that does not open as a PDF without a password.
    static func read(_ data: Data) -> Reading? {
        guard ResumeBuild.looksLikePDF(data), let document = PDFDocument(data: data), !document.isLocked,
              document.pageCount > 0 else { return nil }
        let text = (0..<document.pageCount).compactMap { document.page(at: $0)?.string }.joined(separator: "\n")
        let check = ResumeTextCheck(text: text, pages: document.pageCount, ligatureShapes: ligatureShapes(data))
        return Reading(pages: document.pageCount, check: check,
                       made: document.documentAttributes?[PDFDocumentAttribute.creationDateAttribute] as? Date)
    }

    static func thumbnail(_ url: URL, size: CGSize) -> UIImage? {
        PDFDocument(url: url)?.page(at: 0)?.thumbnail(of: size, for: .mediaBox)
    }

    /// Joined-letter glyphs named in the fonts' ToUnicode tables; subset fonts list only what the page uses.
    private static func ligatureShapes(_ data: Data) -> Int {
        guard let provider = CGDataProvider(data: data as CFData), let document = CGPDFDocument(provider) else { return 0 }
        var tables = Set<Data>()
        for number in 1...max(1, document.numberOfPages) {
            guard let page = document.page(at: number), let resources = resources(page.dictionary) else { continue }
            var fonts: CGPDFDictionaryRef?
            guard CGPDFDictionaryGetDictionary(resources, "Font", &fonts), let fonts else { continue }
            CGPDFDictionaryApplyBlock(fonts, { _, object, _ in
                var font: CGPDFDictionaryRef?
                var stream: CGPDFStreamRef?
                var format = CGPDFDataFormat.raw
                if CGPDFObjectGetValue(object, .dictionary, &font), let font,
                   CGPDFDictionaryGetStream(font, "ToUnicode", &stream), let stream,
                   let table = CGPDFStreamCopyData(stream, &format) {
                    tables.insert(table as Data)
                }
                return true
            }, nil)
        }
        return tables.reduce(0) { $0 + ResumeTextCheck.ligatureShapes(inToUnicode: String(decoding: $1, as: UTF8.self)) }
    }

    /// A page's resources may be inherited from the page tree above it.
    private static func resources(_ page: CGPDFDictionaryRef?) -> CGPDFDictionaryRef? {
        var node = page
        for _ in 0..<20 {
            guard let current = node else { return nil }
            var found: CGPDFDictionaryRef?
            if CGPDFDictionaryGetDictionary(current, "Resources", &found), let found { return found }
            var parent: CGPDFDictionaryRef?
            node = CGPDFDictionaryGetDictionary(current, "Parent", &parent) ? parent : nil
        }
        return nil
    }
}

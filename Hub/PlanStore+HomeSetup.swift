import Foundation
import ImageIO
import PDFKit
import UniformTypeIdentifiers
import HubCore

/// A PDF picked in Files, or a photo from Files or Photos made into one, read into memory so nothing
/// is written until the form is saved.
struct PickedPDF: Equatable, Sendable {
    /// A scanned deed runs to a few megabytes; every backup carries the whole file.
    static let sizeLimit = 30_000_000

    enum Refusal: LocalizedError {
        case tooLarge, notPDF, notPhoto

        var errorDescription: String? {
            switch self {
            case .tooLarge: "That file is over 30 MB. Attach a smaller copy."
            case .notPDF: "That file is not a PDF or a photo that opens."
            case .notPhoto: "That photo could not be read."
            }
        }
    }

    let name: String
    let data: Data

    init(name: String, data: Data) throws {
        guard data.count <= Self.sizeLimit else { throw Refusal.tooLarge }
        guard let document = PDFDocument(data: data), document.pageCount > 0 else { throw Refusal.notPDF }
        self.name = name
        self.data = data
    }

    /// The longest side a photo is kept at, in pixels: an A4 page at about 250 dots an inch, so small
    /// print on a photographed paper stays readable and a 48 megapixel shot does not fill the backup.
    static let photoPixelLimit = 3_000

    /// A photo as a PDF, so it is stored, backed up, shown and shared exactly as an attached
    /// PDF is. `named` is the file's own name; its extension gives way to ".pdf".
    init(photo data: Data, named: String) throws {
        guard data.count <= Self.sizeLimit else { throw Refusal.tooLarge }
        guard let page = Self.paged(data) else { throw Refusal.notPhoto }
        let base = (named as NSString).deletingPathExtension
        try self.init(name: (base.isEmpty ? "Photo" : base) + ".pdf", data: page)
    }

    /// A file from Files: a PDF as it is, a picture made into one.
    init(file data: Data, named: String) throws {
        guard data.count <= Self.sizeLimit else { throw Refusal.tooLarge }
        // PDFKit does not open a picture, so this decides by what the bytes are, not by the name.
        if PDFDocument(data: data) != nil {
            try self.init(name: named, data: data)
        } else {
            do { try self.init(photo: data, named: named) } catch Refusal.notPhoto { throw Refusal.notPDF }
        }
    }

    /// More pages than any scanned deed; past it a picture file is refused rather than held in memory.
    static let photoPageLimit = 100

    /// Each picture decoded at no more than `photoPixelLimit`, turned upright, flattened on white and
    /// packed as JPEG, which Core Graphics puts into the PDF as it is rather than as raw pixels. A TIFF
    /// scan of several pages keeps them all; any other file gives its main picture.
    nonisolated private static func paged(_ data: Data) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let count = CGImageSourceGetCount(source)
        let type = CGImageSourceGetType(source).flatMap { UTType($0 as String) }
        let pages = type?.conforms(to: .tiff) == true ? Array(0..<count) : [CGImageSourceGetPrimaryImageIndex(source)]
        guard count > 0, pages.count <= photoPageLimit else { return nil }
        let output = NSMutableData()
        var first = CGRect(x: 0, y: 0, width: 595, height: 842)
        guard let consumer = CGDataConsumer(data: output), let pdf = CGContext(consumer: consumer, mediaBox: &first, nil)
        else { return nil }
        for index in pages {
            let drawn = autoreleasepool { draw(source, at: index, into: pdf) }
            guard drawn else { return nil }
        }
        pdf.closePDF()
        return output as Data
    }

    nonisolated private static func draw(_ source: CGImageSource, at index: Int, into pdf: CGContext) -> Bool {
        let options = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                       kCGImageSourceCreateThumbnailWithTransform: true,
                       kCGImageSourceThumbnailMaxPixelSize: photoPixelLimit] as CFDictionary
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, index, options),
              let canvas = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                                     space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { return false }
        let size = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        canvas.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        canvas.fill(size)
        canvas.draw(image, in: size)
        let jpeg = NSMutableData()
        guard let flat = canvas.makeImage(),
              let destination = CGImageDestinationCreateWithData(jpeg, UTType.jpeg.identifier as CFString, 1, nil)
        else { return false }
        CGImageDestinationAddImage(destination, flat, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
        guard CGImageDestinationFinalize(destination), let provider = CGDataProvider(data: jpeg),
              let packed = CGImage(jpegDataProviderSource: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        else { return false }
        // The page takes the picture's shape, its longer side that of an A4 page in points.
        let scale = 842 / CGFloat(max(image.width, image.height))
        var page = CGRect(x: 0, y: 0, width: CGFloat(image.width) * scale, height: CGFloat(image.height) * scale)
        pdf.beginPDFPage([kCGPDFContextMediaBox: Data(bytes: &page, count: MemoryLayout<CGRect>.size)] as CFDictionary)
        pdf.draw(packed, in: page)
        pdf.endPDFPage()
        return true
    }

    /// The size is checked before reading, so a wrong pick of a huge file never loads into memory.
    /// Coordinated, because a file still in iCloud is only downloaded that way.
    nonisolated static func load(_ url: URL) -> Result<PickedPDF, any Error> {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        var coordination: NSError?
        var result: Result<PickedPDF, any Error> = .failure(Refusal.notPDF)
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordination) { readable in
            result = Result {
                let size = (try? readable.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
                guard size <= sizeLimit else { throw Refusal.tooLarge }
                return try PickedPDF(file: Data(contentsOf: readable), named: url.lastPathComponent)
            }
        }
        if let coordination { return .failure(coordination) }
        return result
    }
}

/// Saving what a person types to set a home up (Core's HomeSetup). Unlike the taps on a page, these
/// report why they were refused, so the form can say it.
extension PlanStore {
    /// Attached PDFs, beside the plan, so a backup carries them with it.
    var documentsDirectory: URL { BundledDocuments.documentsFolder(beside: mediaDirectory) }

    func applyHomeSetup(_ edit: (PlanData) throws -> PlanData) throws {
        let next = try edit(data)
        try PlanValidation.validate(next)
        data = next
    }

    /// Saves a document's row, storing `picked` as its copy first. The file comes off again when the
    /// row is refused, and a stored file no document names any more is deleted.
    func saveHomeDocument(_ document: HomeDocument, picked: PickedPDF?, today: String) throws {
        var document = document
        let replaced = data.homeStatus?.documents.first { $0.id == document.id }?.bundledFile
        var written: URL?
        if let picked {
            let folder = documentsDirectory
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let stored = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
            let named = data.homeStatus?.documents.compactMap(\.bundledFile) ?? []
            let name = HomeDocument.storedFileName(for: picked.name, taken: Set(stored + named))
            let url = folder.appendingPathComponent(name)
            try picked.data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            written = url
            document.bundledFile = name
        }
        do {
            try applyHomeSetup { try $0.savingDocument(document, today: today) }
        } catch {
            if let written { try? FileManager.default.removeItem(at: written) }
            throw error
        }
        removeStoredDocument(replaced)
    }

    func removeHomeDocument(id: String, today: String) throws {
        let file = data.homeStatus?.documents.first { $0.id == id }?.bundledFile
        try applyHomeSetup { try $0.removingDocument(id: id, today: today) }
        removeStoredDocument(file)
    }

    private func removeStoredDocument(_ name: String?) {
        guard let name, HomeDocument.isValidBundledFile(name),
              data.homeStatus?.documents.contains(where: { $0.bundledFile == name }) != true else { return }
        try? FileManager.default.removeItem(at: documentsDirectory.appendingPathComponent(name))
    }

    static func newHomeID(_ prefix: String) -> String { "\(prefix)-\(UUID().uuidString.prefix(8).lowercased())" }

    #if DEBUG
    private static var blankedHome = false

    /// A UI test of setting a home up starts from nothing: "-HubBlankHome" puts a new plan in place of
    /// the seed, once per launch. It acts only on a throwaway plan ("-HubPlanEphemeral"), so it can
    /// never empty a real one.
    func blankHomeForTesting() {
        let arguments = ProcessInfo.processInfo.arguments
        guard !Self.blankedHome, arguments.contains("-HubBlankHome"), arguments.contains("-HubPlanEphemeral") else { return }
        Self.blankedHome = true
        data = PlanData()
    }
    #endif
}

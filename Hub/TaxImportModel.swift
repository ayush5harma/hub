import Foundation
import Observation
import PDFKit
import HubCore

/// A picked file's name and bytes, or why they could not be taken in. Held in memory only.
struct TaxImportPicked: Sendable {
    let name: String
    let data: Result<Data, TaxImportPickError>
}

enum TaxImportPickError: Error, LocalizedError {
    case tooLarge
    case unreadable

    var errorDescription: String? {
        switch self {
        case .tooLarge: "This file is larger than 30 MB, too large to read."
        case .unreadable: "This file could not be opened. If it is in iCloud, download it first."
        }
    }
}

/// The phone's half of reading a file: its bytes from Files, and a PDF's text through PDFKit. Nothing here
/// writes to disk or logs, and a password is used for the one try it was typed for.
enum TaxImportReader {
    nonisolated static let largestFile = 30_000_000

    @concurrent nonisolated static func load(_ urls: [URL]) async -> [TaxImportPicked] {
        urls.map { url in
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            // Refused before reading, so a wrong pick of a large file never loads into memory.
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            let data: Result<Data, TaxImportPickError> = size > largestFile ? .failure(.tooLarge)
                : Result { try Data(contentsOf: url) }.mapError { _ in .unreadable }
            return TaxImportPicked(name: url.lastPathComponent, data: data)
        }
    }

    /// Off the main actor: a statement or an AIS takes long enough to freeze the screen on it.
    @concurrent nonisolated static func read(_ data: Data, password: String?, year: String) async -> TaxImportReading {
        switch TaxImportFileKind(data) {
        case .workbook: .workbook(data, password: password, year: year)
        case .pdf: pdf(data, password: password, year: year)
        }
    }

    private nonisolated static func pdf(_ data: Data, password: String?, year: String) -> TaxImportReading {
        guard let document = PDFDocument(data: data) else { return .refused("This PDF could not be opened.") }
        if document.isLocked {
            guard let password, !password.isEmpty else { return .locked }
            guard document.unlock(withPassword: password) else { return .wrongPassword }
        }
        // Stopping is the only failure: the screen was closed, and what is returned is thrown away.
        guard let pages = try? pageTexts(of: document) else { return .refused("Reading was stopped.") }
        return .pdf(pages: pages, year: year)
    }

    /// The one place a PDF's text is taken for the readers: each page's `PDFPage.string` as it is, one element a
    /// page in order, "" for a page without text. Nothing is joined, trimmed or re-flowed. Checks made of real
    /// files outside the app extract text exactly so; change it only together with them.
    nonisolated static func pageTexts(of document: PDFDocument) throws -> [String] {
        try (0..<document.pageCount).map { index in
            try Task.checkCancellation()
            return document.page(at: index)?.string ?? ""
        }
    }
}

/// The files of one "Update from files" screen: reads them one at a time and keeps the owner's choices.
/// Passwords are passed through, never kept.
@MainActor @Observable
final class TaxImportModel {
    typealias Read = @Sendable (Data, String?, String) async -> TaxImportReading

    private(set) var files = TaxImportFiles()
    var choices = TaxImportChoices()
    private var loading = 0
    @ObservationIgnored private var contents: [Int: Data] = [:]
    @ObservationIgnored private var tasks: [Task<Void, Never>] = []
    private let year: String
    private let read: Read

    init(year: String, read: @escaping Read = { await TaxImportReader.read($0, password: $1, year: $2) }) {
        self.year = year
        self.read = read
    }

    var isBusy: Bool { loading > 0 || files.isBusy }

    /// From the Files picker.
    func pick(_ urls: [URL]) {
        loading += 1
        tasks.append(Task {
            let picked = await TaxImportReader.load(urls)
            loading -= 1
            if !Task.isCancelled { add(picked) }
        })
    }

    func add(_ picked: [TaxImportPicked]) {
        for file in picked {
            switch file.data {
            case .failure(let error): files.addRefused(file.name, why: error.localizedDescription)
            case .success(let data):
                // The same file picked again adds nothing.
                guard !contents.values.contains(data) else { continue }
                let id = files.add(file.name, kind: TaxImportFileKind(data))
                contents[id] = data
                enqueue(id, password: nil)
            }
        }
    }

    func unlock(_ id: Int, password: String) {
        guard files.all.contains(where: { $0.id == id && $0.state == .locked }), !password.isEmpty else { return }
        files.start(id)
        enqueue(id, password: password)
    }

    /// Stops the reading; the screen is closing.
    func cancel() {
        tasks.forEach { $0.cancel() }
    }

    /// Returns when nothing is left to read; for tests.
    func settle() async {
        var waited = 0
        while waited < tasks.count {
            await tasks[waited].value
            waited += 1
        }
    }

    /// One read at a time, in the order asked.
    private func enqueue(_ id: Int, password: String?) {
        let previous = tasks.last
        tasks.append(Task {
            await previous?.value
            guard !Task.isCancelled, let data = contents[id] else { return }
            files.start(id)
            let reading = await read(data, password, year)
            if !Task.isCancelled { files.finish(id, reading) }
        })
    }
}

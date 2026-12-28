import SwiftUI
import PhotosUI
import UniformTypeIdentifiers
import HubCore

/// Adds, edits or deletes a document, with a copy of it if there is one: a PDF or picture picked in
/// Files, or a photo from Photos.
struct HomeDocumentForm: View {
    @Environment(PlanStore.self) private var store
    private let isNew: Bool
    @State private var document: HomeDocument
    @State private var picked: PickedPDF?
    @State private var picking = false
    @State private var photo: PhotosPickerItem?
    @State private var reading = false
    @State private var refusal: String?

    init(document: HomeDocument?) {
        isNew = document == nil
        _document = State(initialValue: document
                          ?? HomeDocument(id: PlanStore.newHomeID("doc"), title: "", location: "", status: .pending))
    }

    var body: some View {
        HomeSetupSheet(title: isNew ? "Add Document" : "Edit Document", id: "home.document.form", save: save) {
            HomeSetupField(reason: "What the paper is, for example Sale deed.") {
                HubTextField(title: "Title", text: $document.title, identifier: "home.document.form.title")
                Picker("Kind", selection: $document.kind) {
                    ForEach(HomeDocumentKind.allCases, id: \.self) { Text(Self.kindTitle($0)).tag($0) }
                }
                .accessibilityIdentifier("home.document.form.kind")
            }
            attachment
            HomeSetupField(reason: "Where the paper itself is, so you can find it.") {
                HubTextField(title: "Original kept", text: $document.location, identifier: "home.document.form.location")
            }
            HomeSetupField(reason: "What is written on it, to quote it to a bank or office.") {
                HubTextField(title: "Number", text: Binding(get: { document.reference ?? "" }, set: { document.reference = $0 }),
                             identifier: "home.document.form.reference")
                HubDateField("Dated", iso: Binding(get: { document.date ?? "" }, set: { document.date = $0.isEmpty ? nil : $0 }),
                             identifier: "home.document.form.date", clearable: true)
            }
            HomeSetupField(reason: "Document verified means you read it on the original. Pending means still to check.") {
                Picker("Checked", selection: $document.status) {
                    ForEach(statuses, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .accessibilityIdentifier("home.document.form.status")
                HubTextField(title: "Note", text: Binding(get: { document.note ?? "" }, set: { document.note = $0 }), axis: .vertical,
                             identifier: "home.document.form.note")
            }
            if !isNew {
                HomeSetupRemoveSection(title: "Delete document", message: "Hub's copy is deleted too. Your original is not touched.",
                                       identifier: "home.document.form.delete") {
                    try store.removeHomeDocument(id: document.id, today: HealthEngine.dateString(Date()))
                }
            }
        }
    }

    private var attachment: some View {
        Section {
            if let name = picked?.name ?? document.bundledFile {
                Label(name, systemImage: "doc.richtext.fill")
                    .accessibilityIdentifier("home.document.form.file")
            }
            Button(picked == nil && document.bundledFile == nil ? "Attach a file" : "Attach a different file") { attach() }
                .disabled(reading)
                .accessibilityIdentifier("home.document.form.attach")
                .fileImporter(isPresented: $picking, allowedContentTypes: [.pdf, .image]) { result in
                    switch result {
                    case .success(let url): read(url)
                    case .failure(let error): refusal = error.localizedDescription
                    }
                }
            photoButton
        } footer: {
            Text(refusal ?? (reading ? "Reading the file"
                             : "A PDF or a picture of the paper. Hub keeps its own copy, so it opens here and is in your backup."))
        }
    }

    @ViewBuilder private var photoButton: some View {
        #if DEBUG
        // A UI test cannot drive the photo picker either.
        if let encoded = ProcessInfo.processInfo.environment["HubTestPickedImageBase64"], let bytes = Data(base64Encoded: encoded) {
            Button("Choose a photo") { take(Result { try PickedPDF(photo: bytes, named: "") }, names: false) }
                .accessibilityIdentifier("home.document.form.photo")
        } else {
            libraryButton
        }
        #else
        libraryButton
        #endif
    }

    /// The system picker hands over only what is chosen, so Hub asks for no access to Photos.
    private var libraryButton: some View {
        PhotosPicker("Choose a photo", selection: $photo, matching: .images)
            .disabled(reading)
            .accessibilityIdentifier("home.document.form.photo")
            .onChange(of: photo) { _, chosen in
                guard let chosen else { return }
                refusal = nil
                reading = true
                Task {
                    var loaded: Result<PickedPDF, any Error> = .failure(PickedPDF.Refusal.notPhoto)
                    if let bytes = try? await chosen.loadTransferable(type: Data.self) {
                        loaded = await Task.detached(priority: .userInitiated) {
                            Result { try PickedPDF(photo: bytes, named: "") }
                        }.value
                    }
                    reading = false
                    // Cleared so the same photo can be picked again after a refusal.
                    photo = nil
                    take(loaded, names: false)
                }
            }
    }

    /// The statuses a person picks from, plus the one an imported document already has.
    private var statuses: [EvidenceStatus] {
        let offered: [EvidenceStatus] = [.pending, .reported, .documentVerified]
        return offered.contains(document.status) ? offered : offered + [document.status]
    }

    static func kindTitle(_ kind: HomeDocumentKind) -> String {
        kind == .report ? "Report" : kind.rawValue.prefix(1).uppercased() + kind.rawValue.dropFirst()
    }

    private func attach() {
        refusal = nil
        #if DEBUG
        // A UI test cannot drive the file picker, so it hands the PDF over in the launch environment.
        if let encoded = ProcessInfo.processInfo.environment["HubTestPickedPDFBase64"], let bytes = Data(base64Encoded: encoded) {
            take(Result { try PickedPDF(name: "Picked sample.pdf", data: bytes) })
            return
        }
        #endif
        picking = true
    }

    private func read(_ url: URL) {
        reading = true
        Task {
            let loaded = await Task.detached(priority: .userInitiated) { PickedPDF.load(url) }.value
            reading = false
            take(loaded)
        }
    }

    /// `names` is false for a photo from the library, whose file name says nothing about the paper.
    private func take(_ loaded: Result<PickedPDF, any Error>, names: Bool = true) {
        switch loaded {
        case .success(let file):
            picked = file
            refusal = nil
            if names, document.title.isEmpty { document.title = String(file.name.dropLast(file.name.lowercased().hasSuffix(".pdf") ? 4 : 0)) }
        case .failure(let error):
            refusal = error.localizedDescription
        }
    }

    private func save() throws {
        // A photo still coming from iCloud takes seconds; saving then would keep the paper without it.
        if reading { throw StillReading() }
        try store.saveHomeDocument(document, picked: picked, today: HealthEngine.dateString(Date()))
    }

    private struct StillReading: LocalizedError {
        var errorDescription: String? { "The file is still being read. Save again in a moment." }
    }
}

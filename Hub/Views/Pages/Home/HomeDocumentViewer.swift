import AVKit
import PDFKit
import SwiftUI
import HubCore

/// Finds the copy of a home document kept with the app (HomeDocument.bundledFile). A PDF is looked
/// up first among the ones attached on the phone, then in the app bundle, where the owner's personal
/// build has them (scripts/generate_project.py --personal, PersonalDocuments/). A video is found the
/// way the walkthrough is (HouseMedia). A document with neither is listed as not in Hub.
@MainActor enum BundledDocuments {
    static func url(for name: String?, mediaFolder: URL) -> URL? {
        guard let name, HomeDocument.isValidBundledFile(name) else { return nil }
        if HouseWalkthrough.isValidFile(name) { return HouseMedia.url(for: name, mediaFolder: mediaFolder) }
        let attached = documentsFolder(beside: mediaFolder).appendingPathComponent(name)
        if FileManager.default.fileExists(atPath: attached.path) { return attached }
        return bundled(name)
    }

    /// A file this build keeps inside the app, which a backup has to take along.
    static func bundled(_ name: String) -> URL? {
        if let url = Bundle.main.url(forResource: name, withExtension: nil) { return url }
        #if DEBUG
        if let url = testDocument, url.lastPathComponent == name { return url }
        #endif
        return nil
    }

    /// Where attached PDFs are kept: beside the media folder, in the plan's own directory.
    static func documentsFolder(beside mediaFolder: URL) -> URL {
        mediaFolder.deletingLastPathComponent().appendingPathComponent("Documents", isDirectory: true)
    }

    static func isVideo(_ url: URL) -> Bool { HouseWalkthrough.isValidFile(url.lastPathComponent) }

    static func symbol(for url: URL) -> String { isVideo(url) ? "play.rectangle.fill" : "doc.richtext.fill" }

    /// Loan papers that open in Hub, for the "Bank paperwork" link.
    static func bankPaperwork(in documents: [HomeDocument], mediaFolder: URL) -> [HomeDocument] {
        documents.filter { $0.kind == .loan && url(for: $0.bundledFile, mediaFolder: mediaFolder) != nil }
    }

    #if DEBUG
    /// A UI test cannot add a file to the app bundle, so it renders a fictional PDF itself and
    /// hands it over in the launch environment (HubTestDocumentName + HubTestDocumentBase64); the
    /// app writes it to its temporary directory once. DEBUG builds only.
    private static let testDocument: URL? = {
        let environment = ProcessInfo.processInfo.environment
        guard let name = environment["HubTestDocumentName"], HomeDocument.isValidBundledFile(name),
              let encoded = environment["HubTestDocumentBase64"], let bytes = Data(base64Encoded: encoded) else { return nil }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("hub-test-documents", isDirectory: true)
        let url = folder.appendingPathComponent(name)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try bytes.write(to: url, options: .atomic)
            return url
        } catch {
            return nil
        }
    }()
    #endif
}

/// A document kept with the app, read or played in Hub. A PDF has a Share button: the owner sends
/// these to the bank.
struct HomeDocumentViewer: View {
    let title: String
    let url: URL

    var body: some View {
        if BundledDocuments.isVideo(url) {
            HomeDocumentVideo(title: title, url: url)
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("home.documentViewer")
        } else {
            PDFDocumentView(url: url)
                .ignoresSafeArea(edges: .bottom)
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        ShareLink(item: url) { Label("Share", systemImage: "square.and.arrow.up") }
                            .accessibilityIdentifier("home.documentViewer.share")
                    }
                }
                .accessibilityIdentifier("home.documentViewer")
        }
    }
}

/// Plays as soon as it opens and pauses on leaving. The walkthrough's playback object is used so the
/// audio session is set the same way: a silent-switch phone would otherwise play with no sound.
private struct HomeDocumentVideo: View {
    let title: String
    let url: URL
    @State private var playback = WalkthroughPlayback()

    var body: some View {
        VideoPlayer(player: playback.player)
            .accessibilityLabel("\(title), video")
            .accessibilityIdentifier("home.documentViewer.video")
            .onAppear { playback.load(url, startAt: 0) }
            .onDisappear { playback.stop() }
    }
}

private struct PDFDocumentView: UIViewRepresentable {
    let url: URL

    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        view.backgroundColor = .secondarySystemBackground
        view.document = PDFDocument(url: url)
        view.accessibilityIdentifier = "home.documentViewer.pdf"
        return view
    }

    func updateUIView(_ view: PDFView, context: Context) {
        if view.document?.documentURL != url { view.document = PDFDocument(url: url) }
    }
}

/// Bank paperwork: every loan paper that opens in Hub, when there is more than one.
struct HomeBankPaperworkPage: View {
    @Environment(PlanStore.self) private var store
    let documents: [HomeDocument]

    var body: some View {
        HubCategoryPage("Bank paperwork", area: .home, level: .inner) {
            HubPageSection("Loan papers") {
                HubRowGroup {
                    ForEach(documents) { document in
                        if let url = BundledDocuments.url(for: document.bundledFile, mediaFolder: store.mediaDirectory) {
                            HubListRow(document.title,
                                       subtitle: [document.reference, document.date.map(HubFormat.date)].compactMap { $0 }.joined(separator: " · "),
                                       symbol: BundledDocuments.symbol(for: url), area: .home, hint: "Opens the document in Hub",
                                       identifier: "home.bankPaperwork.\(document.id)",
                                       tap: .push { HomeDocumentViewer(title: document.title, url: url) })
                        }
                    }
                }
            }
        }
        .accessibilityIdentifier("home.bankPaperwork")
    }
}

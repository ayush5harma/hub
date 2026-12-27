import AVFoundation
import PhotosUI
import SwiftUI
import HubCore

/// A video chosen in the Photos picker, copied out of the picker's sandbox so it outlives the call.
struct PickedMovie: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { movie in
            SentTransferredFile(movie.url)
        } importing: { received in
            let ext = received.file.pathExtension.isEmpty ? "mov" : received.file.pathExtension
            let copy = FileManager.default.temporaryDirectory.appendingPathComponent("picked-\(UUID().uuidString).\(ext)")
            try FileManager.default.copyItem(at: received.file, to: copy)
            return PickedMovie(url: copy)
        }
    }
}

extension PlanStore {
    /// Makes `source` the walkthrough video: copies it into the Media folder under a fresh name, points the
    /// plan at it (creating a walkthrough with no rooms if there is none) and deletes the file the plan named
    /// before when Hub imported it. Rooms and notes stay. Throws, changing nothing, with no move-in list.
    func replaceWalkthroughVideo(from source: URL, recordedOn: String) throws {
        guard let current = data.moveIn else { throw StoreError.message("There is no move-in list to add a video to.") }
        let name = try HouseMedia.importVideo(from: source, into: mediaDirectory)
        let previous = current.walkthrough?.file
        data.moveIn = current.replacingWalkthroughFile(name, recordedOn: recordedOn)
        if let previous, previous != name { HouseMedia.removeImported(previous, from: mediaDirectory) }
    }
}

/// Imports the video the owner picked and says what went wrong, for the pages that offer the picker.
@MainActor @Observable
final class WalkthroughImporter {
    private(set) var importing = false
    var message: String?

    func importVideo(_ item: PhotosPickerItem, store: PlanStore) async {
        importing = true
        message = nil
        defer { importing = false }
        do {
            guard let movie = try await item.loadTransferable(type: PickedMovie.self) else {
                message = "That video could not be read."
                return
            }
            defer { try? FileManager.default.removeItem(at: movie.url) }
            let day = await Self.recordedDay(movie.url) ?? HealthEngine.dateString(Date())
            try store.replaceWalkthroughVideo(from: movie.url, recordedOn: day)
        } catch {
            message = "The video could not be added: \(error.localizedDescription)"
        }
    }

    /// The day the video was recorded, from its own metadata; nil when it carries none.
    private static func recordedDay(_ url: URL) async -> String? {
        let asset = AVURLAsset(url: url)
        guard let item = try? await asset.load(.creationDate), let date = try? await item.load(.dateValue) else { return nil }
        return HealthEngine.dateString(date)
    }
}

/// The Photos picker for a walkthrough video (videos only), shown when `isPresented` is set. A menu
/// action or a row sets it: a picker inside a Menu does not present reliably.
private struct WalkthroughPickerModifier: ViewModifier {
    @Binding var isPresented: Bool
    let importer: WalkthroughImporter
    @Environment(PlanStore.self) private var store
    @State private var picked: PhotosPickerItem?

    func body(content: Content) -> some View {
        content
            .photosPicker(isPresented: $isPresented, selection: $picked, matching: .videos)
            .onChange(of: picked) { _, item in
                guard let item else { return }
                picked = nil
                Task { await importer.importVideo(item, store: store) }
            }
    }
}

extension View {
    func walkthroughVideoPicker(isPresented: Binding<Bool>, importer: WalkthroughImporter) -> some View {
        modifier(WalkthroughPickerModifier(isPresented: isPresented, importer: importer))
    }
}

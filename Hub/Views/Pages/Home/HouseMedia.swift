import Foundation
import HubCore

/// Finds the house walkthrough video by the plain name the plan holds: first in the app's own
/// storage (Application Support/Hub/Media, where a video picked on the phone lands), then
/// in the app bundle (the owner's personal build, or the fictional demo clip). Like
/// BundledDocuments, a name that is not one plain video file name finds nothing.
enum HouseMedia {
    /// Imported files start with this, so replacing the video only ever deletes a file Hub made:
    /// a video the owner put in the folder by hand under its own name is left alone.
    static let importedPrefix = "walkthrough-"

    static func folder(in storeDirectory: URL) -> URL {
        storeDirectory.appendingPathComponent("Media", isDirectory: true)
    }

    static func url(for name: String?, mediaFolder: URL, bundle: Bundle = .main) -> URL? {
        guard let name, HouseWalkthrough.isValidFile(name) else { return nil }
        let own = mediaFolder.appendingPathComponent(name)
        if FileManager.default.fileExists(atPath: own.path) { return own }
        return bundle.url(forResource: name, withExtension: nil)
    }

    /// The site plan picture, under the one name a profile or a personal build gives it.
    static func sitePlan(mediaFolder: URL, bundle: Bundle = .main) -> URL? {
        let own = mediaFolder.appendingPathComponent("PropertyPlan.jpg")
        if FileManager.default.fileExists(atPath: own.path) { return own }
        return bundle.url(forResource: "PropertyPlan", withExtension: "jpg")
    }

    /// Copies `source` into `folder` under a fresh plain name and returns the name. The extension
    /// is kept when it is a video one, else .mov (what the Photos library hands over).
    static func importVideo(from source: URL, into folder: URL) throws -> String {
        let ext = source.pathExtension.lowercased()
        let name = importedPrefix + UUID().uuidString.prefix(8).lowercased() + "." + (HouseWalkthrough.videoExtensions.contains(ext) ? ext : "mov")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let destination = folder.appendingPathComponent(name)
        try FileManager.default.copyItem(at: source, to: destination)
        try? FileManager.default.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: destination.path)
        return name
    }

    /// Deletes an imported video; a bundled file, or one the owner placed by hand, is never touched.
    static func removeImported(_ name: String, from folder: URL) {
        guard name.hasPrefix(importedPrefix), HouseWalkthrough.isValidFile(name) else { return }
        try? FileManager.default.removeItem(at: folder.appendingPathComponent(name))
    }
}

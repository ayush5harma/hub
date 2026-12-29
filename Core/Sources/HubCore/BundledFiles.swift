import Foundation

/// What a build made from a profile keeps inside the app rather than on the phone: papers, videos, the site
/// plan, the cards seed and the name the résumé is shared under. A backup made there takes them along, into
/// the places every build looks first, so a build without them (the published one) finds everything and
/// nothing depends on the old app. The plan needs no rewrite: it holds plain file names.
public enum BundledFiles {
    public static let sitePlan = "PropertyPlan.jpg"
    static let cards = "CardsPersonal.json"
    static let resumeName = "PersonalResumeName.txt"
    static let resumeFacts = "PersonalResumeFacts.json"

    /// After a restore into a build that keeps the same file inside itself, the copy the backup brought is
    /// removed: left there it would outrank the app's for good, and a rebuild with a corrected paper would
    /// keep showing the old one. A file that differs is the person's own and stays.
    static func removeCopies(in directory: URL, bundled: (String) -> URL?) {
        let files = FileManager.default
        for folder in ["Documents", "Media"] {
            let found = (try? files.contentsOfDirectory(at: directory.appendingPathComponent(folder, isDirectory: true),
                                                        includingPropertiesForKeys: nil)) ?? []
            for file in found {
                guard let source = bundled(file.lastPathComponent),
                      files.contentsEqual(atPath: file.path, andPath: source.path) else { continue }
                try? files.removeItem(at: file)
            }
        }
    }

    /// Adds to `directory`, a copy of the data folder, what `bundled` finds inside the app and the folder
    /// lacks. A file already there is the person's newer one and stays.
    public static func add(to directory: URL, bundled: (String) -> URL?) throws {
        let files = FileManager.default
        func exists(_ path: String) -> Bool { files.fileExists(atPath: directory.appendingPathComponent(path).path) }
        func place(_ path: String) throws -> URL {
            let url = directory.appendingPathComponent(path)
            try files.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            return url
        }
        func take(_ name: String, as path: String) throws {
            guard !exists(path), let source = bundled(name) else { return }
            try files.copyItem(at: source, to: try place(path))
        }

        let plan = (try? Data(contentsOf: directory.appendingPathComponent("plan.json")))
            .flatMap { try? PlanData.read($0).plan }
        for name in plan.map(ProfileExport.namedFiles) ?? [] {
            try take(name, as: (HouseWalkthrough.isValidFile(name) ? "Media/" : "Documents/") + name)
        }
        try take(sitePlan, as: "Media/" + sitePlan)
        try take(resumeFacts, as: "Resume/facts.json")

        // The app writes the seed's cards on its first launch; this covers one that never did.
        if !exists("cards.json"), let source = bundled(cards),
           let seed = try? JSONDecoder().decode(CardsSeed.self, from: Data(contentsOf: source)) {
            try JSONEncoder().encode(CardsWorkspace().seeded(with: seed)).write(to: try place("cards.json"), options: .atomic)
        }

        // The built-in name is used when a copy is shared and was never written down, so it goes on the copies
        // that carry no name of their own. A name.txt would rename the others too.
        let index = directory.appendingPathComponent("Resume").appendingPathComponent("index.json")
        if !exists("Resume/name.txt"), let name = bundled(resumeName).flatMap(ResumeFileName.firstLine),
           let data = try? Data(contentsOf: index),
           var library = try? JSONDecoder().decode(ResumeLibrary.self, from: data) {
            let before = library
            library.name(unnamedCopies: name)
            if library != before { try JSONEncoder().encode(library).write(to: index, options: .atomic) }
        }
    }
}

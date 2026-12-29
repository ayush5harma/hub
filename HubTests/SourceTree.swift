import Foundation
import XCTest

/// The way to a fixture that only the repository holds. `#filePath` names a path on the Mac's disk, which a
/// simulator shares and an iPad or iPhone does not (29 Dec 2026, iPad Pro 11-inch: those reads failed there).
enum SourceTree {
    /// The file or folder at `path`, from the repository's root. Skips only where the repository itself is out
    /// of sight: where it can be seen, a fixture that was moved or deleted still fails the test.
    static func url(_ path: String) throws -> URL {
        guard FileManager.default.fileExists(atPath: #filePath) else {
            throw XCTSkip("reads \(path) from the source tree, which a device cannot see")
        }
        return URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent(path).standardizedFileURL
    }
}

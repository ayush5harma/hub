import Foundation
import XCTest

/// Screen tests that hand the app a fixture by its path on the Mac's disk (`#filePath`). A simulator shares
/// that disk; an iPad or iPhone does not, so there the test skips and says why (29 Dec 2026, iPad Pro
/// 11-inch: FirstRunFlowTests.testImportingAProfileEndsOnToday failed for this reason alone).
enum UISourceTree {
    static func require(_ what: String) throws {
        try XCTSkipUnless(FileManager.default.fileExists(atPath: #filePath),
                          "hands the app \(what) from the source tree, which a device cannot see")
    }
}

import Foundation
import XCTest
@testable import HubCore

/// A home document may name a masked copy shipped inside the personal build. The name is looked
/// up in the app bundle, so it must be one plain PDF file name, never a path.
final class BundledDocumentTests: XCTestCase {
    func testDocumentsSavedBeforeBundledFilesDecodeWithoutIt() throws {
        let old = #"{"id":"d","title":"Example deed","kind":"deed","location":"Example folder","status":"Scenario"}"#
        let decoded = try JSONDecoder().decode(HomeDocument.self, from: Data(old.utf8))
        XCTAssertNil(decoded.bundledFile)
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(decoded), as: UTF8.self).contains("bundledFile"))
    }

    func testAVideoNameIsABundledFileUnderTheSameRules() {
        for good in ["Example walkthrough.mp4", "Example walkthrough.mov", "Example walkthrough.m4v", "Example.MOV"] {
            XCTAssertTrue(HomeDocument.isValidBundledFile(good), good)
        }
        let long = String(repeating: "a", count: 117) + ".mp4"
        for bad in ["../walk.mp4", "folder/walk.mov", "folder\\walk.m4v", ".hidden.mp4", " walk.mp4", "walk.mp4 ", "walk.avi",
                    "walk.mp4.txt", "mp4", "site plan.jpg", long] {
            XCTAssertFalse(HomeDocument.isValidBundledFile(bad), bad)
        }
    }

    func testBundledFileMustBeAPlainPDFName() throws {
        XCTAssertTrue(HomeDocument.isValidBundledFile("Example sanction letter.pdf"))
        for bad in ["", "../plan.json", "folder/letter.pdf", ".hidden.pdf", "letter.json", " letter.pdf"] {
            XCTAssertFalse(HomeDocument.isValidBundledFile(bad), bad)
        }
        var plan = PlanData()
        plan.homeStatus = HomeStatus(asOf: "2026-11-01", documents: [
            HomeDocument(id: "s", title: "Example sanction", kind: .loan, location: "Example folder", status: .scenario,
                         bundledFile: "Example sanction.pdf"),
        ])
        XCTAssertNoThrow(try PlanValidation.validate(plan))
        plan.homeStatus?.documents[0].bundledFile = "../PersonalPlan.json"
        XCTAssertThrowsError(try PlanValidation.validate(plan))
    }
}

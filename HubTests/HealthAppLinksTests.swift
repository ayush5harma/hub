import XCTest
@testable import Hub

/// The Health tab's Open card: which apps get a button, and that every scheme it asks iOS about
/// is declared, since canOpenURL answers false for an undeclared scheme.
final class HealthAppLinksTests: XCTestCase {
    func testEveryQueriedSchemeIsDeclaredInInfoPlist() throws {
        let declared = try XCTUnwrap(Bundle.main.object(forInfoDictionaryKey: "LSApplicationQueriesSchemes") as? [String])
        let queried = HealthAppLink.all.flatMap { $0.candidates.compactMap(\.scheme) }
        XCTAssertEqual(Set(queried), Set(declared))
        XCTAssertEqual(HealthAppLink.all.map(\.id), ["Fitness", "Health", "Fitia", "Reminders"])
    }

    func testAnAppShowsWithItsFirstOpenableURLAndOthersAreHidden() {
        let openable: Set<String> = ["activitytoday", "x-apple-health", "x-apple-reminderkit"]
        let shown = HealthAppLink.available { openable.contains($0.scheme ?? "") }
        XCTAssertEqual(shown.map(\.link.id), ["Fitness", "Health", "Reminders"], "Fitia is hidden when its scheme cannot be opened")
        XCTAssertEqual(shown.first?.url.absoluteString, "activitytoday://", "falls back to the next Fitness scheme")
        XCTAssertTrue(HealthAppLink.available { _ in false }.isEmpty, "no app, no card")
    }
}

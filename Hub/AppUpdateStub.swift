#if DEBUG
import Foundation

/// Keeps test launches away from GitHub. "-HubUpdateFixture newer" answers from two invented releases
/// ("long" from one whose notes run to the limit);
/// "-HubUpdateOff", XCTest and every other "-Hub..." launch ask nothing at all. Either way the check's
/// settings go to a domain of their own, emptied at launch, so one run leaves nothing for the next.
enum AppUpdateStub {
    static let off = "-HubUpdateOff"
    static let fixture = "-HubUpdateFixture"
    private static let suite = "hub.update.stub"

    @MainActor static func apply(to source: inout AppUpdateModel.Source,
                                 arguments: [String] = ProcessInfo.processInfo.arguments,
                                 underTest: Bool = NSClassFromString("XCTestCase") != nil) {
        let name = arguments.firstIndex(of: fixture).flatMap { arguments.indices.contains($0 + 1) ? arguments[$0 + 1] : nil }
        guard underTest || name != nil || arguments.contains(where: { $0.hasPrefix("-Hub") }),
              let scratch = UserDefaults(suiteName: suite) else { return }
        scratch.removePersistentDomain(forName: suite)
        source.defaults = scratch
        if let name, !arguments.contains(off) {
            let answer = Data(releases(name).utf8)
            source.fetch = { _ in (answer, 200) }
            source.automaticAllowed = true
        } else {
            source.automaticAllowed = false
            source.fetch = { _ in throw URLError(.notConnectedToInternet) }
        }
    }

    /// Versions far ahead of any real one, so the fixture stays newer than the app under test.
    private static func releases(_ name: String) -> String {
        if name == "long" {
            // 2,500 list items, past the limit: about as many views as the notes can ever ask for.
            let body = String(repeating: "- A line\\n", count: 2_500)
            return """
            [{"tag_name": "v99.0", "draft": false, "prerelease": false, "assets": [{"name": "Hub-99.0.ipa"}], "body": "\(body)"}]
            """
        }
        guard name == "newer" else { return "[]" }
        return """
        [{"tag_name": "v99.0", "html_url": "https://github.com/ayush5harma/hub/releases/tag/v99.0", "draft": false,
          "prerelease": false, "published_at": "2026-12-20T10:00:00Z", "assets": [{"name": "Hub-99.0.ipa"}],
          "body": "## Sample changes\\n\\n- A **bold** sample item with `inline code` and [a sample link](https://example.com)\\n- A second sample item"},
         {"tag_name": "v98.1", "html_url": "https://github.com/ayush5harma/hub/releases/tag/v98.1", "draft": false,
          "prerelease": false, "published_at": "2026-12-10T10:00:00Z", "assets": [{"name": "Hub-98.1.ipa"}],
          "body": "An earlier sample release."}]
        """
    }
}
#endif

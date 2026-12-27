import Foundation
import XCTest
import HubCore
@testable import Hub

/// Opt-in: the real HTTP client against a real hub on this Mac. Skipped unless the runner gets
/// TEST_RUNNER_HUB_LOCAL_URL (http://127.0.0.1:<port>) and TEST_RUNNER_HUB_LOCAL_TOKEN (the hub's
/// BRIDGE_APP_TOKEN). With the hub's stub CLAUDE_BIN nothing reaches a model; with the real one the
/// synthetic statement goes to Claude, so use the stub unless that is intended.
@MainActor final class LocalHubE2ETests: XCTestCase {
    private func client() throws -> HubBridgeClient {
        let env = ProcessInfo.processInfo.environment
        guard let url = env["HUB_LOCAL_URL"], !url.isEmpty, let token = env["HUB_LOCAL_TOKEN"], !token.isEmpty else {
            throw XCTSkip("Set TEST_RUNNER_HUB_LOCAL_URL and TEST_RUNNER_HUB_LOCAL_TOKEN to run against a local hub")
        }
        return HubBridgeClient(baseURL: try HubBridgeConfig.validatedURL(url), token: token)
    }

    func testHealthAndAMaskedStatementJobThroughALocalHub() async throws {
        let client = try client()
        let health = try await client.health()
        XCTAssertTrue(health.ok)
        XCTAssertEqual(health.types?.contains("statement-extract"), true)

        let wrong = HubBridgeClient(baseURL: client.baseURL, token: "not-the-app-token")
        do { _ = try await wrong.health(); XCTFail("a wrong token must be refused") } catch {
            XCTAssertEqual(error as? HubBridgeError, .unauthorized)
        }

        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        let store = CardsStore(directory: url, seed: (try CardsSeed.bundledExample(), false))
        let model = CardImportModel()
        model.load(StatementFixture.pdfData(), store: store)
        model.password = StatementFixture.password
        model.unlock(store: store)
        XCTAssertEqual(model.cardId, "axis-airtel")
        model.send(store: store, bridge: client)
        for _ in 0..<1_200 where model.phase == .sending { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertEqual(model.phase, .review, model.error ?? "")
        XCTAssertFalse(model.rows.isEmpty)
        model.save(store: store)
        XCTAssertEqual(model.phase, .saved, model.error ?? "")
        XCTAssertEqual(store.workspace.statements.count, 1)
    }
}

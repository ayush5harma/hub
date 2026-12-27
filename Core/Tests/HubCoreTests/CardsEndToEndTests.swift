import Foundation
import XCTest
@testable import HubCore

/// Local only: replays saved statement extractions through the importer and the rewards engine.
/// Skipped unless CARDS_E2E_DIR is set, so it never runs in CI. Everything personal is read at run
/// time from outside the repository: $CARDS_E2E_DIR/out/*.json (the hub's StatementExtraction results;
/// files starting with "_" are run logs and are skipped) and $CARDS_E2E_DIR/../seed/CardsPersonal.json.
/// It prints statement ids, reconciliation results and per-cycle reward totals, never rows.
///
///     CARDS_E2E_DIR=<samples>/e2e swift test --package-path Core --filter CardsEndToEndTests
final class CardsEndToEndTests: XCTestCase {
    func testSavedExtractionsReconcileAndAxisCreditsLineUp() throws {
        guard let dir = ProcessInfo.processInfo.environment["CARDS_E2E_DIR"], !dir.isEmpty else {
            throw XCTSkip("CARDS_E2E_DIR is not set: local end-to-end run only")
        }
        let root = URL(fileURLWithPath: dir, isDirectory: true)
        let seedURL = root.deletingLastPathComponent().appendingPathComponent("seed/CardsPersonal.json")
        let seed = try JSONDecoder().decode(CardsSeed.self, from: Data(contentsOf: seedURL))
        let files = try FileManager.default.contentsOfDirectory(at: root.appendingPathComponent("out"), includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" && !$0.lastPathComponent.hasPrefix("_") }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        XCTAssertFalse(files.isEmpty, "no extractions in \(dir)/out")

        var ws = CardsWorkspace().seeded(with: seed)
        for url in files {
            let ex = try JSONDecoder().decode(StatementExtraction.self, from: Data(contentsOf: url))
            let result = try CardImporter.importStatement(ex, into: ws, importedAt: "e2e", model: nil)
            ws = result.workspace
            let s = result.statement
            print("e2e statement \(s.id): \(s.reconciliation.summary), rows \(result.added.count)")
            if s.kind == .monthly {
                XCTAssertEqual(s.reconciliation.status, .ok, "\(s.id) does not reconcile: \(s.reconciliation.summary)")
            }
        }
        XCTAssertNoThrow(try CardsValidation.validate(ws))

        let catalog = try CardRulesCatalog.bundled()
        let today = HealthEngine.dateString(Date())
        for profile in ws.profiles where profile.productKey == "axis-airtel" {
            let ruleSet = try XCTUnwrap(ws.ruleSet(for: profile.productKey, catalog: catalog))
            let cycles = RewardsEngine.cycleRewards(profile: profile, ruleSet: ruleSet, transactions: ws.transactions,
                                                    statements: ws.statements, today: today)
            for c in cycles {
                let rules = c.rules.map { "\($0.ruleId) \(RewardsEngine.format($0.capped))" }.joined(separator: ", ")
                print("e2e \(profile.id) cycle \(c.cycle.start)..\(c.cycle.end)\(c.cycle.statementId == nil ? " (profile)" : ""): "
                      + "expected on statement \(RewardsEngine.format(c.expectedOnStatement)), "
                      + "credited \(RewardsEngine.format(c.creditedOnStatement)), difference \(RewardsEngine.format(c.difference)), "
                      + "checkable \(c.checkable), shortfall \(c.isShortfall) [\(rules)]")
            }
        }
    }
}

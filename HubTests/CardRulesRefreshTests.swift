import Foundation
import XCTest
import HubCore
@testable import Hub

/// The rules refresh: which products go in the terms job, the field-by-field diff, and approve /
/// reject / undo through the store. Uses the bundled example cards and public catalog only.
@MainActor final class CardRulesRefreshTests: XCTestCase {
    private func store() throws -> CardsStore {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return CardsStore(directory: url, seed: (try CardsSeed.bundledExample(), false))
    }

    func testTermsJobHoldsOnlyHeldCreditProductsWithHTTPSSources() throws {
        let store = try store()
        let plan = CardRulesRefresh.termsInput(store.workspace, catalog: store.catalog)
        let input = try XCTUnwrap(plan.input)
        XCTAssertEqual(input.cards.map(\.cardKey), store.workspace.profiles.filter { $0.active && !$0.isDebit }.map(\.productKey),
                       "every held credit product now cites an official source")
        XCTAssertTrue(input.cards.allSatisfy { !$0.sources.isEmpty && $0.sources.count <= 5 && $0.sources.allSatisfy { $0.hasPrefix("https://") } })
        XCTAssertTrue(input.cards.allSatisfy { !$0.issuer.isEmpty && !$0.product.isEmpty && $0.current?.productKey == $0.cardKey })
        XCTAssertFalse(plan.skipped.contains("sbi-debit"), "debit cards are not checked at all")
        XCTAssertTrue(plan.skipped.isEmpty)

        var sourceless = try XCTUnwrap(store.catalog.ruleSet(for: "icici-coral"))
        sourceless.sources = []
        let catalog = CardRulesCatalog(ruleSets: store.catalog.ruleSets.map { $0.productKey == "icici-coral" ? sourceless : $0 })
        XCTAssertTrue(CardRulesRefresh.termsInput(store.workspace, catalog: catalog).skipped.contains("icici-coral"), "no source to check")
    }

    func testDiffMatchesRulesByIdAndNamesTheChangedField() throws {
        let store = try store()
        let current = try XCTUnwrap(store.workspace.ruleSet(for: "axis-airtel", catalog: store.catalog))
        XCTAssertTrue(CardRuleDiff.changes(from: current, to: current).isEmpty)
        var proposed = current
        proposed.earn.reverse()
        XCTAssertTrue(CardRuleDiff.changes(from: current, to: proposed).isEmpty, "order alone is not a change")
        let i = try XCTUnwrap(proposed.earn.firstIndex { $0.id == "partner-zomato-blinkit" })
        proposed.earn[i].caps[0].amountINR = 300
        proposed.creditLagDays = nil
        let changes = CardRuleDiff.changes(from: current, to: proposed)
        let cap = try XCTUnwrap(changes.first { $0.path == ["earn", "partner-zomato-blinkit", "caps", "1", "amount INR"] })
        XCTAssertEqual(cap.old, "200")
        XCTAssertEqual(cap.new, "300")
        XCTAssertEqual(cap.sourceUrl, proposed.earn[i].caps[0].sourceUrl ?? proposed.earn[i].sourceUrl)
        let lag = try XCTUnwrap(changes.first { $0.path == ["credit lag days"] })
        XCTAssertEqual(lag.old, "31")
        XCTAssertNil(lag.new, "a value the source no longer states shows as removed, never as 0")
        var unstacked = current
        let j = try XCTUnwrap(unstacked.earn.firstIndex { $0.id == "partner-zomato-blinkit" })
        unstacked.earn[j].stacks = false
        let stack = try XCTUnwrap(CardRuleDiff.changes(from: current, to: unstacked).first)
        XCTAssertEqual(stack.label, "earn › partner-zomato-blinkit › Stacks on top of base")
        XCTAssertEqual(stack.old, "yes")
        XCTAssertEqual(stack.new, "no")
        XCTAssertEqual(CardRuleDiff.words("amountINR"), "amount INR")
        XCTAssertEqual(CardRuleDiff.words("creditLagDays"), "credit lag days")
    }

    func testStubRefreshThenApproveRejectAndUndo() async throws {
        let store = try store()
        let refresh = CardRulesRefresh()
        refresh.refresh(store: store, bridge: HubBridgeStub(delay: .milliseconds(1)))
        for _ in 0..<300 where refresh.running { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertNil(refresh.error)
        XCTAssertNotNil(store.workspace.lastRulesRefresh)
        let axis = try XCTUnwrap(refresh.proposals.first { $0.cardKey == "axis-airtel" })
        let amazon = try XCTUnwrap(refresh.proposals.first { $0.cardKey == "amazon-icici" })
        XCTAssertEqual(amazon.status, .failed)
        XCTAssertFalse(refresh.problems(amazon).isEmpty, "a failed card cannot be approved")
        XCTAssertTrue(refresh.problems(axis).isEmpty)

        let bundled = try XCTUnwrap(store.catalog.ruleSet(for: "axis-airtel"))
        try refresh.approve(axis, store: store)
        XCTAssertEqual(store.workspace.ruleSet(for: "axis-airtel", catalog: store.catalog), axis.ruleSet)
        XCTAssertFalse(refresh.proposals.contains { $0.cardKey == "axis-airtel" })
        XCTAssertTrue(refresh.proposals.allSatisfy { $0.status == .failed }, "the stub reads only the Axis sources")
        for failed in refresh.proposals { refresh.reject(failed) }
        XCTAssertTrue(refresh.proposals.isEmpty)

        try refresh.undo("axis-airtel", store: store)
        XCTAssertEqual(store.workspace.ruleSet(for: "axis-airtel", catalog: store.catalog), bundled, "undo returns to the bundled rules")
        XCTAssertTrue(store.workspace.ruleOverrides.isEmpty)
    }

    func testAProposalForAnotherProductCannotBeApproved() throws {
        let store = try store()
        let other = try XCTUnwrap(store.catalog.ruleSet(for: "kiwi-neon"))
        let proposal = TermsCardResult(cardKey: "axis-airtel", status: .verified, ruleSet: other)
        let refresh = CardRulesRefresh()
        XCTAssertFalse(refresh.problems(proposal).isEmpty)
        try refresh.approve(proposal, store: store)
        XCTAssertTrue(store.workspace.ruleOverrides.isEmpty)
    }

    /// A rate written as a percent (25 for 25%) would multiply every reward 25 times.
    func testAProposalWithAFigureOutsideItsUnitCannotBeApproved() throws {
        let store = try store()
        var proposed = try XCTUnwrap(store.catalog.ruleSet(for: "axis-airtel"))
        let i = try XCTUnwrap(proposed.earn.firstIndex { $0.rate == 0.25 })
        proposed.earn[i].rate = 25
        let proposal = TermsCardResult(cardKey: "axis-airtel", status: .verified, ruleSet: proposed)
        let refresh = CardRulesRefresh()
        let problems = refresh.problems(proposal)
        XCTAssertTrue(problems.contains { $0.contains("above 1") }, "\(problems)")
        try refresh.approve(proposal, store: store)
        XCTAssertTrue(store.workspace.ruleOverrides.isEmpty)
    }
}

import Foundation
import XCTest
import HubCore
@testable import Hub

/// The held-money edits the page and its sheets make: each persists like any other edit, an edit that
/// would fail plan validation is refused rather than saved, and the example seed's entry never fills a saved
/// plan. Fictional figures throughout.
final class HeldMoneyStoreTests: XCTestCase {
    private func temporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private static let entry = HeldMoney(
        id: "held-1", person: "Example Person", accountLabel: "Example savings", principal: 100_000, heldFrom: "2026-03-01",
        taxRatePercent: 31.2,
        rateTables: [HeldMoneyRateTable(effectiveFrom: "2026-01-01", slabs: [HeldMoneySlab(upTo: 100_000, ratePercent: 3.65),
                                                                            HeldMoneySlab(upTo: nil, ratePercent: 7.3)])])
    private static let march = HeldMoneyStatement(importedOn: "2026-04-01", periodFrom: "2026-03-01", periodTo: "2026-03-31",
                                                  accountLast4: "0042", balances: [HeldMoneyBalance(date: "2026-03-01", balance: 300_000)],
                                                  interestCredits: [])

    @MainActor func testAnEntryItsPaymentAndItsStatementSurviveRestart() throws {
        let directory = try temporaryDirectory()
        let store = PlanStore(directory: directory)
        XCTAssertTrue(store.saveHeldMoney(Self.entry))
        XCTAssertTrue(store.recordHeldPayment(HeldMoneyPayment(id: "p1", date: "2026-03-05", amount: 1_000), entryID: "held-1"))
        XCTAssertTrue(try store.importHeldStatement(Self.march, entryID: "held-1"))

        let reloaded = try XCTUnwrap(PlanStore(directory: directory).financeWorkspace.heldMoney?.first)
        XCTAssertEqual(reloaded.payments.map(\.id), ["p1"])
        XCTAssertEqual(reloaded.statement, Self.march)
        XCTAssertEqual(reloaded.accountLast4, "0042", "taken from the statement")

        store.removeHeldPayment(id: "p1", entryID: "held-1")
        store.deleteHeldMoney(id: "held-1")
        XCTAssertNil(PlanStore(directory: directory).financeWorkspace.heldMoney)
    }

    @MainActor func testAnEditThatWouldFailValidationIsNotSaved() throws {
        let store = PlanStore(directory: try temporaryDirectory())
        store.saveHeldMoney(Self.entry)
        var broken = Self.entry
        broken.taxRatePercent = 120
        XCTAssertFalse(store.saveHeldMoney(broken))
        XCTAssertFalse(store.recordHeldPayment(HeldMoneyPayment(id: "p", date: "2026-03-05", amount: -5), entryID: "held-1"))
        XCTAssertFalse(store.recordHeldPayment(HeldMoneyPayment(id: "p", date: "2026-03-05", amount: 5), entryID: "unknown"))
        XCTAssertEqual(store.financeWorkspace.heldMoney, [Self.entry])
        var gap = Self.march
        gap.periodFrom = "2026-05-01"; gap.periodTo = "2026-05-31"; gap.balances = [HeldMoneyBalance(date: "2026-05-01", balance: 1)]
        XCTAssertTrue(try store.importHeldStatement(Self.march, entryID: "held-1"))
        XCTAssertThrowsError(try store.importHeldStatement(gap, entryID: "held-1"))
    }

    @MainActor func testTheFormSaysWhySaveIsOffAndPutsRatesInOrder() throws {
        var draft = HeldMoneyDraft(nil, today: "2026-03-01")
        XCTAssertEqual(draft.problem, "Enter the person's name.")
        draft.person = "Example Person"
        XCTAssertEqual(draft.problem, "Enter the amount held.")
        draft.principal = 50_000
        XCTAssertEqual(draft.problem, "Enter each slab's rate, from 0 to 100 percent.")
        draft.tables[0].slabs = [.init(upTo: nil, rate: 7.3), .init(upTo: 100_000, rate: 3.65)]
        draft.last4 = "12a4"
        XCTAssertEqual(draft.problem, "Enter the account's last four digits, or leave them empty.")
        draft.last4 = "0042"
        XCTAssertNil(draft.problem)
        let saved = try XCTUnwrap(draft.entry(id: "held-9", base: nil))
        XCTAssertEqual(saved.rateTables[0].slabs.map(\.upTo), [100_000, nil], "slabs saved in ascending order")
        XCTAssertNoThrow(try HeldMoneyEngine.validate([saved]))
        XCTAssertEqual(HeldMoneyDraft(saved, today: "2026-03-01").entry(id: "held-9", base: saved), saved, "round trip")

        draft.tables[0].slabs.append(.init(upTo: nil, rate: 1))
        XCTAssertEqual(draft.problem, "Leave exactly one slab's upper limit empty: it covers everything above the others.")
        XCTAssertEqual(HeldMoneyPaymentSheet.problem(date: "2026-02-28", amount: 10, heldFrom: "2026-03-01"),
                       "A payment cannot be before the money came in on 1 Mar 2026.")
        XCTAssertNil(HeldMoneyPaymentSheet.problem(date: "2026-03-02", amount: 10, heldFrom: "2026-03-01"))
    }

    /// The import reads and parses away from the main actor (review, Dec 2026: a large workbook inflated and
    /// parsed on it froze the page): `load` is nonisolated and runs here on a detached task.
    func testTheStatementIsReadOffTheMainActor() async throws {
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Core/Tests/HubCoreTests/Fixtures/ExampleSavingsStatement.xlsx")
        let loaded = await Task.detached {
            XCTAssertFalse(Thread.isMainThread)
            return HeldMoneyPage.load(fixture, heldFrom: "2026-05-15", importedOn: "2026-06-21")
        }.value
        let found = try loaded.get()
        XCTAssertEqual(found.kept.periodFrom, "2026-05-01")
        XCTAssertEqual(found.statement.transactionCount, 12)

        let missing = await Task.detached {
            HeldMoneyPage.load(fixture.deletingLastPathComponent().appendingPathComponent("none.xlsx"), heldFrom: "2026-05-15",
                               importedOn: "2026-06-21")
        }.value
        XCTAssertThrowsError(try missing.get())
    }

    @MainActor func testTheExampleSeedsHeldMoneyNeverFillsASavedPlan() {
        var seed = PlanData()
        seed.financeWorkspace = FinanceWorkspace().savingHeldMoney(Self.entry)
        XCTAssertNil(PlanStore.addingMissingHubModules(to: PlanData(), from: seed, seedIsPersonal: false).financeWorkspace?.heldMoney)
    }
}

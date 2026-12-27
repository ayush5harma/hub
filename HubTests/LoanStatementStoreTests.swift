import Foundation
import XCTest
import HubCore
@testable import Hub

/// Saving an uploaded loan statement: one write of everything or nothing, and the file read away from the
/// main actor. Fictional figures throughout.
final class LoanStatementStoreTests: XCTestCase {
    private static let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Core/Tests/HubCoreTests/Fixtures/ExampleLoanStatement.xlsx")

    private func temporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private static let loan = HomeLoanStatus(
        lender: "Example Bank A", scheme: "Fictional", sanctionedOn: "2026-09-22", sanctionedAmount: 7_500_000, annualRate: 8.4,
        rateBasis: "", tenureMonths: 240, moratoriumMonths: 12, emi: 71_480, firstEMIDate: "2027-10-11",
        draws: [HomeDraw(id: "draw-1", plannedDate: "2026-09-28", amount: 4_000_000, status: .drawn, drawnOn: "2026-09-29"),
                HomeDraw(id: "draw-2", plannedDate: "2026-11-05", amount: 700_000, status: .unconfirmed)])

    @MainActor private func store(_ directory: URL) -> PlanStore {
        let store = PlanStore(directory: directory)
        store.data.homeStatus = HomeStatus(asOf: "2026-10-31", loan: Self.loan)
        return store
    }

    @MainActor func testEverythingOnTheStatementIsSavedAtOnceAndSurvivesRestart() throws {
        let directory = try temporaryDirectory()
        let store = store(directory)
        let statement = try LoanStatementParser.parse(Data(contentsOf: Self.fixture))
        try store.importLoanStatement(statement)

        let loan = try XCTUnwrap(PlanStore(directory: directory).data.homeStatus?.loan)
        XCTAssertEqual(loan.account?.outstanding, 4_708_949.49)
        XCTAssertEqual(loan.account?.accountLast4, "7890")
        XCTAssertEqual(loan.account?.interest.count, 3)
        XCTAssertEqual(loan.account?.payments?.count, 2)
        XCTAssertEqual(loan.draws.map(\.status), [.drawn, .drawn])

        let split = HomeLoanAccountSplit(account: try XCTUnwrap(loan.account), draws: loan.draws)
        XCTAssertEqual(split.prepaid, 21_463.01)
        XCTAssertEqual(split.unpaidAtStatement, 30_412.50)
        XCTAssertTrue(split.addsUp, "\(split)")
        XCTAssertEqual(HomeLoanAccountSection.words(split),
                       "₹47,00,000 released − ₹21,463.01 prepaid + ₹30,412.50 interest added and not yet paid on that date")

        let before = store.data.homeStatus
        try store.importLoanStatement(statement)
        XCTAssertEqual(store.data.homeStatus, before, "the same statement again changes nothing")
    }

    /// The whole plan is checked before the write: here the plan itself is already invalid, so the good
    /// statement is not saved in part.
    @MainActor func testAFailedSaveChangesNothing() throws {
        let store = store(try temporaryDirectory())
        store.data.homeStatus?.asOf = "not a day"
        let before = store.data.homeStatus
        let statement = try LoanStatementParser.parse(Data(contentsOf: Self.fixture))
        XCTAssertThrowsError(try store.importLoanStatement(statement))
        XCTAssertEqual(store.data.homeStatus, before)
    }

    @MainActor func testAnotherAccountAnOlderStatementAndAPlanWithoutALoanAreRefused() throws {
        let store = store(try temporaryDirectory())
        let statement = try LoanStatementParser.parse(Data(contentsOf: Self.fixture))
        store.data.homeStatus?.loan?.account = HomeLoanAccount(asOf: "2026-10-31", outstanding: 1, accountLast4: "1111")
        var before = store.data.homeStatus
        XCTAssertThrowsError(try store.importLoanStatement(statement)) {
            XCTAssertEqual($0 as? LoanStatementError, .otherAccount(expected: "1111", found: "7890"))
        }
        XCTAssertEqual(store.data.homeStatus, before)

        store.data.homeStatus?.loan?.account = HomeLoanAccount(asOf: "2026-12-15", outstanding: 1)
        before = store.data.homeStatus
        XCTAssertThrowsError(try store.importLoanStatement(statement)) {
            XCTAssertEqual($0 as? LoanStatementError, .olderThanHub)
        }
        XCTAssertEqual(store.data.homeStatus, before)

        store.data.homeStatus?.loan = nil
        XCTAssertThrowsError(try store.importLoanStatement(statement))
    }

    func testTheStatementIsReadOffTheMainActor() async throws {
        let fixture = Self.fixture
        let loaded = await Task.detached {
            XCTAssertFalse(Thread.isMainThread)
            return HomeLoanStatementUpload.load(fixture)
        }.value
        XCTAssertEqual(try loaded.get().accountLast4, "7890")
        let missing = await Task.detached {
            HomeLoanStatementUpload.load(fixture.deletingLastPathComponent().appendingPathComponent("none.xlsx"))
        }.value
        XCTAssertThrowsError(try missing.get())
    }

    @MainActor func testAMonthsRowSaysWhatIsPaidOfIt() {
        let entry = HomeLoanInterestEntry(id: "a", appliedOn: "2026-10-31", amount: 1_000)
        XCTAssertEqual(HomeLoanAccountSection.paidState(entry, covered: 0), "Not paid yet")
        XCTAssertEqual(HomeLoanAccountSection.paidState(entry, covered: 400), "Not paid yet · ₹400 of it paid")
        XCTAssertEqual(HomeLoanAccountSection.paidState(entry, covered: 1_000), "Covered by a payment on the statement")
    }
}

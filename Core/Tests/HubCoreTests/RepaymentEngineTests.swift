import XCTest
@testable import HubCore

final class RepaymentInputsTests: XCTestCase {
    func testWorkspaceRoundTripKeepsMissingValuesUnknown() throws {
        var workspace = FinanceWorkspace()
        workspace.cards = [FinanceCard(id: "synthetic", name: "Example card")]
        let restored = try JSONDecoder().decode(FinanceWorkspace.self, from: JSONEncoder().encode(workspace))
        XCTAssertEqual(workspace, restored)
        XCTAssertNil(restored.bankCash)
        XCTAssertNil(restored.cardDues)
        XCTAssertNil(restored.repayment.baselineNetIncome)
        XCTAssertNil(restored.cards[0].outstanding)
    }
}

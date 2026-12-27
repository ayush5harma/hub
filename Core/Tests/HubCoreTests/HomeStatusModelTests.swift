import Foundation
import Testing
@testable import HubCore

@Suite("Home status model and validation")
struct HomeStatusModelTests {
    private func plan(_ status: HomeStatus?) -> PlanData {
        var plan = PlanData()
        plan.homeStatus = status
        return plan
    }

    @Test("a plan saved before homeStatus existed decodes to nil and encodes without the key")
    func olderPlanStaysReadable() throws {
        let bytes = try JSONEncoder().encode(PlanData())
        let object = try #require(try JSONSerialization.jsonObject(with: bytes) as? [String: Any])
        #expect(object["homeStatus"] == nil)
        #expect(try JSONDecoder().decode(PlanData.self, from: bytes).homeStatus == nil)
    }

    @Test("homeStatus round-trips and enums keep their stored words")
    func roundTrip() throws {
        let original = plan(HomeStatusFixtures.status())
        let bytes = try JSONEncoder().encode(original)
        #expect(try JSONDecoder().decode(PlanData.self, from: bytes).homeStatus == original.homeStatus)
        let text = String(decoding: bytes, as: UTF8.self)
        #expect(text.contains("\"In progress\""))
        #expect(text.contains("\"unconfirmed\""))
        #expect(text.contains("\"inProgress\""))
    }

    @Test("a complete status validates")
    func validStatusPasses() throws {
        try PlanValidation.validate(plan(HomeStatusFixtures.status()))
        try PlanValidation.validate(plan(HomeStatus(asOf: "2026-03-10")))
    }

    private func rejects(_ edit: (inout HomeStatus) -> Void, _ field: String) {
        var status = HomeStatusFixtures.status()
        edit(&status)
        #expect(throws: FinanceError.invalidInput(field)) { try PlanValidation.validate(plan(status)) }
    }

    @Test("ids must be unique within each list and not blank")
    func idsAreUniquePerList() {
        rejects({ $0.phases[1].id = $0.phases[0].id }, "homeStatus.phase.id")
        rejects({ $0.ownership.append($0.ownership[0]) }, "homeStatus.ownership.id")
        rejects({ $0.documents.append($0.documents[0]) }, "homeStatus.document.id")
        rejects({ $0.questions[1].id = "  " }, "homeStatus.question.id")
        rejects({ $0.loan?.draws[1].id = "d1" }, "homeStatus.draw.id")
        rejects({ $0.construction?.stages[1].id = "s1" }, "homeStatus.stage.id")
    }

    @Test("the same id in two different lists is fine")
    func idsMayRepeatAcrossLists() throws {
        var status = HomeStatusFixtures.status()
        status.phases[0].id = "shared"
        status.documents[0].id = "shared"
        try PlanValidation.validate(plan(status))
    }

    @Test("dates are real YYYY-MM-DD or absent")
    func datesAreChecked() {
        rejects({ $0.asOf = "16-11-2026" }, "homeStatus.asOf")
        rejects({ $0.phases[0].date = "2026-02-30" }, "homeStatus.phase.date")
        rejects({ $0.phases[0].date = "" }, "homeStatus.phase.date")
        rejects({ $0.documents[0].date = "soon" }, "homeStatus.document.date")
        rejects({ $0.questions[0].dueDate = "2026-3-20" }, "homeStatus.question.dueDate")
        rejects({ $0.loan?.sanctionedOn = "" }, "homeStatus.loan.sanctionedOn")
        rejects({ $0.loan?.firstEMIDate = "Nov 2027" }, "homeStatus.loan.firstEMIDate")
        rejects({ $0.loan?.sanctionValidUntil = "x" }, "homeStatus.loan.sanctionValidUntil")
        rejects({ $0.loan?.draws[0].plannedDate = "x" }, "homeStatus.draw.plannedDate")
        rejects({ $0.loan?.draws[0].drawnOn = "" }, "homeStatus.draw.drawnOn")
        rejects({ $0.construction?.agreementDate = "x" }, "homeStatus.construction.agreementDate")
        rejects({ $0.construction?.targetDate = "x" }, "homeStatus.construction.targetDate")
        rejects({ $0.construction?.lastProgressDate = "x" }, "homeStatus.construction.lastProgressDate")
    }

    @Test("amounts, rates and counts cannot be negative or non-finite")
    func amountsAreChecked() {
        rejects({ $0.loan?.sanctionedAmount = -1 }, "homeStatus.loan.sanctionedAmount")
        rejects({ $0.loan?.emi = .nan }, "homeStatus.loan.emi")
        rejects({ $0.loan?.annualRate = -0.5 }, "homeStatus.loan.annualRate")
        rejects({ $0.loan?.apr = 101 }, "homeStatus.loan.apr")
        rejects({ $0.loan?.tenureMonths = 0 }, "homeStatus.loan.tenureMonths")
        rejects({ $0.loan?.moratoriumMonths = -1 }, "homeStatus.loan.moratoriumMonths")
        rejects({ $0.loan?.draws[0].amount = -10 }, "homeStatus.draw.amount")
        rejects({ $0.construction?.contractAmount = -1 }, "homeStatus.construction.contractAmount")
        rejects({ $0.construction?.stages[0].amount = -1 }, "homeStatus.stage.amount")
    }

    @Test("a loan-free or construction-free status is valid")
    func optionalSectionsMayBeAbsent() throws {
        var status = HomeStatusFixtures.status()
        status.loan = nil
        status.construction = nil
        try PlanValidation.validate(plan(status))
    }
}

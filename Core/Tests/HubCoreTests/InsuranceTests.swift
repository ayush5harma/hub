import Foundation
import Testing
@testable import HubCore

/// Covers, quotes and the advisor call (29 Dec 2026). Every value here is invented.
@Suite("Insurance")
struct InsuranceTests {
    private let today = "2027-03-10"

    private func loan(sanctioned: Double = 6_000_000, outstanding: Double? = nil) -> HomeLoanStatus {
        HomeLoanStatus(lender: "Example Bank", scheme: "Home loan", sanctionedOn: "2026-10-01", sanctionedAmount: sanctioned,
                       annualRate: 8.4, rateBasis: "Floating", tenureMonths: 240, moratoriumMonths: 0, emi: 51_700,
                       firstEMIDate: "2027-04-10",
                       account: outstanding.map { HomeLoanAccount(asOf: "2027-03-01", outstanding: $0) })
    }

    private func read(_ json: String) throws -> PlanData.Reading { try PlanData.read(Data(json.utf8)) }

    private func saved(_ plan: PlanData) throws -> [String: Any] {
        try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(plan)) as? [String: Any])
    }

    // MARK: stored form

    @Test("a plan saved before insurance loads, and is saved again without the key")
    func oldPlan() throws {
        var object = try saved(PlanData())
        object["insurance"] = nil
        let reading = try PlanData.read(JSONSerialization.data(withJSONObject: object))
        #expect(reading.plan.insurance == nil)
        #expect(reading.replaced == [])
        try PlanValidation.validate(reading.plan)
        #expect(try saved(reading.plan)["insurance"] == nil)
    }

    @Test("every field but an id, and the cover a quote is for, may be left out")
    func sparseRows() throws {
        var object = try saved(PlanData())
        object["insurance"] = ["covers": [["id": "a"]], "quotes": [["id": "q", "coverID": "a"]], "advisorCall": [String: Any]()]
        let data = try JSONSerialization.data(withJSONObject: object)
        let strict = try JSONDecoder().decode(PlanData.self, from: data)
        let insurance = try #require(strict.insurance)
        #expect(insurance.covers == [InsuranceCover(id: "a", kind: .other)])
        #expect(insurance.quotes == [InsuranceQuote(id: "q", coverID: "a")])
        #expect(insurance.advisorCall == AdvisorCall())
        try PlanValidation.validate(strict)
        object["insurance"] = [String: Any]()
        let empty = try PlanData.read(JSONSerialization.data(withJSONObject: object)).plan.insurance
        #expect(empty?.isEmpty == true)
    }

    @Test("a word from a newer build is replaced, and never reads as covered")
    func unknownWords() throws {
        var object = try saved(PlanData())
        object["insurance"] = ["covers": [["id": "a", "kind": "pet", "status": "lapsed", "assignmentStatus": "half"]],
                               "quotes": [["id": "q", "restoration": "sometimes"]]]
        let reading = try PlanData.read(JSONSerialization.data(withJSONObject: object))
        let cover = try #require(reading.plan.insurance?.covers.first)
        #expect(cover.kind == .other)
        #expect(cover.status == .toBuy)
        #expect(cover.assignmentStatus == .none)
        #expect(reading.plan.insurance?.quotes.first?.restoration == .unknown)
        #expect(Set(reading.replaced) == ["insurance.covers.kind", "insurance.covers.status",
                                          "insurance.covers.assignmentStatus", "insurance.quotes.restoration"])
    }

    @Test("a plan with insurance survives saving and reading")
    func roundTrip() throws {
        var plan = PlanData()
        plan.insurance = InsurancePlan(
            covers: [InsuranceCover(id: "c", kind: .term, holder: "Self", status: .active, insurer: "Example Life",
                                    planName: "Plain term", coverAmount: 10_000_000, yearlyPremium: 14_000,
                                    dueDate: "2027-05-01", policyNote: "Note", assignedTo: "Example Bank",
                                    assignmentStatus: .planned)],
            quotes: [InsuranceQuote(id: "q", coverID: "c", coverUntilAge: 65, disabilityWaiver: .yes, chosen: true)],
            advisorCall: AdvisorCall(who: "An advisor", date: "2027-03-12", time: "18:30", note: "Ask about riders"))
        try PlanValidation.validate(plan)
        #expect(try PlanData.read(JSONEncoder().encode(plan)).plan.insurance == plan.insurance)
    }

    @Test("an update group adds a cover, two quotes and a call to a plan with no insurance key")
    func updateGroup() throws {
        var object = try saved(PlanData())
        object["insurance"] = nil
        let group = """
        {"id":"2027-03-10-insurance-start","summary":"Start the insurance list","ops":[
          {"op":"test","path":"/schemaVersion","value":2},
          {"op":"add","path":"/insurance","value":{
            "covers":[{"id":"cover-health-self","kind":"health","holder":"Self","coverAmount":1000000}],
            "quotes":[{"id":"quote-a","coverID":"cover-health-self","insurer":"Example Insurer A","yearlyPremium":12000},
                      {"id":"quote-b","coverID":"cover-health-self","insurer":"Example Insurer B","yearlyPremium":14500}],
            "advisorCall":{"who":"An advisor","date":"2027-03-12","time":"18:30"}}}]}
        """
        let decoded = try JSONDecoder().decode(PlanPatchGroup.self, from: Data(group.utf8))
        var plan = try PlanData.read(JSONSerialization.data(withJSONObject: object)).plan
        let applied = PlanPatchEngine.apply(groups: [decoded], to: plan, today: today)
        #expect(applied.plan.appliedPatches?.map(\.result) == [.applied])
        #expect(applied.plan.insurance?.covers.count == 1)
        #expect(applied.plan.insurance?.quotes.count == 2)
        #expect(applied.plan.insurance?.advisorCall?.who == "An advisor")
    }

    @Test("amounts, percentages, days and times out of range are refused")
    func validation() {
        func refuses(_ insurance: InsurancePlan) -> Bool {
            var insurance = insurance
            if insurance.covers.isEmpty, !insurance.quotes.isEmpty { insurance.covers = [InsuranceCover(id: "c")] }
            var plan = PlanData()
            plan.insurance = insurance
            return (try? PlanValidation.validate(plan)) == nil
        }
        #expect(!refuses(InsurancePlan(covers: [InsuranceCover(id: "c")])))
        #expect(!refuses(InsurancePlan(quotes: [InsuranceQuote(id: "q", coverID: "c", chosen: true)])))
        #expect(refuses(InsurancePlan(quotes: [InsuranceQuote(id: "q", coverID: "gone")])))
        #expect(refuses(InsurancePlan(quotes: [InsuranceQuote(id: "q")])))
        #expect(refuses(InsurancePlan(quotes: [InsuranceQuote(id: "q", coverID: "c", chosen: true),
                                               InsuranceQuote(id: "r", coverID: "c", chosen: true)])))
        #expect(!refuses(InsurancePlan(covers: [InsuranceCover(id: "c"), InsuranceCover(id: "d")],
                                       quotes: [InsuranceQuote(id: "q", coverID: "c", chosen: true),
                                                InsuranceQuote(id: "r", coverID: "d", chosen: true)])))
        #expect(refuses(InsurancePlan(covers: [InsuranceCover(id: "c", coverAmount: .infinity)])))
        #expect(refuses(InsurancePlan(covers: [InsuranceCover(id: "c", yearlyPremium: -1)])))
        #expect(refuses(InsurancePlan(covers: [InsuranceCover(id: "c", coverAmount: 2e12)])))
        #expect(refuses(InsurancePlan(covers: [InsuranceCover(id: "c", dueDate: "2027-02-30")])))
        #expect(refuses(InsurancePlan(covers: [InsuranceCover(id: "c"), InsuranceCover(id: "c")])))
        #expect(refuses(InsurancePlan(covers: [InsuranceCover(id: " ")])))
        #expect(refuses(InsurancePlan(quotes: [InsuranceQuote(id: "q", coverID: "c", copayPercent: 101)])))
        #expect(refuses(InsurancePlan(quotes: [InsuranceQuote(id: "q", coverID: "c", existingIllnessWaitMonths: -1)])))
        #expect(refuses(InsurancePlan(quotes: [InsuranceQuote(id: "q", coverID: "c", claimRatioPercent: .nan)])))
        #expect(refuses(InsurancePlan(quotes: [InsuranceQuote(id: "q", coverID: "c", coverUntilAge: 900)])))
        #expect(refuses(InsurancePlan(advisorCall: AdvisorCall(date: "soon"))))
        #expect(refuses(InsurancePlan(advisorCall: AdvisorCall(time: "25:00"))))
    }

    // MARK: cover against the loan

    @Test("the cover is checked against the balance, else the sanction, and unknown stays unknown")
    func loanCheck() {
        let balance = loan(outstanding: 4_000_000)
        let asStated = LoanCoverCheck.Basis.outstanding(asOf: "2027-03-01")
        // No draw rows: nothing says the loan is all drawn, so meeting the balance is not meeting the loan.
        #expect(LoanCoverCheck.of(coverAmount: 5_000_000, loan: balance)
                == .coversSoFar(loan: 4_000_000, sanctioned: 6_000_000, basis: asStated))
        #expect(LoanCoverCheck.of(coverAmount: 6_000_000, loan: balance) == .covers(loan: 4_000_000, basis: asStated))
        #expect(LoanCoverCheck.of(coverAmount: 3_500_000, loan: balance)
                == .short(by: 500_000, loan: 4_000_000, basis: asStated))
        #expect(LoanCoverCheck.of(coverAmount: 5_000_000, loan: loan())
                == .short(by: 1_000_000, loan: 6_000_000, basis: .sanctioned))
        #expect(LoanCoverCheck.of(coverAmount: nil, loan: balance) == .unknown)
        #expect(LoanCoverCheck.of(coverAmount: 0, loan: balance) == .unknown)
        #expect(LoanCoverCheck.of(coverAmount: .nan, loan: balance) == .unknown)
        #expect(LoanCoverCheck.of(coverAmount: 5_000_000, loan: nil) == .unknown)
        #expect(LoanCoverCheck.of(coverAmount: 5_000_000, loan: loan(sanctioned: 0)) == .unknown)
    }

    @Test("a release after the statement is owed, though the statement does not show it yet")
    func releasedSinceTheStatement() {
        var drawing = loan(outstanding: 4_000_000)
        drawing.draws = [HomeDraw(id: "d", plannedDate: "2027-03-05", amount: 2_000_000)]
        let asStated = LoanCoverCheck.Basis.outstanding(asOf: "2027-03-01")
        #expect(LoanCoverCheck.of(coverAmount: 4_500_000, loan: drawing)
                == .coversSoFar(loan: 4_000_000, sanctioned: 6_000_000, basis: asStated))
        let released = LoanCoverCheck.Basis.outstanding(asOf: "2027-03-01", releasedSince: 2_000_000)
        for status in [HomeDrawStatus.drawn, .unconfirmed] {
            drawing.draws[0].status = status
            #expect(LoanCoverCheck.of(coverAmount: 4_500_000, loan: drawing)
                    == .short(by: 1_500_000, loan: 6_000_000, basis: released))
        }
        // The day the bank released it counts, not the day it was planned for.
        drawing.draws[0] = HomeDraw(id: "d", plannedDate: "2027-02-20", amount: 2_000_000, status: .drawn,
                                    drawnOn: "2027-03-05")
        #expect(LoanCoverCheck.of(coverAmount: 4_500_000, loan: drawing)
                == .short(by: 1_500_000, loan: 6_000_000, basis: released))
    }

    @Test("a loan is all drawn only when the draws marked drawn reach the sanction and none is still planned")
    func allDrawn() {
        var repaid = loan(outstanding: 4_000_000)
        repaid.draws = [HomeDraw(id: "d", plannedDate: "2027-01-05", amount: 6_000_000, status: .drawn)]
        let asStated = LoanCoverCheck.Basis.outstanding(asOf: "2027-03-01")
        #expect(LoanCoverCheck.of(coverAmount: 4_500_000, loan: repaid) == .covers(loan: 4_000_000, basis: asStated))
        repaid.draws.append(HomeDraw(id: "e", plannedDate: "2027-05-01", amount: 500_000))
        let over = LoanCoverCheck.Basis.outstanding(asOf: "2027-03-01",
                                                    excess: .init(total: 6_500_000, sanctioned: 6_000_000))
        #expect(LoanCoverCheck.of(coverAmount: 4_500_000, loan: repaid)
                == .coversSoFar(loan: 4_000_000, sanctioned: 6_000_000, basis: over))
    }

    @Test("planned draws past the sanction are owed too, and the records are said to disagree")
    func plannedPastTheSanction() {
        var drawing = loan(outstanding: 6_000_000)
        drawing.draws = [HomeDraw(id: "d", plannedDate: "2027-05-01", amount: 2_000_000)]
        let over = LoanCoverCheck.Basis.outstanding(asOf: "2027-03-01",
                                                    excess: .init(total: 8_000_000, sanctioned: 6_000_000))
        #expect(LoanCoverCheck.of(coverAmount: 6_500_000, loan: drawing)
                == .coversSoFar(loan: 6_000_000, sanctioned: 6_000_000, basis: over))
        #expect(LoanCoverCheck.of(coverAmount: 8_000_000, loan: drawing) == .covers(loan: 6_000_000, basis: over))
    }

    @Test("unpaid interest in the balance is owed, but is not the records disagreeing")
    func interestInTheBalance() {
        var repaying = loan(outstanding: 6_030_000)
        repaying.account?.interest = [HomeLoanInterestEntry(id: "i", appliedOn: "2027-02-28", amount: 25_000)]
        repaying.account?.charges = 5_000
        let asStated = LoanCoverCheck.Basis.outstanding(asOf: "2027-03-01")
        #expect(LoanCoverCheck.of(coverAmount: 6_000_000, loan: repaying)
                == .short(by: 30_000, loan: 6_030_000, basis: asStated))
        #expect(LoanCoverCheck.of(coverAmount: 7_000_000, loan: repaying) == .covers(loan: 6_030_000, basis: asStated))
    }

    @Test("with no statement, draws past the sanction are what the cover must reach")
    func drawnPastTheSanction() {
        var drawing = loan()
        drawing.draws = [HomeDraw(id: "d", plannedDate: "2027-01-05", amount: 5_000_000, status: .drawn),
                         HomeDraw(id: "e", plannedDate: "2027-02-05", amount: 3_000_000, status: .drawn)]
        let records = LoanCoverCheck.Basis.drawRecords(.init(total: 8_000_000, sanctioned: 6_000_000))
        #expect(LoanCoverCheck.of(coverAmount: 6_500_000, loan: drawing)
                == .short(by: 1_500_000, loan: 8_000_000, basis: records))
        #expect(LoanCoverCheck.of(coverAmount: 8_000_000, loan: drawing) == .covers(loan: 8_000_000, basis: records))
    }

    @Test("a draw dated the statement's own day is in the balance, but does not earn an outright yes")
    func sameDayDraw() {
        var drawing = loan(outstanding: 4_000_000)
        drawing.draws = [HomeDraw(id: "d", plannedDate: "2027-01-05", amount: 4_000_000, status: .drawn),
                         HomeDraw(id: "e", plannedDate: "2027-03-01", amount: 2_000_000, status: .drawn)]
        #expect(LoanCoverCheck.of(coverAmount: 4_500_000, loan: drawing)
                == .coversSoFar(loan: 4_000_000, sanctioned: 6_000_000,
                                basis: .outstanding(asOf: "2027-03-01", sameDay: 2_000_000)))
        #expect(LoanCoverCheck.of(coverAmount: 6_000_000, loan: drawing)
                == .covers(loan: 4_000_000, basis: .outstanding(asOf: "2027-03-01")))
        #expect(LoanCoverCheck.of(coverAmount: 3_500_000, loan: drawing)
                == .short(by: 500_000, loan: 4_000_000, basis: .outstanding(asOf: "2027-03-01")))
    }

    private func termRow(_ amount: Double, _ drawing: HomeLoanStatus) -> String {
        InsuranceCover(id: "t", kind: .term, status: .active, coverAmount: amount, assignmentStatus: .planned)
            .termLine(LoanCoverCheck.of(coverAmount: amount, loan: drawing))
    }

    @Test("a release not confirmed, dated before the statement, is not assumed to be inside the balance")
    func unconfirmedBeforeTheStatement() {
        var drawing = loan(outstanding: 4_000_000)
        drawing.draws = [HomeDraw(id: "d", plannedDate: "2027-01-05", amount: 6_000_000, status: .drawn),
                         HomeDraw(id: "e", plannedDate: "2027-02-05", amount: 2_000_000, status: .unconfirmed)]
        #expect(termRow(4_500_000, drawing) == "Lien: to do · Covers the balance so far · records disagree")
        #expect(termRow(8_000_000, drawing) == "Lien: to do · Covers the loan · records disagree")
        #expect(termRow(3_500_000, drawing) == "Lien: to do · Short by ₹5,00,000 · records disagree")
        // Within the sanction, the month's interest still puts the other reading above the cover.
        drawing = loan(outstanding: 4_030_000)
        drawing.account?.interest = [HomeLoanInterestEntry(id: "i", appliedOn: "2027-02-28", amount: 30_000)]
        drawing.draws = [HomeDraw(id: "d", plannedDate: "2027-01-05", amount: 4_000_000, status: .drawn),
                         HomeDraw(id: "e", plannedDate: "2027-02-05", amount: 2_000_000, status: .unconfirmed)]
        #expect(termRow(6_000_000, drawing) == "Lien: to do · Covers the balance so far")
        #expect(termRow(6_030_000, drawing) == "Lien: to do · Covers the loan")
    }

    @Test("records past the sanction never give a plain yes below their own total, repaid or not")
    func repaidButPastTheSanction() {
        var drawing = loan(outstanding: 4_000_000)
        drawing.draws = [HomeDraw(id: "d", plannedDate: "2027-01-05", amount: 8_000_000, status: .drawn)]
        #expect(termRow(4_500_000, drawing) == "Lien: to do · Covers the balance so far · records disagree")
        #expect(termRow(8_000_000, drawing) == "Lien: to do · Covers the loan · records disagree")
    }

    @Test("a draw on the statement's day cannot make a fully drawn loan owe more than was drawn")
    func sameDayOnAFullLoan() {
        var drawing = loan(outstanding: 6_000_000)
        drawing.draws = [HomeDraw(id: "d", plannedDate: "2027-01-05", amount: 4_000_000, status: .drawn),
                         HomeDraw(id: "e", plannedDate: "2027-03-01", amount: 2_000_000, status: .drawn)]
        #expect(termRow(6_500_000, drawing) == "Lien: to do · Covers the loan")
        #expect(termRow(6_000_000, drawing) == "Lien: to do · Covers the loan")
        // Unpaid interest and charges are owed on top of the draws, and no more than those.
        drawing.account?.outstanding = 6_035_000
        drawing.account?.interest = [HomeLoanInterestEntry(id: "i", appliedOn: "2027-02-28", amount: 30_000)]
        drawing.account?.charges = 5_000
        #expect(termRow(6_035_000, drawing) == "Lien: to do · Covers the loan")
        #expect(termRow(6_000_000, drawing) == "Lien: to do · Short by ₹35,000")
        // Rows that add to less than the balance bound nothing; the sanction still does.
        drawing = loan(outstanding: 5_500_000)
        drawing.draws = [HomeDraw(id: "e", plannedDate: "2027-03-01", amount: 2_000_000, status: .drawn)]
        #expect(termRow(6_000_000, drawing) == "Lien: to do · Covers the loan")
        #expect(termRow(5_800_000, drawing) == "Lien: to do · Covers the balance so far")
    }

    @Test("interest recorded after the statement is owed on top of its balance, and is not drawn money")
    func interestSinceTheStatement() {
        var drawing = loan(outstanding: 6_000_000)
        drawing.draws = [HomeDraw(id: "d", plannedDate: "2027-01-05", amount: 6_000_000, status: .drawn)]
        drawing.account?.interest = [HomeLoanInterestEntry(id: "i", appliedOn: "2027-03-31", amount: 45_000)]
        #expect(termRow(6_000_000, drawing) == "Lien: to do · Short by ₹45,000")
        #expect(termRow(6_045_000, drawing) == "Lien: to do · Covers the loan")
        #expect(LoanCoverCheck.of(coverAmount: 6_045_000, loan: drawing).basisText(today: "2027-04-10")
                == "Against ₹60,45,000 owed: ₹60,00,000 outstanding on the loan on 1 Mar and ₹45,000 drawn or due since")
        // Each unpaid month adds to it; a paid one does not.
        drawing.account?.interest.append(HomeLoanInterestEntry(id: "j", appliedOn: "2027-04-30", amount: 45_000))
        #expect(termRow(6_000_000, drawing) == "Lien: to do · Short by ₹90,000")
        drawing.account?.interest[0].paidOn = "2027-04-05"
        #expect(termRow(6_000_000, drawing) == "Lien: to do · Short by ₹45,000")
    }

    @Test("draw rows that add to less than the balance do not take the interest off the worst case")
    func rowsBelowTheBalance() {
        var drawing = loan(outstanding: 4_030_000)
        drawing.account?.interest = [HomeLoanInterestEntry(id: "i", appliedOn: "2027-02-28", amount: 30_000)]
        drawing.draws = [HomeDraw(id: "e", plannedDate: "2027-02-05", amount: 2_000_000, status: .unconfirmed)]
        #expect(termRow(6_000_000, drawing) == "Lien: to do · Covers the balance so far")
        #expect(termRow(6_030_000, drawing) == "Lien: to do · Covers the loan")
        // Past the sanction already, nothing bounds the unsure draw.
        drawing.account?.outstanding = 6_530_000
        #expect(termRow(7_000_000, drawing) == "Lien: to do · Covers the balance so far · records disagree")
        #expect(termRow(8_530_000, drawing) == "Lien: to do · Covers the loan · records disagree")
    }

    // MARK: a saved plan is never lost to a bad quote

    private func stored(_ insurance: InsurancePlan) throws -> Data {
        var plan = PlanData()
        plan.generalNotes = "Kept"
        plan.insurance = insurance
        return try JSONEncoder().encode(plan)
    }

    @Test("a saved plan with a quote no cover holds still loads, without that quote")
    func savedOrphanQuote() throws {
        let bytes = try stored(InsurancePlan(covers: [InsuranceCover(id: "c")],
                                             quotes: [InsuranceQuote(id: "kept", coverID: "c", chosen: true),
                                                      InsuranceQuote(id: "orphan", coverID: "gone", chosen: true)],
                                             advisorCall: AdvisorCall(who: "An advisor")))
        // Where a plan comes in (a file, a profile, an update), it is still refused.
        let incoming = try PlanData.read(bytes).plan
        #expect(throws: (any Error).self) { try PlanValidation.validate(incoming) }
        let reading = try PlanData.readSaved(bytes)
        try PlanValidation.validate(reading.plan)
        #expect(reading.plan.insurance?.quotes.map(\.id) == ["kept"])
        #expect(reading.plan.insurance?.quotes.first?.chosen == true)
        #expect(reading.plan.insurance?.covers.map(\.id) == ["c"])
        #expect(reading.plan.insurance?.advisorCall?.who == "An advisor")
        #expect(reading.plan.generalNotes == "Kept")
        #expect(reading.replaced == ["insurance.quotes.coverID"], "so the file is copied aside before a save")
    }

    @Test("a saved plan with two choices for one cover loads with neither chosen; a sound one is untouched")
    func savedTwoChoices() throws {
        let quotes = [InsuranceQuote(id: "a", coverID: "c", chosen: true), InsuranceQuote(id: "b", coverID: "c", chosen: true)]
        let reading = try PlanData.readSaved(stored(InsurancePlan(covers: [InsuranceCover(id: "c")], quotes: quotes)))
        try PlanValidation.validate(reading.plan)
        #expect(reading.plan.insurance?.quotes.map(\.chosen) == [false, false])
        #expect(reading.replaced == ["insurance.quotes.chosen"])
        let only = try PlanData.readSaved(stored(InsurancePlan(quotes: [InsuranceQuote(id: "o", coverID: "gone")])))
        #expect(only.plan.insurance == nil, "nothing else was in the part")
        let sound = try PlanData.readSaved(stored(InsurancePlan(covers: [InsuranceCover(id: "c")])))
        #expect(sound.replaced == [])
        #expect(sound.plan.insurance?.covers.map(\.id) == ["c"])
    }

    @Test("with no sanctioned amount recorded, the loan is never said to be met")
    func unknownSanction() {
        var drawing = loan(sanctioned: 0, outstanding: 4_000_000)
        let asStated = LoanCoverCheck.Basis.outstanding(asOf: "2027-03-01")
        let soFar = LoanCoverCheck.coversSoFar(loan: 4_000_000, sanctioned: nil, basis: asStated)
        #expect(LoanCoverCheck.of(coverAmount: 90_000_000, loan: drawing) == soFar)
        drawing.draws = [HomeDraw(id: "d", plannedDate: "2027-05-01", amount: 2_000_000)]
        #expect(LoanCoverCheck.of(coverAmount: 4_500_000, loan: drawing) == soFar)
    }

    // MARK: comparison

    @Test("premium per lakh needs both figures and some cover")
    func perLakh() {
        #expect(InsuranceCompare.premiumPerLakh(coverAmount: 1_000_000, yearlyPremium: 12_000) == 1_200)
        #expect(InsuranceCompare.premiumPerLakh(coverAmount: nil, yearlyPremium: 12_000) == nil)
        #expect(InsuranceCompare.premiumPerLakh(coverAmount: 1_000_000, yearlyPremium: nil) == nil)
        #expect(InsuranceCompare.premiumPerLakh(coverAmount: 0, yearlyPremium: 12_000) == nil)
        #expect(InsuranceCompare.premiumPerLakh(coverAmount: 1e-300, yearlyPremium: 1e12) == nil)
    }

    @Test("lowest premium and largest cover are marked only when two figures differ")
    func marks() {
        let a = InsuranceQuote(id: "a", coverAmount: 1_000_000, yearlyPremium: 12_000)
        let b = InsuranceQuote(id: "b", coverAmount: 1_500_000, yearlyPremium: 14_000)
        let blank = InsuranceQuote(id: "c")
        #expect(InsuranceCompare.lowestPremium([a, b, blank]) == ["a"])
        #expect(InsuranceCompare.largestCover([a, b, blank]) == ["b"])
        #expect(InsuranceCompare.lowestPremium([a, blank]) == [])
        #expect(InsuranceCompare.lowestPremium([a, InsuranceQuote(id: "d", yearlyPremium: 12_000)]) == [])
    }

    @Test("a health quote's room rent limit, co-pay and long wait are said in words")
    func warnings() {
        let quote = InsuranceQuote(id: "a", roomRentLimit: "Single private room", copayPercent: 20,
                                   existingIllnessWaitMonths: 36)
        #expect(InsuranceCompare.warnings(quote, kind: .health) == [
            "Check room rent: Single private room",
            "Co-pay: you pay 20% of each claim",
            "Long wait: an existing illness is covered after 36 months",
        ])
        let clean = InsuranceQuote(id: "b", roomRentLimit: "No limit.", copayPercent: 0, existingIllnessWaitMonths: 24)
        #expect(InsuranceCompare.warnings(clean, kind: .health) == [])
        #expect(InsuranceCompare.warnings(quote, kind: .term) == [])
        #expect(!InsuranceCompare.limitsRoomRent(""))
        #expect(!InsuranceCompare.limitsRoomRent("Unlimited"))
        #expect(!InsuranceCompare.limitsRoomRent("No limit on room rent."))
    }

    @Test("what a quote does not say is named, and no figure stands in for it")
    func unknownFacts() {
        let blank = InsuranceQuote(id: "a")
        for kind in CoverKind.allCases {
            let facts = InsuranceFact.facts(for: kind)
            #expect(facts.allSatisfy { $0.value(of: blank) == nil })
            #expect(InsuranceCompare.unknownFacts(blank, kind: kind) == facts.map(\.title))
        }
        let ratio = InsuranceQuote(id: "b", claimRatioPercent: 98.5)
        #expect(InsuranceFact.claimRatio.value(of: ratio) == "98.5%, year not known")
    }

    @Test("choosing one quote unchooses the others of that cover, and fills only what it says")
    func choosing() throws {
        var insurance = InsurancePlan(
            covers: [InsuranceCover(id: "c", insurer: "Old", coverAmount: 500_000)],
            quotes: [InsuranceQuote(id: "a", coverID: "c", chosen: true),
                     InsuranceQuote(id: "b", coverID: "c", insurer: "Example Insurer B", yearlyPremium: 9_000),
                     InsuranceQuote(id: "x", coverID: "other", chosen: true)])
        insurance.choose(quote: "b")
        #expect(insurance.quotes.map(\.chosen) == [false, true, true])
        insurance.fillCover(from: "b")
        let cover = try #require(insurance.cover("c"))
        #expect(cover.insurer == "Example Insurer B")
        #expect(cover.yearlyPremium == 9_000)
        #expect(cover.coverAmount == 500_000)
        #expect(cover.status == .toBuy)
        insurance.choose(quote: "b", false)
        #expect(insurance.quotes.map(\.chosen) == [false, false, true])
        insurance.removeCover("c")
        #expect(insurance.covers.isEmpty)
        #expect(insurance.quotes.map(\.id) == ["x"])
    }

    // MARK: to-dos

    private func plan(_ insurance: InsurancePlan) -> PlanData {
        var plan = PlanData()
        plan.tasks = []
        plan.insurance = insurance
        return plan
    }

    private func rows(_ plan: PlanData, days: Int = TodoList.soonDays, areas: HubAreas = HubAreas()) -> [OverdueItem] {
        TodoList.items(plan: plan, cards: CardsWorkspace(), areas: areas, today: today, days: days)
    }

    private var sample: InsurancePlan {
        InsurancePlan(
            covers: [
                InsuranceCover(id: "buy", kind: .health, holder: "Parents", dueDate: "2027-03-12"),
                InsuranceCover(id: "far", kind: .accident, status: .toBuy, dueDate: "2027-04-20"),
                InsuranceCover(id: "term", kind: .term, holder: "Self", status: .active, yearlyPremium: 14_000,
                               dueDate: "2027-04-05", assignedTo: "Example Bank", assignmentStatus: .planned),
                InsuranceCover(id: "later", kind: .health, status: .active, dueDate: "2027-04-10"),
                InsuranceCover(id: "waiting", kind: .health, status: .applied, dueDate: "2027-03-11"),
                InsuranceCover(id: "undated", kind: .health),
            ],
            advisorCall: AdvisorCall(who: "An advisor", date: "2027-03-09"))
    }

    @Test("a call, a cover to buy, a renewal and a lien are to-dos on the one list")
    func todoRows() {
        let week = rows(plan(sample))
        #expect(week.map(\.id) == ["advisorCall:call", "coverDue:buy", "coverLien:term"])
        #expect(week.map(\.title) == ["Advisor call with An advisor", "Buy health cover for Parents",
                                      "Assign term cover for Self to Example Bank"])
        #expect(week[0].isLate(on: today))
        #expect(week[2].date.isEmpty)
        #expect(week.map(\.area) == [.health, .health, .home])
        // Two months: the renewal within 30 days shows, the one 31 days off does not.
        let longer = rows(plan(sample), days: 60)
        #expect(longer.map(\.id) == ["advisorCall:call", "coverDue:buy", "termCoverDue:term", "coverDue:far",
                                     "coverLien:term"])
        #expect(longer.first { $0.kind == .termCoverDue }?.title == "Renew term cover for Self")
        #expect(longer.first { $0.kind == .termCoverDue }?.amount == 14_000)
        #expect(rows(plan(sample), days: 366).contains { $0.id == "coverDue:later" } == false)
    }

    @Test("a missed renewal stays listed, a done call and a finished lien do not")
    func todoEnds() {
        var insurance = InsurancePlan(
            covers: [InsuranceCover(id: "old", kind: .term, status: .active, dueDate: "2027-01-01",
                                    assignmentStatus: .done)],
            advisorCall: AdvisorCall(date: "2027-03-12", done: true))
        #expect(rows(plan(insurance)).map(\.id) == ["termCoverDue:old"])
        insurance.covers[0].status = .applied
        #expect(rows(plan(insurance)).isEmpty)
        insurance.advisorCall = AdvisorCall(date: "")
        #expect(rows(plan(insurance)).isEmpty)
    }

    @Test("a switched-off area takes its insurance rows with it")
    func areas() {
        #expect(rows(plan(sample), areas: HubAreas(hidden: [.home])).map(\.area) == [.health, .health])
        #expect(rows(plan(sample), areas: HubAreas(hidden: [.health])).map(\.area) == [.home])
    }

    @Test("an open roadmap line that covers a renewal stands for it, so it is listed once")
    func roadmapCovers() {
        var plan = plan(sample)
        var finance = FinanceWorkspace()
        finance.roadmap = FinanceRoadmap(events: [RoadmapEvent(
            id: "premium", date: "2027-03-14", title: "Pay the term premium", kind: .insurance, direction: .outflow,
            amount: 14_000, action: RoadmapAction(why: "Keeps the cover."),
            covers: [RoadmapCover(kind: .termCoverDue, sourceID: "term")])])
        plan.financeWorkspace = finance
        let longer = rows(plan, days: 60)
        #expect(!longer.contains { $0.id == "termCoverDue:term" })
        #expect(longer.first { $0.id == "roadmap:premium" }?.merged
                == [TodoRef(kind: .termCoverDue, sourceID: "term")])
        #expect(longer.contains { $0.id == "coverLien:term" })
    }

    /// The sample plan the screen tests and screenshots open.
    @Test("the sample plan carries invented covers, quotes and a call, and lists nothing twice")
    func sampleSeed() throws {
        let url = URL(fileURLWithPath: #filePath)
            .appendingPathComponent("../../../../Hub/Resources/DemoRichPlan.json").standardizedFileURL
        let plan = try JSONDecoder().decode(PlanData.self, from: Data(contentsOf: url))
        try PlanValidation.validate(plan)
        let insurance = try #require(plan.insurance)
        #expect(insurance.quotes(for: "demo-cover-health").count == 3)
        #expect(insurance.quotes(for: "demo-cover-term").count == 2)
        #expect(insurance.quotes.allSatisfy { $0.insurer.hasPrefix("Example ") })
        let term = try #require(insurance.cover("demo-cover-term"))
        #expect(term.termLine(LoanCoverCheck.of(coverAmount: term.coverAmount, loan: plan.homeStatus?.loan))
                == "Lien: to do · Short by ₹12,28,537", "the draw after the statement is owed too")
        // Its draws add up to the sanction; the month's unpaid interest is not a disagreement.
        let against = LoanCoverCheck.of(coverAmount: term.coverAmount, loan: plan.homeStatus?.loan).basisText(today: "2026-11-16")
        #expect(!against.contains("check the draws"), "\(against)")
        #expect(InsuranceCompare.warnings(try #require(insurance.quotes.first { $0.id == "demo-quote-b" }), kind: .health).count == 2)
        let ids = TodoList.items(plan: plan, cards: CardsWorkspace(), today: "2026-11-16", days: 60).map(\.id)
        #expect(ids.contains("advisorCall:call"))
        #expect(ids.contains("coverLien:demo-cover-term"))
        #expect(ids.contains("coverDue:demo-cover-parents"))
        #expect(!ids.contains("coverDue:demo-cover-health"), "the roadmap's own line stands for it")
    }
}

import Foundation
import Testing
@testable import HubCore

/// The sentences and flags the insurance pages show. Every value here is invented.
@Suite("Insurance words")
struct InsuranceWordsTests {
    private let today = "2027-03-10"

    private func cover(_ status: CoverStatus, _ day: String = "") -> InsuranceCover {
        InsuranceCover(id: "c", status: status, dueDate: day)
    }

    @Test("a cover says where it stands, with the year only for another year")
    func state() {
        #expect(cover(.toBuy).stateText(today: today) == "To buy")
        #expect(cover(.toBuy, "2027-03-20").stateText(today: today) == "To buy by 20 Mar")
        #expect(cover(.toBuy, "2027-03-01").stateText(today: today) == "To buy, was due 1 Mar")
        #expect(cover(.applied, "2027-03-20").stateText(today: today) == "Applied")
        #expect(cover(.active, "2027-04-05").stateText(today: today) == "Active, renews 5 Apr")
        #expect(cover(.active, "2028-03-05").stateText(today: today) == "Active, renews 5 Mar 2028")
        #expect(cover(.active, "2027-03-05").stateText(today: today) == "Active, renewal date 5 Mar has passed")
        #expect(cover(.active, "2027-04-05").listLine(quotes: 2, today: today) == "Active, renews 5 Apr · 2 quotes")
        #expect(cover(.toBuy).listLine(quotes: 0, today: today) == "To buy")
        // Two covers of one kind for one person (a base cover and its top-up) read alike without the plan's name
        // (seen on an iPad, 29 Dec 2026: two rows both "Health cover · Self").
        #expect(InsuranceCover(id: "c", planName: " Super top-up ").listLine(quotes: 1, today: today) == "Super top-up · To buy · 1 quote")
        #expect(InsuranceCover(id: "c", insurer: "Example Insurer").listLine(quotes: 0, today: today) == "Example Insurer · To buy")
        #expect(InsuranceCover(id: "c", insurer: "Example Insurer", planName: "Sample plan").listLine(quotes: 0, today: today) == "Example Insurer · Sample plan · To buy")
        #expect(InsuranceCover(id: "c", holder: " Self ").displayTitle == "Health cover · Self")
        #expect(InsuranceCover(id: "c", kind: .term).displayTitle == "Term life cover")
    }

    @Test("a renewal presses within 30 days, a cover to buy only once its day has passed")
    func pressing() {
        #expect(cover(.active, "2027-04-09").isPressing(today: today))
        #expect(!cover(.active, "2027-04-10").isPressing(today: today))
        #expect(cover(.active, "2027-01-01").isPressing(today: today))
        #expect(!cover(.toBuy, "2027-03-20").isPressing(today: today))
        #expect(cover(.toBuy, "2027-03-09").isPressing(today: today))
        #expect(!cover(.applied, "2027-03-09").isPressing(today: today))
        #expect(!cover(.active).isPressing(today: today))
    }

    @Test("only an active policy is said to cover the loan, and a shortfall rounds up")
    func loanWords() {
        let covers = LoanCoverCheck.covers(loan: 4_000_000, basis: .outstanding(asOf: ""))
        #expect(covers.words(active: true) == "Covers the loan")
        #expect(covers.words(active: false) == "Would cover the loan")
        #expect(LoanCoverCheck.covers(loan: 4_000_000, basis: .outstanding(asOf: "2027-03-01")).basisText(today: today)
                == "Against ₹40,00,000 outstanding on the loan on 1 Mar")
        #expect(!covers.isShort)
        let short = LoanCoverCheck.short(by: 500_000, loan: 6_000_000, basis: .sanctioned)
        #expect(short.words(active: true) == "Short by ₹5,00,000")
        #expect(short.basisText(today: today) == "Against ₹60,00,000 sanctioned")
        #expect(short.isShort)
        #expect(LoanCoverCheck.short(by: 0.4, loan: 10, basis: .outstanding(asOf: "")).words(active: true) == "Short by ₹1")
        #expect(LoanCoverCheck.unknown.words(active: true) == "Loan check not known")
        #expect(LoanCoverCheck.unknown.basisText(today: today) == "Needs the cover amount and the home loan")
        let asStated = LoanCoverCheck.Basis.outstanding(asOf: "2027-03-01")
        let soFar = LoanCoverCheck.coversSoFar(loan: 4_000_000, sanctioned: 8_000_000, basis: asStated)
        #expect(soFar.words(active: true) == "Covers the balance so far")
        #expect(soFar.words(active: false) == "Would cover the balance so far")
        #expect(soFar.basisText(today: today)
                == "Against ₹40,00,000 outstanding on the loan on 1 Mar. ₹80,00,000 is sanctioned, and Hub has no record that it is all drawn")
        #expect(LoanCoverCheck.coversSoFar(loan: 4_000_000, sanctioned: nil, basis: asStated).basisText(today: today)
                == "Against ₹40,00,000 outstanding on the loan on 1 Mar. The sanctioned amount is not known, so more may still be drawn")
        #expect(LoanCoverCheck.short(by: 1_500_000, loan: 6_000_000,
                                     basis: .outstanding(asOf: "2027-03-01", releasedSince: 2_000_000)).basisText(today: today)
                == "Against ₹60,00,000 owed: ₹40,00,000 outstanding on the loan on 1 Mar and ₹20,00,000 drawn or due since")
        #expect(!soFar.isShort)
        let term = InsuranceCover(id: "t", kind: .term, status: .active, assignmentStatus: .planned)
        #expect(term.termLine(short) == "Lien: to do · Short by ₹5,00,000")
        #expect(term.needsAttention(covers, today: today))
        #expect(!InsuranceCover(id: "t", kind: .term, status: .active).needsAttention(covers, today: today))
        #expect(InsuranceCover(id: "t", kind: .term, status: .active).needsAttention(soFar, today: today))
        #expect(InsuranceCover(id: "t", kind: .term).needsAttention(short, today: today))
    }

    @Test("records that disagree with the sanction are said so in plain words")
    func disagreement() {
        let excess = LoanCoverCheck.Excess(total: 8_000_000, sanctioned: 6_000_000)
        let asStated = LoanCoverCheck.Basis.outstanding(asOf: "2027-03-01", excess: excess)
        let said = "Against ₹60,00,000 outstanding on the loan on 1 Mar. Principal and draws come to "
            + "₹80,00,000, more than the ₹60,00,000 sanctioned: check the draws and the sanction"
        #expect(LoanCoverCheck.covers(loan: 6_000_000, basis: asStated).basisText(today: today) == said)
        #expect(LoanCoverCheck.coversSoFar(loan: 6_000_000, sanctioned: 6_000_000, basis: asStated).basisText(today: today) == said)
        #expect(LoanCoverCheck.short(by: 1_500_000, loan: 8_000_000, basis: .drawRecords(excess)).basisText(today: today)
                == "Against ₹80,00,000 in your draw records, more than the ₹60,00,000 sanctioned: check the draws and the sanction")
        let sameDay = LoanCoverCheck.Basis.outstanding(asOf: "2027-03-01", sameDay: 2_000_000)
        #expect(LoanCoverCheck.coversSoFar(loan: 4_000_000, sanctioned: 6_000_000, basis: sameDay).basisText(today: today)
                == "Against ₹40,00,000 outstanding on the loan on 1 Mar. ₹20,00,000 drawn on the statement's day is taken "
                + "as inside that balance; if it is not, that much more is owed")
    }

    @Test("the page names the unconfirmed release, and a disagreement is in the answer itself")
    func unconfirmedAndDisagreeing() {
        let unconfirmed = LoanCoverCheck.Basis.outstanding(asOf: "2027-03-01", unconfirmed: 2_000_000)
        #expect(LoanCoverCheck.coversSoFar(loan: 4_000_000, sanctioned: 6_000_000, basis: unconfirmed).basisText(today: today)
                == "Against ₹40,00,000 outstanding on the loan on 1 Mar. ₹20,00,000 not confirmed, dated before the "
                + "statement, is taken as inside that balance; if it is not, that much more is owed")
        let excess = LoanCoverCheck.Excess(total: 8_000_000, sanctioned: 6_000_000)
        let records = LoanCoverCheck.covers(loan: 8_000_000, basis: .drawRecords(excess))
        #expect(records.words(active: false) == "Would cover the loan · records disagree")
        #expect(records.recordsDisagree)
        #expect(InsuranceCover(id: "t", kind: .term, status: .active).needsAttention(records, today: today))
        #expect(!LoanCoverCheck.covers(loan: 1, basis: .sanctioned).recordsDisagree)
        #expect(!LoanCoverCheck.unknown.recordsDisagree)
    }

    @Test("a planned or done lien with no lender takes the home loan's, and no other does")
    func lender() {
        let planned = InsuranceCover(id: "t", kind: .term, assignmentStatus: .planned)
        #expect(planned.namingLender("Example Bank").assignedTo == "Example Bank")
        #expect(planned.namingLender(nil).assignedTo == "")
        #expect(InsuranceCover(id: "t", assignedTo: "Another", assignmentStatus: .done).namingLender("Example Bank").assignedTo
                == "Another")
        #expect(InsuranceCover(id: "t").namingLender("Example Bank").assignedTo == "")
    }

    @Test("a cover that is not term life is saved without a lien")
    func saveClearsLien() {
        var insurance = InsurancePlan()
        insurance.save(InsuranceCover(id: "h", assignedTo: "Example Bank", assignmentStatus: .planned))
        insurance.save(InsuranceCover(id: "t", kind: .term, assignmentStatus: .planned))
        #expect(insurance.cover("h")?.assignmentStatus == AssignmentStatus.none)
        #expect(insurance.cover("h")?.assignedTo == "")
        insurance.setAssignment(cover: "t", .done)
        #expect(insurance.cover("t")?.assignmentStatus == .done)
        insurance.setAssignment(cover: "missing", .done)
        #expect(insurance.covers.count == 2)
        #expect(insurance.healthCovers.map(\.id) == ["h"])
        #expect(insurance.termCovers.map(\.id) == ["t"])
    }

    @Test("a day to buy by is not carried over as a renewal day, or the other way round")
    func statusChange() {
        var bought = cover(.toBuy, "2027-03-12")
        #expect(bought.changeStatus(to: .applied) == nil)
        #expect(bought.dueDate == "2027-03-12")
        #expect(bought.changeStatus(to: .active) == "The day to buy by was cleared. Enter the renewal date if you know it.")
        #expect(bought.status == .active)
        #expect(bought.dueDate == "")
        #expect(bought.changeStatus(to: .toBuy) == nil, "nothing to clear")
        var lapsed = cover(.active, "2027-04-05")
        #expect(lapsed.changeStatus(to: .active) == nil)
        #expect(lapsed.dueDate == "2027-04-05")
        #expect(lapsed.changeStatus(to: .toBuy) == "The renewal date was cleared. Enter the day to buy it by if you have one.")
        #expect(lapsed.dueDate == "")
    }

    @Test("\"Nothing flagged\" is said only where something could have been flagged")
    func clearLine() {
        let full = InsuranceQuote(id: "a", coverAmount: 1_000_000, yearlyPremium: 12_000, roomRentLimit: "No limit",
                                  copayPercent: 0, existingIllnessWaitMonths: 24, restoration: .yes, noClaimBonus: "Yes",
                                  hospitalsNearby: "Three", claimRatioPercent: 98, claimRatioYear: "2025-26")
        #expect(InsuranceCompare.clearLine(full, kind: .health) == "Nothing flagged")
        #expect(InsuranceCompare.hasChecks([full], kind: .health))
        let accident = InsuranceQuote(id: "b", coverAmount: 1_000_000, yearlyPremium: 1_000)
        #expect(InsuranceCompare.clearLine(accident, kind: .accident) == nil)
        #expect(!InsuranceCompare.hasChecks([accident], kind: .accident))
        #expect(InsuranceCompare.hasChecks([accident, InsuranceQuote(id: "c")], kind: .accident))
        #expect(InsuranceCompare.clearLine(InsuranceQuote(id: "c"), kind: .health) == nil)
    }

    @Test("a call reads as who, when and whether it is done")
    func call() {
        #expect(AdvisorCall(who: "An advisor", date: "2027-03-12", time: "18:30").line(today: today)
                == "An advisor · 12 Mar at 6:30 pm")
        #expect(AdvisorCall(date: "2027-03-12", done: true).line(today: today) == "12 Mar · Done")
        #expect(AdvisorCall().line(today: today) == "No day set")
        #expect(AdvisorCall.clockText("00:05") == "12:05 am")
        #expect(AdvisorCall.clockText("12:00") == "12:00 pm")
        #expect(AdvisorCall.clockText("soon") == "soon")
    }

    @Test("an insurance to-do knows whether it is open, gone, and what to say")
    func todoWords() {
        var insurance = InsurancePlan(
            covers: [InsuranceCover(id: "t", kind: .term, status: .active, insurer: "Example Life", coverAmount: 10_000_000,
                                    assignmentStatus: .planned)],
            advisorCall: AdvisorCall(time: "09:00", note: "Ask about riders"))
        #expect(insurance.isOpen(.advisorCall, "call", today: today))
        #expect(insurance.isOpen(.coverLien, "t", today: today))
        // Active with no renewal day: nothing to renew.
        #expect(!insurance.isOpen(.termCoverDue, "t", today: today))
        #expect(!insurance.isDeleted(.coverLien, "t"))
        #expect(insurance.isDeleted(.coverDue, "gone"))
        #expect(!insurance.isDeleted(.task, "gone"))
        #expect(insurance.todoWhat(.advisorCall, "call") == ["At 9:00 am.", "Ask about riders"])
        #expect(insurance.todoWhat(.termCoverDue, "t") == ["₹1,00,00,000 of term cover.", "Example Life"])
        #expect(insurance.todoWhy(.termCoverDue, "t") == "A policy that is not renewed in time can lapse.")
        #expect(insurance.todoWhy(.coverDue, "gone") == "You set this day to buy it by.")
        insurance.advisorCall?.done = true
        insurance.setAssignment(cover: "t", .done)
        #expect(!insurance.isOpen(.advisorCall, "call", today: today))
        #expect(!insurance.isOpen(.coverLien, "t", today: today))
        insurance.advisorCall = nil
        #expect(insurance.isDeleted(.advisorCall, "call"))
    }

    @Test("a cover's to-do stays open until the record settles it, not until it leaves the list")
    func coverOpen() {
        func open(_ status: CoverStatus, _ day: String) -> Bool {
            InsurancePlan(covers: [InsuranceCover(id: "c", status: status, dueDate: day)])
                .isOpen(.coverDue, "c", today: today)
        }
        #expect(open(.toBuy, ""))
        #expect(open(.toBuy, "2028-01-01"))
        #expect(!open(.applied, "2027-03-20"))
        #expect(open(.active, "2027-04-09"))
        #expect(open(.active, "2027-03-01"))
        #expect(!open(.active, "2028-03-20"))
        #expect(!InsurancePlan().isOpen(.coverDue, "c", today: today))
    }

    @Test("an edit is checked before it is written, and an emptied part leaves the plan")
    func editing() throws {
        let plan = PlanData()
        #expect(try plan.editingInsurance { _ in } == nil)
        let added = try #require(try plan.editingInsurance { $0.save(InsuranceCover(id: "c")) })
        #expect(added.insurance?.covers.map(\.id) == ["c"])
        #expect(throws: (any Error).self) {
            _ = try added.editingInsurance { $0.save(InsuranceCover(id: "c", coverAmount: -1)) }
        }
        let emptied = try #require(try added.editingInsurance { $0.removeCover("c") })
        #expect(emptied.insurance == nil)
    }

    @Test("a quote's cell, its name and what is missing are worded")
    func compareWords() {
        let a = InsuranceQuote(id: "a", insurer: "Example Insurer A", coverAmount: 1_000_000, yearlyPremium: 12_000)
        let b = InsuranceQuote(id: "b", yearlyPremium: 14_500)
        #expect(InsuranceCompare.name(a, number: 1) == "Example Insurer A")
        #expect(InsuranceCompare.name(b, number: 2) == "Quote 2")
        #expect(InsuranceCompare.mark(.yearlyPremium, a, among: [a, b]) == "Lowest premium")
        #expect(InsuranceCompare.mark(.yearlyPremium, b, among: [a, b]) == nil)
        #expect(InsuranceCompare.mark(.coverAmount, a, among: [a, b]) == nil)
        #expect(InsuranceCompare.spoken(.yearlyPremium, a, number: 1, among: [a, b])
                == "Example Insurer A, Premium a year: ₹12,000, Lowest premium")
        #expect(InsuranceCompare.spoken(.premiumPerLakh, b, number: 2, among: [a, b])
                == "Quote 2, Premium per lakh of cover: Not known")
        #expect(InsuranceFact.premiumPerLakh.value(of: a) == "₹1,200")
        #expect(InsuranceCompare.missingLine(InsuranceQuote(id: "c", coverAmount: 1, yearlyPremium: 1), kind: .accident) == nil)
        #expect(InsuranceCompare.missingLine(b, kind: .accident) == "Not known: cover, premium per lakh of cover")
        var insurance = InsurancePlan(quotes: (0..<3).map { InsuranceQuote(id: "\($0)", coverID: "c") })
        #expect(insurance.canAddQuote(for: "c"))
        insurance.save(InsuranceQuote(id: "3", coverID: "c"))
        #expect(!insurance.canAddQuote(for: "c"))
        #expect(insurance.canAddQuote(for: "other"))
    }
}

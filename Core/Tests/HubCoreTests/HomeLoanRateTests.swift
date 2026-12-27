import Foundation
import Testing
@testable import HubCore

/// A floating rate on a FICTIONAL loan (sanctioned 20 Jan 2026 at 8%, HomeStatusFixtures): the
/// changes it records, the rate in force on a day, the monthly check nudge, validation, and the edits
/// the app makes.
@Suite("Home loan rate changes")
struct HomeLoanRateTests {
    private func loan(_ changes: [HomeLoanRateChange]? = nil, checkedOn: String? = nil) -> HomeLoanStatus {
        var loan = HomeStatusFixtures.loan()
        loan.rateChanges = changes
        loan.rateCheckedOn = checkedOn
        return loan
    }

    private func change(_ day: String, _ rate: Double, note: String? = nil) -> HomeLoanRateChange {
        HomeLoanRateChange(id: "\(day)-rate", effectiveFrom: day, annualRate: rate, note: note)
    }

    private func plan(_ loan: HomeLoanStatus) -> PlanData {
        var status = HomeStatusFixtures.status()
        status.loan = loan
        var plan = PlanData()
        plan.homeStatus = status
        return plan
    }

    @Test("the rate in force is the sanction's until the first change, then each change from its own day")
    func rateOnADay() {
        // Saved out of order on purpose: the lookup sorts.
        let floating = loan([change("2026-09-01", 8.75), change("2026-04-15", 8.5)])
        #expect(floating.rate(on: "2026-01-19") == 8)
        #expect(floating.rate(on: "2026-01-20") == 8)
        #expect(floating.rate(on: "2026-04-14") == 8)
        #expect(floating.rate(on: "2026-04-15") == 8.5)
        #expect(floating.rate(on: "2026-08-31") == 8.5)
        #expect(floating.rate(on: "2026-09-01") == 8.75)
        #expect(floating.rate(on: "2046-01-01") == 8.75)
        #expect(floating.rateChange(on: "2026-04-14") == nil)
        #expect(floating.rateChange(on: "2026-05-01")?.id == "2026-04-15-rate")
        #expect(floating.sortedRateChanges.map(\.effectiveFrom) == ["2026-04-15", "2026-09-01"])
        #expect(floating.latestRate == 8.75)
        #expect(loan().rate(on: "2030-01-01") == 8)
        #expect(loan([]).rate(on: "2030-01-01") == 8)
        #expect(loan().latestRate == 8)
    }

    @Test("a loan saved before rate changes existed decodes without them and encodes without the keys")
    func oldPlans() throws {
        let encoded = try JSONEncoder().encode(loan())
        let text = String(decoding: encoded, as: UTF8.self)
        #expect(!text.contains("rateChanges") && !text.contains("rateCheckedOn"))
        let old = #"{"lender":"Sample Bank","scheme":"","sanctionedOn":"2026-01-20","sanctionedAmount":8000000,"annualRate":8,"#
            + #""rateBasis":"","tenureMonths":240,"moratoriumMonths":12,"emi":70000,"firstEMIDate":"2027-02-10","#
            + #""draws":[],"drawRequirements":[]}"#
        let decoded = try JSONDecoder().decode(HomeLoanStatus.self, from: Data(old.utf8))
        #expect(decoded.rateChanges == nil && decoded.rateCheckedOn == nil)

        let floating = loan([change("2026-04-15", 8.5, note: "Fictional repo change")], checkedOn: "2026-05-01")
        #expect(try JSONDecoder().decode(HomeLoanStatus.self, from: JSONEncoder().encode(floating)) == floating)
        let bare = try JSONDecoder().decode(HomeLoanRateChange.self,
                                            from: Data(#"{"id":"x","effectiveFrom":"2026-04-15","annualRate":8.5}"#.utf8))
        #expect(bare.note == nil)
    }

    @Test("the rate check is due only after a first check or change, more than 31 days on or dated ahead")
    func checkDue() {
        #expect(!loan().rateCheckIsDue(asOf: "2030-01-01"), "a plan that never opted in is never nagged")
        #expect(!loan(checkedOn: "2026-05-01").rateCheckIsDue(asOf: "2026-06-01"), "31 days on")
        #expect(loan(checkedOn: "2026-05-01").rateCheckIsDue(asOf: "2026-06-02"), "32 days on")
        #expect(!loan(checkedOn: "2026-05-01").rateCheckIsDue(asOf: "2026-06-02", afterDays: 32))
        #expect(!loan(checkedOn: "2026-05-01").rateCheckIsDue(asOf: "2026-05-01"), "checked today")
        // A check dated after today cannot be a real one (a hand-edited plan or a clock set back), so
        // it does not silence the nudge; No change then stamps today.
        #expect(loan(checkedOn: "2026-05-01").rateCheckIsDue(asOf: "2026-04-30"), "a check dated ahead")
        #expect(loan([change("2026-04-15", 8.5)]).rateCheckIsDue(asOf: "2026-04-16"), "a change but no check")
        #expect(!loan([]).rateCheckIsDue(asOf: "2026-04-16"), "an empty list is no change recorded")
        #expect(!loan(checkedOn: "2026-05-01").rateCheckIsDue(asOf: "2026-02-30"), "an unreal day is never due")
        #expect(!loan(checkedOn: "someday").rateCheckIsDue(asOf: "2026-06-02"))
    }

    @Test("validation refuses changes out of order, before the sanction, off the calendar or over 100 percent")
    func validation() throws {
        let good = loan([change("2026-01-20", 8.25), change("2026-04-15", 8.5)], checkedOn: "2026-05-01")
        try PlanValidation.validate(plan(good))
        let bad: [(String, HomeLoanStatus)] = [
            ("homeStatus.loan.rateChanges.effectiveFrom", loan([change("2026-01-19", 8.5)])),
            ("homeStatus.loan.rateChanges.effectiveFrom", loan([change("2026-02-30", 8.5)])),
            ("homeStatus.loan.rateChanges.effectiveFrom", loan([change("2026-09-01", 8.75), change("2026-04-15", 8.5)])),
            ("homeStatus.loan.rateChanges.effectiveFrom",
             loan([change("2026-04-15", 8.5), HomeLoanRateChange(id: "other", effectiveFrom: "2026-04-15", annualRate: 9)])),
            ("homeStatus.loan.rateChanges.id", loan([change("2026-04-15", 8.5), HomeLoanRateChange(id: "2026-04-15-rate", effectiveFrom: "2026-05-15", annualRate: 9)])),
            ("homeStatus.loan.rateChanges.id", loan([HomeLoanRateChange(id: " ", effectiveFrom: "2026-04-15", annualRate: 9)])),
            ("homeStatus.loan.rateChanges.annualRate", loan([change("2026-04-15", 100.5)])),
            ("homeStatus.loan.rateChanges.annualRate", loan([change("2026-04-15", -0.1)])),
            ("homeStatus.loan.rateChanges.annualRate", loan([change("2026-04-15", .nan)])),
            ("homeStatus.loan.rateCheckedOn", loan(checkedOn: "2026-5-1")),
            ("homeStatus.loan.rateCheckedOn", loan(checkedOn: "")),
        ]
        for (field, broken) in bad {
            #expect(throws: FinanceError.invalidInput(field), "\(field)") { try PlanValidation.validate(plan(broken)) }
        }
    }

    @Test("recording a rate adds or replaces that day's change in order and stamps the check")
    func recording() throws {
        let start = plan(loan()).homeStatus!
        let first = start.recordingLoanRate(effectiveFrom: "2026-09-01", annualRate: 8.75, note: "  Fictional repo change ",
                                            checkedOn: "2026-09-03")
        #expect(first.loan?.rateChanges == [change("2026-09-01", 8.75, note: "Fictional repo change")])
        #expect(first.loan?.rateCheckedOn == "2026-09-03")

        let earlier = first.recordingLoanRate(effectiveFrom: "2026-04-15", annualRate: 8.5, note: " ", checkedOn: "2026-09-04")
        #expect(earlier.loan?.rateChanges?.map(\.effectiveFrom) == ["2026-04-15", "2026-09-01"])
        #expect(earlier.loan?.rateChanges?.first?.note == nil)

        let replaced = earlier.recordingLoanRate(effectiveFrom: "2026-09-01", annualRate: 9, note: nil, checkedOn: "2026-09-05")
        #expect(replaced.loan?.rateChanges?.map(\.annualRate) == [8.5, 9])
        #expect(replaced.loan?.rateChanges?.map(\.id) == ["2026-04-15-rate", "2026-09-01-rate"])
        try PlanValidation.validate(plan(replaced.loan!))

        #expect(start.recordingLoanRate(effectiveFrom: "2026-01-19", annualRate: 8.5, note: nil, checkedOn: "2026-09-03") == start)
        #expect(start.recordingLoanRate(effectiveFrom: "2026-02-30", annualRate: 8.5, note: nil, checkedOn: "2026-09-03") == start)
        #expect(start.recordingLoanRate(effectiveFrom: "2026-04-15", annualRate: 101, note: nil, checkedOn: "2026-09-03") == start)
        #expect(start.recordingLoanRate(effectiveFrom: "2026-04-15", annualRate: .infinity, note: nil, checkedOn: "2026-09-03") == start)
        #expect(start.recordingLoanRate(effectiveFrom: "2026-04-15", annualRate: 8.5, note: nil, checkedOn: "") == start)
        let noLoan = HomeStatus(asOf: "2026-03-10")
        #expect(noLoan.recordingLoanRate(effectiveFrom: "2026-04-15", annualRate: 8.5, note: nil, checkedOn: "2026-09-03") == noLoan)
    }

    @Test("marking the rate checked stamps only the day")
    func markingChecked() {
        let start = plan(loan([change("2026-04-15", 8.5)])).homeStatus!
        let checked = start.markingLoanRateChecked(on: "2026-06-01")
        #expect(checked.loan?.rateCheckedOn == "2026-06-01")
        #expect(checked.loan?.rateChanges == start.loan?.rateChanges)
        #expect(start.markingLoanRateChecked(on: "2026-06-31") == start)
    }

    @Test("a recorded rate is kept on the loan alone, never copied into the finance plan")
    func rateStaysOnTheLoan() {
        var start = plan(loan())
        start.financeWorkspace = FinanceWorkspace()
        start.financeWorkspace?.repayment.annualRate = 8
        let moved = start.recordingLoanRate(effectiveFrom: "2026-09-01", annualRate: 8.75, note: nil, checkedOn: "2026-09-03")
        #expect(moved.homeStatus?.loan?.rate(on: "2026-09-01") == 8.75)
        #expect(moved.financeWorkspace?.repayment.annualRate == 8)
        let back = moved.removingLoanRate(id: "2026-09-01-rate")
        #expect(back.homeStatus?.loan?.rateChanges == nil)
        #expect(back.financeWorkspace?.repayment.annualRate == 8)
    }

    @Test("removing a change takes it off the loan")
    func removing() {
        let start = plan(loan([change("2026-04-15", 8.5), change("2026-09-01", 8.75)], checkedOn: "2026-09-03"))
        let status = start.homeStatus!
        let removedLatest = status.removingLoanRate(id: "2026-09-01-rate")
        #expect(removedLatest.loan?.rateChanges == [change("2026-04-15", 8.5)])
        #expect(removedLatest.loan?.rateCheckedOn == "2026-09-03", "the check stays: it was still a check")
        #expect(status.removingLoanRate(id: "missing") == status)
        let none = removedLatest.removingLoanRate(id: "2026-04-15-rate")
        #expect(none.loan?.rateChanges == nil, "the last one gone, the plan reads as never changed")
        #expect(none.loan?.rate(on: "2026-10-01") == 8)
        #expect(start.removingLoanRate(id: "2026-09-01-rate").homeStatus == removedLatest)
        #expect(start.removingLoanRate(id: "missing").homeStatus == start.homeStatus)
    }

    @Test("the schedule's moratorium interest at a day's rate, as the bank's table works it")
    func moratoriumInterestOnADay() {
        // 80 L at 8% is 53,333.333... a month, 53,333.33 to the paisa; at 8.75% it is 58,333.33.
        let floating = loan([change("2026-09-01", 8.75)])
        #expect(HomeLoanSchedule.moratoriumInterest(floating, on: "2026-08-31") == Decimal(string: "53333.33"))
        #expect(HomeLoanSchedule.moratoriumInterest(floating, on: "2026-09-01") == Decimal(string: "58333.33"))
        var none = floating
        none.moratoriumMonths = 0
        #expect(HomeLoanSchedule.moratoriumInterest(none, on: "2026-09-01") == nil)
    }

    @Test("the drawn-interest estimate uses the rate in force today")
    func estimate() {
        // 30 L drawn (fixtures): 8% is 20,000 a month, 9% from 1 Sep is 22,500.
        let status = plan(loan([change("2026-09-01", 9)])).homeStatus!
        #expect(HomeStatusSummary(status: status, payments: [], today: "2026-08-31").monthlyInterestEstimate == 20_000)
        #expect(HomeStatusSummary(status: status, payments: [], today: "2026-09-01").monthlyInterestEstimate == 22_500)
        #expect(HomeStatusSummary(status: status, payments: [], today: "not a day").monthlyInterestEstimate == 20_000)
    }

    @Test("Outlook's Loan is at least Watch while the rate check is due, and Behind stays Behind")
    func outlook() throws {
        let sentence = "The loan rate has not been checked for over a month."
        func outlook(_ goal: String?, due: Bool = true) -> OutlookResult {
            OutlookRules.loan(goal: goal, payoffMonth: "2027-05", computed: true, rateCheckDue: due)
        }

        let ahead = outlook("2027-08")
        #expect(ahead.verdict == .watch)
        #expect(ahead.reason.hasPrefix(sentence), "\(ahead.reason)")
        #expect(ahead.reason.contains("before the Aug 2027 goal"), "\(ahead.reason)")
        #expect(outlook("2027-08", due: false).verdict == .onTrack)

        let behind = outlook("2027-03")
        #expect(behind.verdict == .behind)
        #expect(behind.reason.hasSuffix(sentence), "\(behind.reason)")

        let noGoal = outlook(nil)
        #expect(noGoal.verdict == .watch)
        #expect(noGoal.reason == "\(sentence) No debt-free goal is set.")

        var due = plan(loan(checkedOn: "2026-05-01"))
        var finance = FinanceWorkspace()
        finance.repayment.debtFreeGoal = "2090-01"
        due.financeWorkspace = finance
        let area = { (today: String) in OutlookRules.evaluate(due, today: today).first { $0.area == .loan } }
        #expect(area("2026-06-01")?.verdict == .onTrack, "\(area("2026-06-01")?.reason ?? "")")
        #expect(area("2026-06-02")?.verdict == .watch)
        #expect(area("2026-06-02")?.reason.hasPrefix(sentence) == true)
        #expect(OutlookArea.loan.rule.contains("not been checked"))
    }

    @Test("Ask Hub reads the rate in force, the sanction's and the change behind it")
    func digest() {
        let floating = plan(loan([change("2026-09-01", 8.75), change("2027-03-01", 9)], checkedOn: "2026-09-03"))
        let line = { (today: String) in HubAssistantDigest.loanLines(floating, today: today).joined(separator: "\n") }
        #expect(line("2026-08-01").contains("8.0% a year (the sanction's rate), 8.75% from 2026-09-01"), "\(line("2026-08-01"))")
        #expect(line("2026-10-01").contains("8.75% a year (sanctioned at 8.0%, 8.75% since 2026-09-01"), "\(line("2026-10-01"))")
        #expect(line("2026-10-01").contains("9.0% from 2027-03-01"))
        #expect(line("2026-10-01").contains("Loan rate last checked with the lender on 2026-09-03"))
        #expect(line("2026-10-05").contains("; a check is due."))
        #expect(!line("2026-10-04").contains("a check is due"))
        let fixed = HubAssistantDigest.loanLines(plan(loan()), today: "2026-10-01").joined(separator: "\n")
        #expect(fixed.contains("8.0% a year (the sanction's rate), EMI"))
        #expect(!fixed.contains("sanctioned at") && !fixed.contains("last checked"))
    }
}

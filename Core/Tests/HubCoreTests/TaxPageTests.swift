import Foundation
import Testing
@testable import HubCore

// What the "Tax this year" screen works out from the record. Every name and figure here is invented.
//
// The record below, worked by hand for 2026-27: salary 24,00,000 (tax 3,12,000, which payroll cuts);
// slab-rate income beside it 1,09,000, so slab tax 3,32,700; short-term gains 30,000 at 20% = 6,000;
// long-term 2,05,000, of which 80,000 at 12.5% = 10,000; cess 4% of 3,48,700 = 13,948; total 3,62,648.
// Less 3,12,000 by payroll and 10,000 advance tax leaves 40,648. Advance tax is on 50,648, of which
// 75% (37,986) was due by 15 Dec, so 27,986 is overdue on 25 Dec.

private let today = "2026-12-25"

private func from(_ kind: TaxDocumentKind, on day: String = "2026-12-01") -> TaxSource {
    TaxSource(kind: .document(kind), importedOn: day)
}

private let typed = TaxSource(kind: .manual, importedOn: "2026-12-01")

private func line(_ id: String, _ kind: TaxLineKind, _ label: String, _ entries: [(String, Double)], through: String? = nil,
                  expectedMore: Double? = nil, source: TaxSource) -> TaxIncomeLine {
    TaxIncomeLine(id: id, kind: kind, label: label, entries: entries.map { TaxDatedAmount(date: $0.0, amount: $0.1) },
                  through: through, expectedMore: expectedMore, source: source)
}

private func document(_ id: String, _ kind: TaxDocumentKind, to: String?, on day: String = "2026-12-01") -> TaxDocumentRecord {
    TaxDocumentRecord(id: id, kind: kind, title: "Example \(id)", periodTo: to, importedOn: day)
}

private let record = TaxYearRecord(
    year: "2026-27",
    salary: TaxSalary(taxableIncome: 2_400_000, taxForYear: 312_000, taxCutToDate: 208_000, asOfMonth: "2026-11",
                      source: from(.payrollStatement)),
    lines: [
        line("bank:example:4321:savingsInterest", .savingsInterest, "Example Bank savings ending 4321",
             [("2026-06-30", 6_000), ("2026-09-30", 7_000)], through: "2026-11-30", expectedMore: 9_000,
             source: from(.bankStatement)),
        line("bank:example:deposit", .depositInterest, "Example Bank deposit", [("2026-09-30", 40_000)],
             expectedMore: 20_000, source: from(.bankStatement)),
        line("ais:dividend:example", .dividend, "Example Company Limited", [("2026-08-12", 12_000)],
             source: from(.annualInformationStatement)),
        line("broker:example:short", .equityShortTerm, "Example Broker, short-term", [("2026-11-30", 30_000)],
             source: from(.brokerGains)),
        line("broker:example:long", .equityLongTerm, "Example Broker, long-term", [("2026-11-30", 205_000)],
             source: from(.brokerGains)),
        line("hand:line-1", .otherInterest, "Example savings certificate", [("2026-10-01", 15_000)], source: typed),
    ],
    payments: [TaxPayment(id: "ais:advance:2026-09-14", kind: .advanceTax, date: "2026-09-14", amount: 10_000,
                          source: from(.annualInformationStatement))],
    documents: [
        document("payrollStatement", .payrollStatement, to: "2026-11-30"),
        document("annualInformationStatement", .annualInformationStatement, to: "2026-09-30"),
        document("bankStatement:example:4321", .bankStatement, to: "2026-11-30"),
    ])

private func estimate(_ record: TaxYearRecord) -> TaxEstimate {
    TaxEngine.estimate(record, rules: TaxRules.year("2026-27"), today: today)
}

private func row(_ record: TaxYearRecord, _ item: TaxPageItem) -> TaxPageRow? {
    TaxPage.rows(record).first { $0.item == item }
}

@Suite("Tax page: rows, freshness and the split")
struct TaxPageRowTests {
    @Test("the fixture gives the figures worked above")
    func fixture() {
        let result = estimate(record)
        #expect(result.totalTax.rounded() == 362_648)
        #expect(result.leftToPay.rounded() == 40_648)
        #expect(result.nextAction == TaxNextAction(amount: result.instalments[2].amountDue - 10_000, timing: .overdue(since: "2026-12-15")))
        #expect(result.nextAction?.amount.rounded() == 27_986)
    }

    @Test("the tax year of a day")
    func taxYear() {
        #expect(TaxPage.taxYear(containing: "2026-04-01") == "2026-27")
        #expect(TaxPage.taxYear(containing: "2027-03-31") == "2026-27")
        #expect(TaxPage.taxYear(containing: "2026-03-31") == "2025-26")
        #expect(TaxPage.taxYear(containing: "2099-05-01") == "2099-00")
        #expect(TaxPage.taxYear(containing: "soon") == nil)
    }

    @Test("the oldest as-of among the files, counting only the newest payslip")
    func freshness() {
        #expect(TaxPage.oldestAsOf(record) == "2026-09-30")
        var next = record
        next.documents = [document("payslip:2026-04", .payslip, to: "2026-04-30"), document("payslip:2026-11", .payslip, to: "2026-11-30"),
                          document("brokerGains", .brokerGains, to: nil, on: "2026-12-20")]
        #expect(TaxPage.oldestAsOf(next) == "2026-11-30")
        next.documents = []
        #expect(TaxPage.oldestAsOf(next) == nil)
        #expect(!TaxPage.isEmpty(record))
        #expect(TaxPage.isEmpty(TaxYearRecord(year: "2026-27")))
    }

    @Test("every stored figure other than salary is a row, with its source and date")
    func rows() throws {
        var full = record
        full.payslips = [TaxPayslip(month: "2026-11", netPay: 160_000, incomeTax: 26_000, source: from(.payslip))]
        let rows = TaxPage.rows(full)
        #expect(rows.count == 8)
        #expect(Set(rows.map(\.id)).count == 8)

        let savings = try #require(row(full, .line("bank:example:4321:savingsInterest")))
        #expect(savings.title == "Example Bank savings ending 4321")
        #expect(savings.detail == "Savings interest · Bank statement · up to 30 Nov 2026 · ₹9,000 more expected by March")
        #expect(savings.amount == 13_000)
        #expect(!savings.canDelete && !savings.canUseFileFigure)
        #expect(savings.spoken == "Example Bank savings ending 4321, " + savings.detail + ", 13,000 rupees")

        let hand = try #require(row(full, .line("hand:line-1")))
        #expect(hand.detail == "Other interest · Typed by hand · 1 Oct 2026")
        #expect(hand.canDelete && !hand.canUseFileFigure)

        let payment = try #require(row(full, .payment("ais:advance:2026-09-14")))
        #expect(payment.title == "Advance tax paid")
        #expect(payment.detail == "AIS · 14 Sep 2026")
        #expect(payment.amount == 10_000)

        let payslip = try #require(row(full, .payslip("2026-11")))
        #expect(payslip.title == "Payslip, Nov 2026")
        #expect(payslip.detail == "Tax cut from pay · Payslip · Nov 2026 · net pay ₹1,60,000")
        #expect(payslip.amount == 26_000)
    }

    @Test("the split reconciles to what is left, and names foreign tax apart")
    func split() {
        var next = record
        next.lines.append(line("ais:foreign", .foreignDividend, "Example Inc", [("2026-07-01", 1_000)],
                               source: from(.consolidatedTaxReport)))
        next.payments.append(TaxPayment(id: "tax:foreign", kind: .foreignTax, date: "2026-07-01", amount: 100,
                                        source: from(.consolidatedTaxReport)))
        let result = estimate(next)
        let rows = TaxPage.splitRows(next, result)
        func amount(_ id: String) -> Double? { rows.first { $0.id == id }?.amount }
        #expect(rows.map(\.id) == ["salary", "other", "expected", "shortGains", "longGains", "totalIncome", "slabTax", "gainsTax",
                                   "cess", "totalTax", "payroll", "advance", "foreign", "left"])
        #expect(amount("salary") == 2_400_000)
        #expect(amount("payroll") == 312_000)
        #expect(amount("advance") == 10_000)
        #expect(amount("foreign") == 100)
        #expect(abs((amount("totalTax") ?? 0) - 312_000 - 10_000 - 100 - (amount("left") ?? 0)) < 0.001)
        #expect(rows.first { $0.id == "longGains" }?.detail == "The first ₹1,25,000 of these is not taxed")
        #expect(rows.first { $0.id == "payroll" }?.less == true)
    }

    @Test("a year with more paid than owed ends in a refund")
    func refund() {
        var next = record
        next.payments[0].amount = 100_000
        let rows = TaxPage.splitRows(next, estimate(next))
        #expect(rows.last?.id == "refund")
        #expect(rows.last?.amount.rounded() == 49_352)
    }
}

@Suite("Tax page: changing a figure by hand")
struct TaxPageEditTests {
    @Test("a new figure is added as typed by hand, and deleting it restores the estimate")
    func addAndDelete() throws {
        var draft = TaxLineDraft(year: "2026-27", today: today)
        #expect(draft.problem(year: "2026-27") == "Say who paid it.")
        draft.label = "  Example Post Office "
        #expect(draft.problem(year: "2026-27") == "Enter the amount.")
        draft.amount = 0
        #expect(draft.problem(year: "2026-27") == "Enter the amount.")
        draft.amount = 10_000
        #expect(draft.date == today)
        #expect(draft.problem(year: "2026-27") == nil)

        let added = draft.applied(to: record, today: today)
        let new = try #require(added.lines.last)
        #expect(new.id == "hand:line-2" && new.label == "Example Post Office")
        #expect(new.source == TaxSource(kind: .manual, importedOn: today))
        #expect(estimate(added).leftToPay.rounded() == 43_768)
        try added.validate()
        #expect(added.removingFigure(.line("hand:line-2")) == record)
    }

    @Test("a date outside the tax year is refused, and a new figure's date is held inside it")
    func dates() {
        var draft = TaxLineDraft(year: "2026-27", today: "2027-06-01")
        #expect(draft.date == "2027-03-31")
        draft.label = "Example"
        draft.amount = 5
        draft.date = "2027-04-01"
        #expect(draft.problem(year: "2026-27") == "Pick a date from 1 Apr 2026 to 31 Mar 2027.")
    }

    @Test("saving an unchanged figure does not mark it as edited by hand")
    func unchanged() throws {
        for item in record.lines {
            let draft = TaxLineDraft(item, year: "2026-27", today: today)
            #expect(draft.applied(to: record, today: today) == record, "\(item.id)")
        }
        let payment = TaxPaymentDraft(record.payments[0])
        #expect(payment.applied(to: record, today: today) == record)
        let salary = TaxSalaryDraft(record.salary, year: "2026-27", today: today)
        #expect(salary.applied(to: record, today: today) == record)
    }

    @Test("a corrected file figure is marked, survives an import, and can go back to the file's")
    func editFileLine() throws {
        let id = "bank:example:4321:savingsInterest"
        let item = try #require(record.lines.first { $0.id == id })
        var draft = TaxLineDraft(item, year: "2026-27", today: today)
        #expect(draft.amount == 13_000 && draft.date == "2026-09-30" && draft.expectedMore == 9_000)
        draft.amount = 14_000
        let edited = draft.applied(to: record, today: today)
        let line = try #require(edited.lines.first { $0.id == id })
        #expect(line.entries == [TaxDatedAmount(date: "2026-09-30", amount: 14_000)])
        #expect(line.source.kind == .manual && line.expectedMore == 9_000 && line.through == nil)
        #expect(line.label == item.label && line.kind == item.kind)

        let shown = try #require(row(edited, .line(id)))
        #expect(shown.detail == "Savings interest · Edited by hand · 30 Sep 2026 · ₹9,000 more expected by March")
        #expect(shown.canUseFileFigure && !shown.canDelete)

        let merged = edited.merging(TaxImport(document: document("bankStatement:example:4321", .bankStatement, to: "2026-12-20"),
                                              periodFrom: "2026-04-01", lines: [item])).record
        #expect(merged.lines.first { $0.id == id }?.amount == 14_000)

        // The record keeps no copy of the file's figure: going back takes the hand figure away, and the
        // next import of the file brings its own back.
        let back = edited.removingFigure(.line(id))
        #expect(!back.lines.contains { $0.id == id })
        let again = back.merging(TaxImport(document: document("bankStatement:example:4321", .bankStatement, to: "2026-12-20"),
                                           periodFrom: "2026-04-01", lines: [item])).record
        #expect(again.lines.first { $0.id == id } == item)
    }

    @Test("a note alone keeps the dated entries but still makes the figure the owner's")
    func noteOnly() throws {
        var draft = TaxLineDraft(record.lines[0], year: "2026-27", today: today)
        draft.note = "Checked against the passbook"
        let line = try #require(draft.applied(to: record, today: today).lines.first)
        #expect(line.entries == record.lines[0].entries && line.through == record.lines[0].through)
        #expect(line.source.kind == .manual && line.note == "Checked against the passbook")
    }

    @Test("a loss is entered as a loss, only for gains")
    func loss() throws {
        var draft = TaxLineDraft(year: "2026-27", today: today)
        draft.kind = .equityShortTerm
        draft.label = "Example Broker"
        draft.amount = 4_000
        draft.isLoss = true
        let added = draft.applied(to: record, today: today)
        #expect(added.lines.last?.amount == -4_000)
        let again = TaxLineDraft(try #require(added.lines.last), year: "2026-27", today: today)
        #expect(again.isLoss && again.amount == 4_000)
        draft.kind = .dividend
        #expect(draft.applied(to: record, today: today).lines.last?.amount == 4_000)
    }

    @Test("a tax payment can be added, corrected and deleted")
    func payments() throws {
        var draft = TaxPaymentDraft(year: "2026-27", today: today)
        #expect(draft.kind == .advanceTax && draft.date == today)
        #expect(draft.problem(year: "2026-27") == "Enter the amount.")
        draft.amount = 20_000
        #expect(draft.problem(year: "2026-27") == nil)
        let added = draft.applied(to: record, today: today)
        #expect(added.payments.map(\.id) == ["ais:advance:2026-09-14", "hand:payment-1"])
        #expect(estimate(added).leftToPay.rounded() == 20_648)
        #expect(row(added, .payment("hand:payment-1"))?.canDelete == true)
        #expect(added.removingFigure(.payment("hand:payment-1")) == record)

        draft.date = "2027-04-02"
        #expect(draft.problem(year: "2026-27") != nil)
        draft.kind = .selfAssessment
        #expect(draft.problem(year: "2026-27") == nil, "a year's tax is paid this way after it ends")
        draft.date = "2026-03-30"
        #expect(draft.problem(year: "2026-27") != nil)

        var correction = TaxPaymentDraft(record.payments[0])
        correction.amount = 11_000
        let edited = correction.applied(to: record, today: today)
        #expect(edited.payments[0].amount == 11_000 && edited.payments[0].source.kind == .manual)
        #expect(row(edited, .payment("ais:advance:2026-09-14"))?.detail == "Edited by hand · 14 Sep 2026")
        #expect(row(edited, .payment("ais:advance:2026-09-14"))?.canUseFileFigure == true)
    }

    @Test("salary can be typed, corrected and put back to the statement's")
    func salary() throws {
        var fresh = TaxSalaryDraft(nil, year: "2026-27", today: today)
        #expect(fresh.asOfMonth == "2026-12")
        #expect(fresh.problem(year: "2026-27") == "Enter the taxable income.")
        fresh.taxableIncome = 1_000_000
        #expect(fresh.problem(year: "2026-27") == "Enter the tax for the year.")
        fresh.taxForYear = 0
        #expect(fresh.problem(year: "2026-27") == "Enter the tax cut so far.")
        fresh.taxCutToDate = 0
        #expect(fresh.problem(year: "2026-27") == nil)
        let typedIn = fresh.applied(to: TaxYearRecord(year: "2026-27"), today: today)
        #expect(typedIn.salary?.source.kind == .manual)
        #expect(TaxPage.salaryOrigin(typedIn) == "Typed by hand")
        #expect(!TaxPage.salaryCanUseFileFigure(typedIn))

        var correction = TaxSalaryDraft(record.salary, year: "2026-27", today: today)
        correction.taxCutToDate = 210_000
        let edited = correction.applied(to: record, today: today)
        #expect(edited.salary?.taxCutToDate == 210_000)
        #expect(TaxPage.salaryOrigin(record) == "Payroll statement")
        #expect(TaxPage.salaryOrigin(edited) == "Edited by hand")
        #expect(TaxPage.salaryCanUseFileFigure(edited))
        #expect(edited.removingFigure(.salary).salary == nil)
        #expect(TaxPage.months(of: "2026-27").first == "2026-04")
        #expect(TaxPage.months(of: "2026-27").last == "2027-03")
    }

    @Test("a payslip can be corrected")
    func payslip() throws {
        var full = record
        full.payslips = [TaxPayslip(month: "2026-11", netPay: 160_000, incomeTax: 26_000, source: from(.payslip))]
        var draft = TaxPayslipDraft(full.payslips[0])
        #expect(draft.applied(to: full, today: today) == full)
        draft.incomeTax = 26_500
        let edited = draft.applied(to: full, today: today)
        #expect(edited.payslips[0].incomeTax == 26_500 && edited.payslips[0].source.kind == .manual)
        #expect(row(edited, .payslip("2026-11"))?.canUseFileFigure == true)
        #expect(edited.removingFigure(.payslip("2026-11")).payslips.isEmpty)
    }
}

private func advance(_ id: String, _ date: String, _ amount: Double? = nil, status: RoadmapStatus = .planned,
                     kind: RoadmapKind = .tax) -> RoadmapEvent {
    RoadmapEvent(id: id, date: date, title: "Example advance tax", kind: kind, direction: .outflow, amount: amount, status: status)
}

private func roadmap(_ events: [RoadmapEvent]) -> FinanceRoadmap { FinanceRoadmap(asOf: "2026-12-01", events: events) }

@Suite("Tax page: the advance tax reminder offer")
struct TaxPageAdvanceTests {
    @Test("a March reminder takes everything still to pay")
    func march() throws {
        let plan = roadmap([advance("adv-tax-mar", "2027-03-15", 30_000, status: .toConfirm)])
        let offer = try #require(TaxPage.advanceOffer(record, roadmap: plan, today: today))
        #expect(offer.eventID == "adv-tax-mar" && offer.current == 30_000 && offer.amount == 40_648)
        let next = TaxPage.applying(offer, to: plan)
        #expect(next.events[0].amount == 40_648 && next.events[0].status == .toConfirm)
        #expect(TaxPage.advanceOffer(record, roadmap: next, today: today) == nil, "nothing to offer once it matches")
    }

    @Test("an open reminder for the overdue instalment takes what is overdue")
    func overdue() throws {
        let plan = roadmap([advance("adv-tax-sep", "2026-09-15", 5_000), advance("adv-tax-dec", "2026-12-12"),
                            advance("adv-tax-mar", "2027-03-15")])
        let offer = try #require(TaxPage.advanceOffer(record, roadmap: plan, today: today))
        #expect(offer.eventID == "adv-tax-dec" && offer.amount == 27_986, "not the older September one")
        #expect(offer.current == nil)
    }

    @Test("only an unpaid advance tax reminder of this year is offered")
    func candidates() {
        let none = [
            [advance("adv-tax-mar", "2027-03-15", status: .done)],
            [advance("adv-tax-mar", "2027-03-15", status: .skipped)],
            [advance("e-tax-mar", "2027-03-15")],
            [advance("adv-tax-mar", "2027-03-15", kind: .bill)],
            [advance("adv-tax-mar", "2028-03-15")],
            [advance("adv-tax-sep", "2026-09-15")],
        ]
        for events in none {
            #expect(TaxPage.advanceOffer(record, roadmap: roadmap(events), today: today) == nil, "\(events[0].id) \(events[0].date)")
        }
        #expect(TaxPage.advanceOffer(record, roadmap: nil, today: today) == nil)
    }

    @Test("nothing is offered when no advance tax is due")
    func noAdvance() {
        var small = record
        small.lines = []
        small.payments = []
        #expect(TaxPage.advanceOffer(small, roadmap: roadmap([advance("adv-tax-mar", "2027-03-15", 30_000)]), today: today) == nil)
    }

    @Test("a save matters only when it moves the figure")
    func changed() {
        let plan = roadmap([advance("adv-tax-mar", "2027-03-15", 30_000)])
        var note = record
        note.lines[0].note = "Checked"
        #expect(!TaxPage.advanceFigureChanged(from: record, to: note, roadmap: plan, today: today))
        var more = record
        more.lines[5].entries[0].amount = 25_000
        #expect(TaxPage.advanceFigureChanged(from: record, to: more, roadmap: plan, today: today))
        #expect(!TaxPage.advanceFigureChanged(from: record, to: more, roadmap: nil, today: today))
    }
}

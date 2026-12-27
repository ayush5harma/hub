import Foundation
import Testing
@testable import HubCore

// From read documents to a previewable plan: the rules that make the figures right, each on a case worked by
// hand. Every name, account and amount is invented.

private let today = "2026-12-26"
private let empty = TaxYearRecord(year: "2026-27")

private func dated(_ values: [(String, Double)]) -> [BankDatedAmount] {
    values.map { BankDatedAmount(date: $0.0, amount: $0.1) }
}

private func bank(_ name: BankName = .sbi, last4: String = "2345", from: String = "2026-04-01", to: String = "2026-12-25",
                  balance: Double = 40_000, savings: [(String, Double)] = [], deposit: [(String, Double)] = [],
                  tax: [(String, Double)] = [], dividends: [(String, Double)] = [], withheld: [(String, Double)] = [],
                  statement: SavingsStatement? = nil) -> ImportedDocument {
    .bankStatement(BankStatementSummary(
        bank: name, accountLast4: last4, periodFrom: from, periodTo: to, closingBalance: balance,
        savingsInterest: dated(savings), depositInterest: dated(deposit), taxPayments: dated(tax),
        dividends: dated(dividends), rows: 1, depositTaxWithheld: dated(withheld), savingsStatement: statement))
}

private func ais(year: String = "2026-27", salary: [AnnualInformationStatement.Deduction] = [],
                 dividends: [AnnualInformationStatement.Deduction] = [],
                 savings: [(String, Double)] = [], deposit: [(String, Double)] = [], other: [(String, Double)] = [],
                 payments: [AnnualInformationStatement.Payment] = [],
                 notCounted: [AnnualInformationStatement.Payment] = [],
                 property: [AnnualInformationStatement.PropertyTax] = []) -> ImportedDocument {
    func amounts(_ list: [(String, Double)]) -> [TaxDocumentAmount] { list.map { TaxDocumentAmount(source: $0.0, amount: $0.1) } }
    return .annualInformationStatement(AnnualInformationStatement(
        taxYear: year, salary: salary, dividends: dividends, savingsInterest: amounts(savings),
        depositInterest: amounts(deposit), otherInterest: amounts(other), payments: payments,
        paymentsNotCounted: notCounted, paymentParts: 1, propertyTax: property))
}

private func deduction(_ source: String, _ amount: Double, tax: Double = 0) -> AnnualInformationStatement.Deduction {
    AnnualInformationStatement.Deduction(code: "TDS-000", source: source, amount: amount, taxDeducted: tax, entries: [])
}

private func challan(_ head: AnnualInformationStatement.Payment.MinorHead, _ total: Double, _ date: String,
                     year: String = "2026-27") -> AnnualInformationStatement.Payment {
    AnnualInformationStatement.Payment(minorHead: head, total: total, date: date, financialYear: year)
}

private func property(_ side: AnnualInformationStatement.PropertyTax.Side,
                      _ record: AnnualInformationStatement.PropertyTax.Record, _ tax: Double,
                      _ date: String) -> AnnualInformationStatement.PropertyTax {
    AnnualInformationStatement.PropertyTax(side: side, reportedIn: record, source: "Example", tax: tax, date: date)
}

private func instrument(_ name: String, _ kind: BrokerInstrumentClass, _ sales: [(String, Double)]) -> BrokerInstrumentGain {
    BrokerInstrumentGain(name: name, isin: "INE000A00001", instrumentClass: kind, sales: dated(sales))
}

private func groww(to: String = "2026-12-24", goldClass: BrokerInstrumentClass = .other, dividends: Double = 1_500.5,
                   intraday: [(String, Double)] = [("2026-05-03", 50), ("2026-06-01", -20)]) -> ImportedDocument {
    .growwGains(GrowwCapitalGains(
        periodFrom: "2026-04-01", periodTo: to,
        shortTerm: [instrument("Example Foods", .equity, [("2026-10-19", 4_000), ("2026-11-21", 432.10)]),
                    instrument("Example Gold ETF", goldClass, [("2026-10-20", 1_000)])],
        longTerm: [instrument("Example Motors", .equity, [("2026-09-01", 12_000)]),
                   instrument("Example Liquid Fund", .other, [("2026-09-02", 345.60)])],
        buybackShortTerm: [instrument("Example Buyer", .equity, [("2026-08-01", 100)])], buybackLongTerm: [],
        intraday: dated(intraday), dividends: dividends, rows: 8))
}

private func indmoney(year: String = "2026-27") -> ImportedDocument {
    .indmoneyTaxReport(INDmoneyTaxReport(
        taxYear: year, equityShortTerm: -10_000, otherShortTerm: 500, equityLongTerm: 60_000, otherLongTerm: 150,
        indianStockDividends: 120, mutualFundDividends: 30,
        usDividends: dated([("2026-06-12", 102.12), ("2026-09-15", 2_398.63)]),
        usTaxWithheld: dated([("2026-06-12", 25.53), ("2026-09-15", 599.66)])))
}

private func plan(_ document: ImportedDocument, on record: TaxYearRecord = empty, importedOn: String = today,
                  accounts: [BankAccount] = [], held: [HeldMoney] = []) -> ImportPlan {
    ImportPlanner.plan(document, fileName: "example.file", importedOn: importedOn, record: record, accounts: accounts,
                       heldMoney: held)
}

/// What Apply does.
private func apply(_ plan: ImportPlan, to record: TaxYearRecord = empty) -> TaxYearRecord {
    record.merging(plan.taxImport).record
}

private func line(_ record: TaxYearRecord, _ id: String) -> TaxIncomeLine? { record.lines.first { $0.id == id } }

private func row(_ plan: ImportPlan, _ label: String) -> ImportPreviewRow? { plan.rows.first { $0.label.contains(label) } }

private func checks(_ plan: ImportPlan, _ text: String) -> [ImportCrossCheck] {
    plan.crossChecks.filter { $0.label.contains(text) || $0.reason.contains(text) }
}

private func total(_ record: TaxYearRecord, _ kinds: TaxLineKind...) -> Double {
    record.lines.filter { kinds.contains($0.kind) }.reduce(0) { $0 + $1.amount(in: record.year) }
}

private let sbiSavings = "bankStatement:sbi:2345:savingsInterest"

@Suite("Import plan: salary")
struct ImportPlanSalaryTests {
    private let statement = ImportedDocument.payrollStatement(PayrollTaxStatement(
        taxYear: "2026-27", asOfMonth: "2026-11", regime: .new, taxableIncome: 2_000_000, totalTax: 208_000,
        taxPaidToDate: 138_664))

    @Test("The payroll statement gives the salary, and a newer one changes it")
    func payroll() {
        let first = plan(statement)
        #expect(first.rows.map(\.amount) == [2_000_000, 208_000, 138_664])
        #expect(first.rows.allSatisfy { $0.state == .new })
        let record = apply(first)
        #expect(record.salary == TaxSalary(taxableIncome: 2_000_000, taxForYear: 208_000, taxCutToDate: 138_664,
                                           asOfMonth: "2026-11",
                                           source: TaxSource(kind: .document(.payrollStatement), importedOn: today)))
        #expect(plan(statement, on: record).rows.allSatisfy { $0.state == .unchanged })

        let newer = plan(.payrollStatement(PayrollTaxStatement(
            taxYear: "2026-27", asOfMonth: "2026-12", regime: .new, taxableIncome: 2_000_000, totalTax: 208_000,
            taxPaidToDate: 156_000)), on: record)
        #expect(row(newer, "so far")?.state == .changed(old: 138_664, new: 156_000))
    }

    @Test("Figures entered by hand stay, and the rows say so")
    func byHand() {
        var record = empty
        record.salary = TaxSalary(taxableIncome: 1, taxForYear: 0, taxCutToDate: 0, asOfMonth: "2026-10",
                                  source: TaxSource(kind: .manual, importedOn: today))
        let planned = plan(statement, on: record)
        #expect(planned.rows.count == 3)
        #expect(planned.rows.allSatisfy { if case .notCounted = $0.state { true } else { false } })
        #expect(apply(planned, to: record).salary == record.salary)
    }

    @Test("Payroll's tax that the rules do not give, and the old regime, are pointed out")
    func doubts() {
        let odd = plan(.payrollStatement(PayrollTaxStatement(
            taxYear: "2026-27", asOfMonth: "2026-11", regime: .old, taxableIncome: 2_000_000, totalTax: 1,
            taxPaidToDate: 0, payrollDiffers: true)))
        #expect(odd.crossChecks.filter(\.isWarning).count == 2)
    }

    @Test("A payslip adds its month's tax")
    func payslip() {
        let planned = plan(.payslip(Payslip(month: "2026-11", incomeTax: 17_334, totalEarnings: 180_000,
                                            totalDeductions: 19_334, netPay: 160_666)))
        #expect(planned.rows.map(\.amount) == [17_334])
        #expect(planned.rows.first?.state == .new)
        #expect(apply(planned).payslips.map(\.netPay) == [160_666])
    }
}

@Suite("Import plan: bank statements and the AIS")
struct ImportPlanInterestTests {
    private let statement = bank(savings: [("2026-09-30", 920)], deposit: [("2026-06-30", 1_764)])

    @Test("A line's id is its source and account, and a newer statement updates the same line")
    func stableIDs() {
        let first = plan(statement)
        let record = apply(first)
        #expect(Set(record.lines.map(\.id)) == [sbiSavings, "bankStatement:sbi:2345:depositInterest"])
        #expect(first.rows.allSatisfy { $0.state == .new })

        let newer = plan(bank(to: "2026-12-31", savings: [("2026-09-30", 920), ("2026-12-31", 80)],
                              deposit: [("2026-06-30", 1_764)]), on: record)
        #expect(row(newer, "savings")?.state == .changed(old: 920, new: 1_000))
        #expect(row(newer, "deposit")?.state == .unchanged)
        #expect(apply(newer, to: record).lines.count == 2)
    }

    @Test("Interest still to come is the last quarter's daily average over the days left")
    func expected() {
        // 920 in the 92 days to 25 December is 10 a day; 96 days remain to 31 March.
        #expect(line(apply(plan(statement)), sbiSavings)?.expectedMore == 960)
        #expect(line(apply(plan(statement)), sbiSavings)?.through == "2026-12-25")
    }

    @Test("Entries of the year before are left out, and the statement runs no further than the year")
    func yearOnly() {
        let record = apply(plan(bank(from: "2025-12-01", savings: [("2025-12-31", 77), ("2026-06-30", 100)])))
        #expect(line(record, sbiSavings)?.entries == [TaxDatedAmount(date: "2026-06-30", amount: 100)])
    }

    @Test("Tax IndusInd kept back is a credit, and the line stays gross")
    func withheld() {
        let planned = plan(bank(.indusInd, deposit: [("2026-09-12", 1_764)], withheld: [("2026-09-12", 176)]))
        let record = apply(planned)
        #expect(total(record, .depositInterest) == 1_764)
        #expect(record.payments.map(\.kind) == [.taxDeductedElsewhere])
        #expect(record.payments.map(\.amount) == [176])
        #expect(row(planned, "deducted")?.state == .new)
        #expect(apply(plan(bank(.indusInd, deposit: [("2026-09-12", 1_764)], withheld: [("2026-09-12", 176)]), on: record),
                      to: record).payments.count == 1)
    }

    @Test("AIS interest from a bank whose statement is in is only a check, with a warning when it is higher")
    func aisAfterStatement() {
        let record = apply(plan(statement))
        let lower = plan(ais(savings: [("STATE BANK OF INDIA", 900)]), on: record)
        #expect(apply(lower, to: record).lines == record.lines)
        #expect(checks(lower, "SBI").map(\.isWarning) == [false])
        #expect(checks(lower, "SBI").map(\.amount) == [900])

        let higher = plan(ais(savings: [("STATE BANK OF INDIA", 5_000)]), on: record)
        #expect(checks(higher, "SBI").map(\.isWarning) == [true])
    }

    @Test("Interest from a payer with no statement is counted, on the last day of the year")
    func aisOnly() {
        let planned = plan(ais(savings: [("EXAMPLE BANK LIMITED", 1_234)], deposit: [("EXAMPLE POST OFFICE", 24_000)],
                               other: [("Example Finance", 55)]))
        let record = apply(planned)
        #expect(record.lines.map(\.id).sorted() == ["annualInformationStatement:interest:depositInterest:EXAMPLEPOSTOFFICE",
                                                    "annualInformationStatement:interest:otherInterest:EXAMPLEFINANCE",
                                                    "annualInformationStatement:interest:savingsInterest:EXAMPLEBANKLIMITED"])
        #expect(record.lines.allSatisfy { $0.entries.map(\.date) == ["2027-03-31"] && $0.through == nil })
        #expect(total(record, .savingsInterest, .depositInterest, .otherInterest) == 25_289)
        // A later AIS that no longer lists a payer takes its line out.
        let later = plan(ais(deposit: [("EXAMPLE POST OFFICE", 25_000)]), on: record)
        #expect(apply(later, to: record).lines.map(\.kind) == [.depositInterest])
        #expect(row(later, "EXAMPLE POST OFFICE")?.state == .changed(old: 24_000, new: 25_000))
    }

    @Test("A statement arriving after the AIS takes over that bank's interest, so it is never counted twice")
    func statementAfterAIS() {
        let first = apply(plan(ais(savings: [("STATE BANK OF INDIA", 5_000), ("IDFC FIRST BANK LIMITED", 70)])))
        let planned = plan(statement, on: first)
        let record = apply(planned, to: first)
        #expect(total(record, .savingsInterest) == 990)
        #expect(record.lines.count == 3, "SBI's two lines and IDFC's, which has no statement yet")
        #expect(planned.rows.contains { $0.state == .changed(old: 5_000, new: 0) })
        #expect(checks(planned, "Annual Information Statement").map(\.isWarning) == [true])
    }

    @Test("Either order of files gives the same interest")
    func order() {
        let document = ais(savings: [("STATE BANK OF INDIA", 900)])
        let files = [ImportFile(fileName: "a", document: document), ImportFile(fileName: "b", document: statement)]
        for list in [files, files.reversed()] {
            let plans = ImportPlanner.plan(files: list, importedOn: today, record: empty, accounts: [])
            let record = plans.reduce(empty) { apply($1, to: $0) }
            #expect(total(record, .savingsInterest, .depositInterest) == 2_684)
            #expect(plans.map(\.fileName) == ["b", "a"], "the statement is applied first")
        }
    }
}

@Suite("Import plan: dividends and gains")
struct ImportPlanBrokerTests {
    @Test("Groww's gains are one line per term and class, intraday apart at slab rates, buybacks as equity")
    func grow() {
        let record = apply(plan(groww()))
        func amount(_ suffix: String) -> Double? { line(record, "brokerGains:groww:" + suffix)?.amount(in: "2026-27") }
        #expect(amount("equityShortTerm") == 4_532.10)
        #expect(amount("equityLongTerm") == 12_000)
        #expect(amount("otherShortTerm") == 1_000)
        #expect(amount("otherLongTerm") == 345.60)
        #expect(amount("intraday") == 30)
        #expect(amount("dividends") == 1_500.5)
        #expect(line(record, "brokerGains:groww:otherShortTerm")?.kind == .otherGains)
        #expect(line(record, "brokerGains:groww:otherLongTerm")?.kind == .otherLongTerm)
        #expect(line(record, "brokerGains:groww:intraday")?.kind == .other)
        #expect(line(record, "brokerGains:groww:dividends")?.entries.map(\.date) == ["2026-12-24"])
        #expect(record.lines.count == 6 && record.lines.allSatisfy { $0.through == "2026-12-24" })
    }

    @Test("A newer report replaces the year's figures, and a class it no longer has is taken out")
    func restated() {
        let record = apply(plan(groww()))
        let newer = plan(groww(to: "2026-12-31", goldClass: .equity), on: record)
        let next = apply(newer, to: record)
        #expect(line(next, "brokerGains:groww:otherShortTerm") == nil)
        #expect(line(next, "brokerGains:groww:equityShortTerm")?.amount(in: "2026-27") == 5_532.10)
        #expect(next.lines.count == 5)
        #expect(newer.rows.contains { $0.state == .changed(old: 1_000, new: 0) })
    }

    @Test("An older report than the one held changes nothing")
    func older() {
        let record = apply(plan(groww()))
        let planned = plan(groww(to: "2026-10-31", goldClass: .equity), on: record)
        #expect(apply(planned, to: record) == record)
        #expect(planned.rows.isEmpty && planned.crossChecks.count == 1)
    }

    @Test("An intraday loss is not set against other income")
    func intradayLoss() {
        let planned = plan(groww(intraday: [("2026-05-03", -50)]))
        #expect(line(apply(planned), "brokerGains:groww:intraday") == nil)
        #expect(checks(planned, "intraday").count == 1)
    }

    @Test("INDmoney: the classes, the non-equity long-term kind, US dividends by day and the tax withheld abroad")
    func ind() {
        let record = apply(plan(indmoney()))
        #expect(record.lines.map(\.kind).sorted { $0.rawValue < $1.rawValue }
                == [.dividend, .equityLongTerm, .equityShortTerm, .foreignDividend, .otherGains, .otherLongTerm])
        #expect(total(record, .equityShortTerm) == -10_000 && total(record, .otherLongTerm) == 150)
        #expect(total(record, .dividend) == 150)
        #expect(line(record, "consolidatedTaxReport:indmoney:foreignDividends")?.entries.map(\.date)
                == ["2026-06-12", "2026-09-15"])
        #expect(record.payments.map(\.kind) == [.foreignTax, .foreignTax])
        #expect(abs(record.payments.reduce(0) { $0 + $1.amount } - 625.19) < 0.001)
        let again = plan(indmoney(), on: record, importedOn: "2027-01-05")
        #expect(apply(again, to: record).payments.count == 2 && apply(again, to: record).lines.count == 6)
        #expect(again.rows.allSatisfy { $0.state == .unchanged })
    }

    @Test("AIS and bank dividends are only checks, with a warning when they show more than the reports count")
    func dividendChecks() {
        let record = apply(plan(groww()))
        let paper = plan(ais(dividends: [deduction("Example Company", 2_000, tax: 200)]), on: record)
        #expect(apply(paper, to: record).lines == record.lines)
        #expect(checks(paper, "Dividends in the Annual").map(\.isWarning) == [true])
        #expect(apply(paper, to: record).payments.isEmpty)
        #expect(checks(paper, "deducted").map(\.amount) == [200])

        let covered = plan(bank(dividends: [("2026-09-20", 450)]), on: record)
        #expect(apply(covered, to: record).lines == record.lines)
        #expect(checks(covered, "Dividends").map(\.isWarning) == [false])
        let more = plan(bank(dividends: [("2026-09-20", 9_000)]), on: record)
        #expect(checks(more, "Dividends").map(\.isWarning) == [true])
    }

    @Test("AIS salary is only a check")
    func salaryCheck() {
        let planned = plan(ais(salary: [deduction("Example Software", 2_400_000, tax: 312_000)]))
        #expect(apply(planned).salary == nil)
        #expect(checks(planned, "Example Software").map(\.amount) == [2_400_000])
    }
}

@Suite("Import plan: tax payments")
struct ImportPlanPaymentTests {
    private let statement = bank(tax: [("2026-09-14", 25_000)])

    private func answered(_ plan: ImportPlan, _ answer: ImportAnswer) -> ImportPlan {
        ImportPlanner.answering(plan, plan.questions[0].id, with: answer)
    }

    @Test("Money to the tax department is never counted by itself: the owner is asked")
    func asks() {
        let planned = plan(statement)
        #expect(planned.questions.map(\.answer) == [nil])
        #expect(planned.questions.first?.text.contains("14 Sep") == true)
        #expect(apply(planned).payments.isEmpty)
    }

    @Test("Only advance tax for this year makes a payment", arguments: ImportAnswer.allCases)
    func answers(_ answer: ImportAnswer) {
        let planned = answered(plan(statement), answer)
        #expect(planned.questions.map(\.answer) == [answer])
        let record = apply(planned)
        #expect(record.payments.map(\.amount) == (answer == .advanceTax ? [25_000] : []))
        #expect(record.debitNotes.map(\.answer) == [answer])
        #expect(planned.rows.contains { $0.state == .new } == (answer == .advanceTax))
    }

    @Test("The answer is remembered and can be changed, which takes the payment back out")
    func remembered() {
        let record = apply(answered(plan(statement), .advanceTax))
        let again = plan(statement, on: record)
        #expect(again.questions.map(\.answer) == [.advanceTax])
        #expect(apply(again, to: record).payments.count == 1)
        let changed = answered(again, .lastYearsReturn)
        #expect(apply(changed, to: record).payments.isEmpty)
        #expect(changed.rows.contains { $0.state == .changed(old: 25_000, new: 0) })
        let after = apply(changed, to: record)
        #expect(plan(statement, on: after).questions.map(\.answer) == [.lastYearsReturn])
    }

    @Test("Two equal payments on one day are two questions and can be two payments")
    func twice() {
        let planned = plan(bank(tax: [("2026-09-14", 500), ("2026-09-14", 500)]))
        #expect(Set(planned.questions.map(\.id)).count == 2)
        let both = planned.questions.reduce(planned) { ImportPlanner.answering($0, $1.id, with: .advanceTax) }
        #expect(apply(both).payments.map(\.amount) == [500, 500])
    }

    @Test("Two equal payments answered differently stay that way when the statement is read again")
    func twiceDiffering() {
        let debits = bank(tax: [("2026-09-14", 500), ("2026-09-14", 500)])
        let first = plan(debits)
        let record = apply(ImportPlanner.answering(ImportPlanner.answering(first, first.questions[0].id, with: .lastYearsReturn),
                                                   first.questions[1].id, with: .advanceTax))
        #expect(record.payments.map(\.amount) == [500])
        let again = plan(debits, on: record)
        #expect(again.questions.compactMap(\.answer).sorted { $0.rawValue < $1.rawValue } == [.advanceTax, .lastYearsReturn])
        #expect(apply(again, to: record).payments.map(\.amount) == [500])
        #expect(!again.rows.contains { $0.amount == 0 })
    }

    @Test("The AIS listing as this year's tax what the owner took for something else wins, and says so")
    func aisOverAnswer() {
        let record = apply(answered(plan(statement), .lastYearsReturn))
        let paper = plan(ais(payments: [challan(.advanceTax, 25_000, "2026-09-14")]), on: record)
        #expect(paper.crossChecks.contains { $0.isWarning && $0.amount == 25_000 })
        let next = apply(paper, to: record)
        #expect(next.payments.map(\.amount) == [25_000])
        #expect(next.debitNotes.map(\.answer) == [.advanceTax])
    }

    @Test("With the AIS in the batch, the question is put once, by the AIS's plan")
    func askedOnce() {
        let debit = bank(tax: [("2026-07-04", 67_970)])
        let record = apply(answered(plan(debit), .lastYearsReturn))
        let (plans, next) = batch([debit, ais(payments: [challan(.selfAssessment, 67_970, "2026-07-04")])], on: record)
        #expect(plans.map(\.questions.count) == [0, 1])
        #expect(plans[1].questions.map(\.answer) == [.lastYearsReturn])
        #expect(next.payments.isEmpty)
    }

    private func batch(_ documents: [ImportedDocument], on record: TaxYearRecord = empty) -> (plans: [ImportPlan], record: TaxYearRecord) {
        let files = documents.enumerated().map { ImportFile(fileName: "\($0.offset)", document: $0.element) }
        let plans = ImportPlanner.plan(files: files, importedOn: today, record: record, accounts: [])
        return (plans, plans.reduce(record) { apply($1, to: $0) })
    }

    @Test("The AIS in the same batch answers for advance tax, which is counted once")
    func fromAIS() {
        let (plans, record) = batch([statement, ais(payments: [challan(.advanceTax, 25_000, "2026-09-14")])])
        #expect(plans.flatMap(\.questions).isEmpty)
        #expect(record.payments.map(\.kind) == [.advanceTax])
        #expect(record.payments.map(\.amount) == [25_000])
        #expect(plans.flatMap(\.crossChecks).contains { $0.amount == 25_000 })
    }

    @Test("The AIS already in the record answers too")
    func fromRecord() {
        let first = apply(plan(ais(payments: [challan(.advanceTax, 25_000, "2026-09-14")])))
        let planned = plan(statement, on: first)
        #expect(planned.questions.isEmpty)
        #expect(apply(planned, to: first).payments.count == 1)
    }

    @Test("Tax deducted on a property purchase is never counted, whatever was said before")
    func propertyPurchase() {
        let paper = ais(property: [property(.paidByOwner, .deduction, 55_000, "2026-10-28"),
                                   property(.paidByOwner, .challan, 55_000, "2026-10-28")])
        let debit = bank(tax: [("2026-10-28", 55_000)])
        let (plans, record) = batch([debit, paper])
        #expect(plans.flatMap(\.questions).isEmpty && record.payments.isEmpty)
        // One payment, though the AIS lists it twice.
        #expect(plans.flatMap(\.crossChecks).filter { $0.label.contains("property purchase") }.map(\.amount) == [55_000])

        let wrong = apply(answered(plan(debit), .advanceTax))
        #expect(wrong.payments.count == 1)
        let fixed = plan(paper, on: wrong)
        #expect(apply(fixed, to: wrong).payments.isEmpty)
        #expect(fixed.rows.contains { $0.state == .changed(old: 55_000, new: 0) })
        #expect(plan(debit, on: apply(fixed, to: wrong)).questions.isEmpty)
    }

    @Test("Self-assessment paid in the early months is taken as last year's unless the owner says otherwise")
    func lastYear() {
        let paper = ais(payments: [challan(.selfAssessment, 67_970, "2026-07-04")])
        let debit = bank(tax: [("2026-07-04", 67_970)])
        let (plans, record) = batch([paper, debit])
        #expect(record.payments.isEmpty)
        let questions = plans.flatMap(\.questions)
        #expect(questions.map(\.answer) == [.lastYearsReturn])
        let paperPlan = plans.first { !$0.questions.isEmpty }!
        let said = answered(paperPlan, .advanceTax)
        #expect(apply(said).payments.map(\.amount) == [67_970])
        // Having said so, he is not overruled by the next AIS.
        let next = apply(said)
        #expect(apply(plan(paper, on: next), to: next).payments.count == 1)
    }

    @Test("A challan of another tax year is not counted unless the owner says so")
    func otherYear() {
        let planned = plan(ais(notCounted: [challan(.selfAssessment, 11_000, "2026-06-10", year: "2025-26")]))
        #expect(apply(planned).payments.isEmpty)
        #expect(planned.questions.map(\.answer) == [.lastYearsReturn])
        #expect(checks(planned, "2025-26").count == 1)
    }

    @Test("Self-assessment paid later in the year counts")
    func selfAssessment() {
        let record = apply(plan(ais(payments: [challan(.selfAssessment, 5_000, "2027-03-01")])))
        #expect(record.payments.map(\.kind) == [.selfAssessment])
    }

    @Test("A buyer's deduction from the owner is shown and not counted")
    func buyer() {
        let planned = plan(ais(property: [property(.deductedFromOwner, .deduction, 40_000, "2026-08-01")]))
        #expect(apply(planned).payments.isEmpty)
        #expect(checks(planned, "buyer").map(\.isWarning) == [true])
    }

    @Test("Money sent outside the year is not asked about")
    func outsideYear() {
        let planned = plan(bank(from: "2025-12-01", tax: [("2026-01-15", 900)]))
        #expect(planned.questions.isEmpty)
        #expect(planned.crossChecks.map(\.amount) == [900])
    }
}

@Suite("Import plan: what Apply would save is valid")
struct ImportPlanValidityTests {
    @Test("Tax given back abroad is pointed out, not saved as a payment below nothing")
    func negativeWithholding() throws {
        let planned = plan(.indmoneyTaxReport(INDmoneyTaxReport(
            taxYear: "2026-27", equityShortTerm: 0, otherShortTerm: 0, equityLongTerm: 0, otherLongTerm: 0,
            indianStockDividends: 0, mutualFundDividends: 0, usDividends: dated([("2026-06-12", 100)]),
            usTaxWithheld: dated([("2026-06-12", 25), ("2026-07-01", -5)]))))
        let record = apply(planned)
        try record.validate()
        #expect(record.payments.map(\.amount) == [25])
        #expect(planned.crossChecks.map(\.isWarning) == [true])
        #expect(planned.crossChecks.map(\.amount) == [-5])
    }

    @Test("Every kind of file leaves a record that passes validation")
    func everyKind() throws {
        let documents: [ImportedDocument] = [
            groww(), indmoney(), bank(savings: [("2026-09-30", 920)], tax: [("2026-09-14", 500)]),
            bank(.indusInd, deposit: [("2026-09-12", 1_764)], withheld: [("2026-09-12", 176)]),
            ais(savings: [("Example Bank", 5), ("EXAMPLE BANK", 6)], payments: [challan(.advanceTax, 500, "2026-09-14")])
        ]
        let files = documents.map { ImportFile(fileName: "f", document: $0) }
        let record = ImportPlanner.plan(files: files, importedOn: today, record: empty, accounts: [])
            .reduce(empty) { apply($1, to: $0) }
        try record.validate()
        // Two spellings of one payer are one line.
        #expect(line(record, "annualInformationStatement:interest:savingsInterest:EXAMPLEBANK")?.amount == 11)
    }
}

@Suite("Import plan: other years, balances and held money")
struct ImportPlanAccountTests {
    @Test("A file of another tax year changes nothing and says so")
    func wrongYear() {
        for document in [ais(year: "2025-26"), indmoney(year: "2025-26"),
                         bank(from: "2025-04-01", to: "2026-03-31", savings: [("2025-06-30", 5)]),
                         .payslip(Payslip(month: "2026-03", incomeTax: 1, totalEarnings: 2, totalDeductions: 1, netPay: 1))] {
            let planned = plan(document)
            #expect(planned.wrongTaxYear == "2025-26")
            #expect(apply(planned) == empty)
            #expect(planned.rows.isEmpty && planned.accountUpdate == nil && planned.questions.isEmpty)
            #expect(planned.crossChecks.first?.reason.contains("2025-26") == true)
        }
    }

    @Test("A statement offers its balance when it is newer than what is kept")
    func balance() {
        let update = BankAccountUpdate(bank: .sbi, last4: "2345", balance: 40_000, asOf: "2026-12-25")
        #expect(plan(bank()).accountUpdate == update)
        let newer = BankAccount(id: "sbi-2345", bank: "SBI", balance: 1, asOf: "2026-12-26", fromStatement: false)
        let planned = plan(bank(), accounts: [newer])
        #expect(planned.accountUpdate == nil && !planned.crossChecks.isEmpty)
        #expect(plan(bank(balance: -100)).accountUpdate == nil)
    }

    private func heldEntry(_ last4: String?) -> HeldMoney {
        HeldMoney(id: "held-1", person: "Example Friend", accountLabel: "IDFC savings", accountLast4: last4,
                  principal: 5_000, heldFrom: "2026-05-10", taxRatePercent: 31.2)
    }

    @Test("An IDFC statement for a held-money account carries the statement for that entry too")
    func held() throws {
        let data = TestWorkbook.make("Account Statement", BankFixture.idfc())
        let document = try DocumentIntake.read(workbook: data, password: nil, expectingYear: "2026-27")
        let entry = heldEntry("2345")
        let planned = plan(document, held: [entry, heldEntry("9999")])
        let kept = try SavingsStatementParser.parse(data).kept(heldFrom: entry.heldFrom, importedOn: today)
        #expect(planned.heldMoneyStatements == [HeldMoneyStatementImport(entryID: "held-1", statement: kept)])
        #expect(plan(document, held: [heldEntry(nil)]).heldMoneyStatements.isEmpty)
    }

    @Test("A statement that leaves a gap in what is kept is said, not carried")
    func gap() throws {
        let data = TestWorkbook.make("Account Statement", BankFixture.idfc())
        let document = try DocumentIntake.read(workbook: data, password: nil, expectingYear: nil)
        var entry = heldEntry("2345")
        entry.statement = HeldMoneyStatement(importedOn: today, periodFrom: "2027-02-01", periodTo: "2027-02-28",
                                             balances: [], interestCredits: [])
        let planned = plan(document, held: [entry])
        #expect(planned.heldMoneyStatements.isEmpty)
        #expect(checks(planned, "gap").count == 1)
    }

    @Test("The file's name is shown in the plan and never kept in the record")
    func fileName() {
        let planned = plan(bank(savings: [("2026-06-30", 1)]))
        #expect(planned.fileName == "example.file")
        let record = apply(planned)
        #expect(!String(describing: record).contains("example.file"))
        #expect(record.documents.map(\.id) == ["bankStatement:sbi:2345"])
    }
}

@Suite("Import plan: a tax payment belongs to its account")
struct ImportPlanAccountPaymentTests {
    private let first = bank(tax: [("2026-09-14", 25_000)])
    private let second = bank(.idfcFirst, last4: "7777", tax: [("2026-09-14", 25_000)])
    private let paper = ais(payments: [challan(.advanceTax, 25_000, "2026-09-14")])
    private let firstID = "debit:sbi:2345:2026-09-14:2500000:0"
    private let secondID = "debit:idfc:7777:2026-09-14:2500000:0"

    /// Each file planned against what the ones before it leave, every question put being answered `answer`.
    private func batch(_ documents: [ImportedDocument], on record: TaxYearRecord = empty,
                       answering answer: ImportAnswer? = nil) -> (asked: [ImportQuestion], record: TaxYearRecord) {
        let files = documents.enumerated().map { ImportFile(fileName: "\($0.offset)", document: $0.element) }
        var next = record, asked: [ImportQuestion] = []
        for planned in ImportPlanner.plan(files: files, importedOn: today, record: record, accounts: []) {
            var made = planned
            asked += made.questions
            if let answer {
                for question in made.questions { made = ImportPlanner.answering(made, question.id, with: answer) }
            }
            next = apply(made, to: next)
        }
        return (asked, next)
    }

    @Test("Two accounts paying the same sum on the same day are two payments and two questions")
    func twoAccounts() {
        let (asked, record) = batch([first, second], answering: .advanceTax)
        #expect(Set(asked.map(\.id)) == [firstID, secondID])
        #expect(record.payments.map(\.amount) == [25_000, 25_000])
        #expect(Set(record.payments.map(\.id)) == [firstID, secondID])
        #expect(batch([first, second], on: record, answering: nil).record == record)
    }

    @Test("Each account keeps its own answer")
    func ownAnswers() {
        let one = batch([first], answering: .somethingElse).record
        let both = batch([second], on: one, answering: .advanceTax).record
        #expect(both.payments.map(\.id) == [secondID])
        #expect(batch([first], on: both).asked.map(\.answer) == [.somethingElse])
        #expect(batch([second], on: both).asked.map(\.answer) == [.advanceTax])
    }

    @Test("One account's payment seen in two statements is still one payment")
    func overlapping() {
        let older = bank(to: "2026-10-31", tax: [("2026-09-14", 25_000)])
        let (asked, record) = batch([older, first], answering: .advanceTax)
        #expect(Set(asked.map(\.id)) == [firstID])
        #expect(record.payments.map(\.amount) == [25_000])
    }

    @Test("One challan in the batch answers one payment only: the other account is asked")
    func oneChallan() {
        let (asked, record) = batch([first, second, paper], answering: .advanceTax)
        #expect(asked.map(\.id) == [secondID])
        #expect(record.payments.map(\.amount) == [25_000, 25_000])
        let again = batch([first, second, paper], on: record)
        #expect(again.record == record)
    }

    @Test("The same challan in two copies of the AIS is still one challan")
    func twoCopies() {
        let (asked, record) = batch([first, second, paper, paper], answering: .advanceTax)
        #expect(asked.map(\.id) == [secondID])
        #expect(record.payments.map(\.amount) == [25_000, 25_000])
    }

    @Test("A second identical payment in one statement stays a question beside one challan")
    func oneChallanOneFile() {
        let debits = bank(tax: [("2026-09-14", 25_000), ("2026-09-14", 25_000)])
        let (asked, record) = batch([debits, paper], answering: .advanceTax)
        #expect(asked.map(\.id) == ["debit:sbi:2345:2026-09-14:2500000:1"])
        #expect(record.payments.map(\.amount) == [25_000, 25_000])
    }

    @Test("A challan saved from the AIS answers the first account that shows it, and no other")
    func savedChallan() {
        let saved = batch([paper]).record
        let one = batch([first], on: saved)
        #expect(one.asked.isEmpty)
        let other = batch([second], on: one.record)
        #expect(other.asked.map(\.answer) == [nil])
        #expect(batch([first], on: one.record).record == one.record)
        #expect(batch([second], on: one.record, answering: .advanceTax).record.payments.count == 2)
    }

    @Test("Saying a challan was last year's leaves the other account's payment counted")
    func otherAccountKept() {
        let july = bank(tax: [("2026-07-04", 25_000)])
        let other = bank(.idfcFirst, last4: "7777", tax: [("2026-07-04", 25_000)])
        let last = ais(payments: [challan(.selfAssessment, 25_000, "2026-07-04")])
        let files = [july, other, last].enumerated().map { ImportFile(fileName: "\($0.offset)", document: $0.element) }
        let plans = ImportPlanner.plan(files: files, importedOn: today, record: empty, accounts: [])
        var record = apply(plans[0])
        record = apply(ImportPlanner.answering(plans[1], plans[1].questions[0].id, with: .advanceTax), to: record)
        var statement = plans[2]
        // As the preview does: against the record as the cards above leave it.
        statement.base = record
        #expect(statement.questions.map(\.answer) == [.lastYearsReturn])
        statement = ImportPlanner.answering(statement, statement.questions[0].id, with: .lastYearsReturn)
        record = apply(statement, to: record)
        #expect(record.payments.map(\.id) == ["debit:idfc:7777:2026-07-04:2500000:0"])
    }

    // MARK: Records saved before the account was part of the id

    private func legacy(_ answers: [ImportAnswer], paid: [Int], amount: Double = 25_000) -> TaxYearRecord {
        var record = empty
        record.debitNotes = answers.map { TaxDebitNote(date: "2026-09-14", amount: amount, answer: $0, byOwner: true) }
        record.payments = paid.map {
            TaxPayment(id: "debit:2026-09-14:\(Int(amount * 100)):\($0)", kind: .advanceTax, date: "2026-09-14", amount: amount,
                       source: TaxSource(kind: .document(.bankStatement), importedOn: today))
        }
        return record
    }

    @Test("A payment saved under the old id is moved to the account's id, not counted again")
    func migratesPayment() {
        let record = legacy([.advanceTax], paid: [0])
        let planned = plan(first, on: record)
        #expect(planned.questions.map(\.answer) == [.advanceTax])
        #expect(!planned.rows.contains { $0.state == .new })
        let next = apply(planned, to: record)
        #expect(next.payments.map(\.id) == [firstID])
        #expect(next.debitNotes.map(\.debit) == [firstID])
        #expect(apply(plan(first, on: next), to: next) == next)
    }

    @Test("An old answer can still be changed, which takes the payment out")
    func changesOld() {
        let record = legacy([.advanceTax], paid: [0])
        let planned = plan(first, on: record)
        let changed = ImportPlanner.answering(planned, planned.questions[0].id, with: .lastYearsReturn)
        #expect(apply(changed, to: record).payments.isEmpty)
        #expect(changed.rows.contains { $0.state == .changed(old: 25_000, new: 0) })
    }

    @Test("An old answer of no is kept")
    func keepsOldNo() {
        let record = legacy([.somethingElse], paid: [])
        let planned = plan(first, on: record)
        #expect(planned.questions.map(\.answer) == [.somethingElse])
        let next = apply(planned, to: record)
        #expect(next.payments.isEmpty && next.debitNotes.map(\.debit) == [firstID])
    }

    @Test("Two old answers for one day and sum stay two, with one payment")
    func keepsOldTwo() {
        let record = legacy([.lastYearsReturn, .advanceTax], paid: [1], amount: 500)
        let debits = bank(tax: [("2026-09-14", 500), ("2026-09-14", 500)])
        let next = apply(plan(debits, on: record), to: record)
        #expect(next.payments.map(\.amount) == [500])
        #expect(Set(next.debitNotes.map(\.answer)) == [.advanceTax, .lastYearsReturn])
        #expect(Set(next.debitNotes.compactMap(\.debit)).count == 2)
        #expect(apply(plan(debits, on: next), to: next) == next)
    }

    @Test("A record saved before notes named a debit still reads")
    func oldNote() throws {
        let json = Data(#"{"date":"2026-09-14","amount":25000,"answer":"advanceTax","byOwner":true}"#.utf8)
        #expect(try JSONDecoder().decode(TaxDebitNote.self, from: json).debit == nil)
    }
}

@Suite("Import plan: an old payment beside the AIS")
struct ImportPlanOldPaymentTests {
    @Test("A payment saved under the old id is not counted again when the AIS comes with the statement")
    func besideAIS() {
        var record = empty
        record.debitNotes = [TaxDebitNote(date: "2026-09-14", amount: 25_000, answer: .advanceTax, byOwner: true)]
        record.payments = [TaxPayment(id: "debit:2026-09-14:2500000:0", kind: .advanceTax, date: "2026-09-14", amount: 25_000,
                                      source: TaxSource(kind: .document(.bankStatement), importedOn: today))]
        let files = [bank(tax: [("2026-09-14", 25_000)]), ais(payments: [challan(.advanceTax, 25_000, "2026-09-14")])]
            .enumerated().map { ImportFile(fileName: "\($0.offset)", document: $0.element) }
        func imported(on record: TaxYearRecord) -> TaxYearRecord {
            ImportPlanner.plan(files: files, importedOn: today, record: record, accounts: []).reduce(record) { apply($1, to: $0) }
        }
        let next = imported(on: record)
        #expect(next.payments.map(\.id) == ["debit:sbi:2345:2026-09-14:2500000:0"])
        #expect(next.payments.map(\.source.kind) == [.document(.annualInformationStatement)])
        #expect(imported(on: next) == next)
    }
}

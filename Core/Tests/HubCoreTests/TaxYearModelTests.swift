import Foundation
import Testing
@testable import HubCore

// Stored tax inputs: how they decode, and how an imported file joins
// what is already kept. Every name, account and figure here is invented.

private func source(_ kind: TaxDocumentKind, on day: String = "2026-12-01") -> TaxSource {
    TaxSource(kind: .document(kind), importedOn: day)
}

private let byHand = TaxSource(kind: .manual, importedOn: "2026-10-01")

private func dated(_ entries: [(String, Double)]) -> [TaxDatedAmount] {
    entries.map { TaxDatedAmount(date: $0.0, amount: $0.1) }
}

private func line(_ id: String = "bank:example:0042:savingsInterest", _ kind: TaxLineKind = .savingsInterest,
                  label: String = "Example savings ending 0042", entries: [(String, Double)], through: String? = nil,
                  expectedMore: Double? = nil, source: TaxSource = source(.bankStatement)) -> TaxIncomeLine {
    TaxIncomeLine(id: id, kind: kind, label: label, entries: dated(entries), through: through,
                  expectedMore: expectedMore, source: source)
}

private func record(salary: TaxSalary? = nil, payslips: [TaxPayslip] = [], lines: [TaxIncomeLine] = [],
                    payments: [TaxPayment] = [], documents: [TaxDocumentRecord] = []) -> TaxYearRecord {
    TaxYearRecord(year: "2026-27", salary: salary, payslips: payslips, lines: lines, payments: payments,
                  documents: documents)
}

private func imported(_ kind: TaxDocumentKind = .bankStatement, from: String? = nil, to: String? = nil,
                      salary: TaxSalary? = nil, payslips: [TaxPayslip] = [], lines: [TaxIncomeLine] = [],
                      payments: [TaxPayment] = []) -> TaxImport {
    TaxImport(document: TaxDocumentRecord(id: "\(kind.rawValue):example", kind: kind, title: "Example file",
                                          periodTo: to, importedOn: "2026-12-01"),
              periodFrom: from, salary: salary, payslips: payslips, lines: lines, payments: payments)
}

private func payment(_ id: String, _ kind: TaxPaymentKind, _ date: String, _ amount: Double,
                     source: TaxSource) -> TaxPayment {
    TaxPayment(id: id, kind: kind, date: date, amount: amount, source: source)
}

private func salary(_ month: String, taxable: Double = 3_000_000, source: TaxSource = source(.payrollStatement)) -> TaxSalary {
    TaxSalary(taxableIncome: taxable, taxForYear: 499_200, taxCutToDate: 300_000, asOfMonth: month, source: source)
}

@Suite("Tax year: stored inputs")
struct TaxYearModelTests {
    @Test("Lists left out of a hand-written record read as empty")
    func missingListsDecodeAsEmpty() throws {
        let decoded = try JSONDecoder().decode(TaxYearRecord.self, from: Data(#"{"year":"2026-27","regime":"new"}"#.utf8))
        #expect(decoded == TaxYearRecord(year: "2026-27"))
        #expect(decoded.salary == nil)
        #expect(decoded.lines.isEmpty && decoded.payslips.isEmpty && decoded.payments.isEmpty && decoded.documents.isEmpty)
    }

    @Test("A source's kind is one string: \"manual\" or \"document:<kind>\"")
    func sourceKindCoding() throws {
        let encoder = JSONEncoder()
        #expect(String(decoding: try encoder.encode(TaxSourceKind.manual), as: UTF8.self) == #""manual""#)
        #expect(String(decoding: try encoder.encode(TaxSourceKind.document(.brokerGains)), as: UTF8.self) == #""document:brokerGains""#)
        let back = try JSONDecoder().decode([TaxSourceKind].self, from: Data(#"["manual","document:payslip"]"#.utf8))
        #expect(back == [.manual, .document(.payslip)])
        for bad in [#""document:receipt""#, #""payslip""#, #""document:""#] {
            #expect(throws: DecodingError.self) { try JSONDecoder().decode(TaxSourceKind.self, from: Data(bad.utf8)) }
        }
    }

    @Test("A kind of income this build does not know reads as other income instead of failing the plan")
    func unknownLineKind() throws {
        var workspace = FinanceWorkspace()
        workspace.taxYear = record(lines: [line("a", .otherLongTerm, entries: [("2026-06-30", 10)]),
                                           line("b", .dividend, entries: [("2026-06-30", 20)])])
        let written = String(decoding: try JSONEncoder().encode(workspace), as: UTF8.self)
        #expect(written.contains(#""kind":"otherLongTerm""#))
        let later = written.replacingOccurrences(of: #""kind":"dividend""#, with: #""kind":"cryptoGains""#)
        #expect(later != written)
        let read = try JSONDecoder().decode(FinanceWorkspace.self, from: Data(later.utf8))
        #expect(read.taxYear?.lines.map(\.kind) == [.otherLongTerm, .other])
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(TaxLineKind.self, from: Data("3".utf8)) }
    }

    @Test("A line's amount is its entries; asked for a year, only the entries dated 1 April to 31 March")
    func lineAmount() {
        let row = line(entries: [("2026-03-31", 5), ("2026-04-01", 100), ("2027-03-31", 20), ("2027-04-01", 7)])
        #expect(row.amount == 132)
        #expect(row.amount(in: "2026-27") == 120)
    }

    @Test("A plan saved before the field existed decodes without it, and the record survives a round trip unchanged")
    func workspaceRoundTrip() throws {
        var workspace = FinanceWorkspace()
        let older = try JSONEncoder().encode(workspace)
        #expect(!String(decoding: older, as: UTF8.self).contains("taxYear"))
        #expect(try JSONDecoder().decode(FinanceWorkspace.self, from: older).taxYear == nil)

        var kept = record(salary: salary("2026-11"),
                          payslips: [TaxPayslip(month: "2026-11", netPay: 160_666, incomeTax: 17_334, source: source(.payslip))],
                          lines: [line(entries: [("2026-06-30", 1_200)], through: "2026-11-30", expectedMore: 400)],
                          payments: [payment("p1", .advanceTax, "2026-09-14", 25_000, source: byHand)],
                          documents: [imported(to: "2026-11-30").document])
        kept.regime = .old
        workspace.taxYear = kept
        let restored = try JSONDecoder().decode(FinanceWorkspace.self, from: JSONEncoder().encode(workspace))
        #expect(restored == workspace)
        #expect(restored.taxYear == kept)
    }

    @Test("Validation reaches the record through the workspace and refuses what the engine would silently leave out")
    func validation() throws {
        var workspace = FinanceWorkspace()
        workspace.taxYear = record(salary: salary("2026-11"), lines: [line(entries: [("2026-06-30", -1_200)])])
        try HubValidation.validate(workspace)
        let bad: [TaxYearRecord] = [
            TaxYearRecord(year: "2026"),
            record(lines: [line(entries: [("30-06-2026", 1)])]),
            record(lines: [line(entries: [("2026-06-30", .infinity)])]),
            record(lines: [line(entries: []), line(entries: [])]),
            record(salary: salary("Nov 2026")),
            record(payments: [payment("p1", .advanceTax, "2026-09-14", -5, source: byHand)]),
        ]
        for entry in bad {
            workspace.taxYear = entry
            #expect(throws: FinanceError.self) { try HubValidation.validate(workspace) }
        }
    }
}

@Suite("Tax year: merging an import")
struct TaxYearMergeTests {
    @Test("A newer statement that covers the older one's dates replaces the line")
    func coveringStatementReplaces() {
        let kept = record(lines: [line(entries: [("2026-06-30", 1_000)], through: "2026-06-30", expectedMore: 3_000)])
        let newer = line(entries: [("2026-06-30", 1_000), ("2026-09-30", 1_100)], through: "2026-09-30", expectedMore: 2_000)
        let result = kept.merging(imported(from: "2026-04-01", lines: [newer]))
        #expect(result.record.lines == [newer])
        #expect(result.warnings.isEmpty)
    }

    @Test("A statement that starts later adds its entries by (date, amount) and moves the end forward")
    func laterStatementUnites() {
        let kept = record(lines: [line(entries: [("2026-06-30", 1_000), ("2026-09-30", 1_100)], through: "2026-10-15")])
        let newer = line(entries: [("2026-09-30", 1_100), ("2026-12-31", 1_200)], through: "2027-01-10", expectedMore: 900)
        let merged = kept.merging(imported(from: "2026-09-01", lines: [newer])).record.lines
        #expect(merged.count == 1)
        #expect(merged[0].entries == dated([("2026-06-30", 1_000), ("2026-09-30", 1_100), ("2026-12-31", 1_200)]))
        #expect(merged[0].through == "2027-01-10")
        #expect(merged[0].expectedMore == 900)
    }

    @Test("Two equal credits on one day in a file stay two, and reading the file again adds nothing")
    func equalEntriesAreCountedNotCollapsed() {
        let twins = line(entries: [("2026-05-10", 50), ("2026-05-10", 50)], through: "2026-06-30")
        let once = record().merging(imported(from: "2026-04-01", lines: [twins])).record
        #expect(once.lines[0].amount == 100)
        let again = once.merging(imported(from: "2026-04-01", lines: [twins])).record
        #expect(again == once)
        let part = line(entries: [("2026-07-10", 60)], through: "2026-07-31")
        let joined = once.merging(imported(from: "2026-07-01", lines: [part])).record
        #expect(joined.lines[0].amount == 160)
        #expect(joined.merging(imported(from: "2026-04-01", lines: [twins])).record == joined)
    }

    @Test("An older statement imported after a newer one changes neither the figures nor the end date")
    func olderStatementAfterNewer() {
        let newer = line(entries: [("2026-06-30", 1_000), ("2026-09-30", 1_100)], through: "2026-09-30", expectedMore: 2_000)
        let older = line(entries: [("2026-06-30", 1_000)], through: "2026-07-31", expectedMore: 5_000)
        let merged = record(lines: [newer]).merging(imported(from: "2026-04-01", lines: [older])).record.lines
        #expect(merged == [newer])
    }

    @Test("A broker report runs from 1 April to its date, so the newer one replaces and an older one is ignored")
    func yearToDateReports() {
        let id = "broker:example:equityShortTerm"
        let december = line(id, .equityShortTerm, entries: [("2026-12-24", 5_000)], through: "2026-12-24",
                            source: source(.brokerGains))
        let january = line(id, .equityShortTerm, entries: [("2027-01-10", 6_500)], through: "2027-01-10",
                           source: source(.brokerGains))
        let kept = record(lines: [december])
        let forward = kept.merging(imported(.brokerGains, from: "2026-04-01", lines: [january])).record
        #expect(forward.lines == [january], "not 11,500: the January figure already holds December's")
        let back = forward.merging(imported(.brokerGains, from: "2026-04-01", lines: [december])).record
        #expect(back.lines == [january])
    }

    @Test("Entries outside the tax year are dropped")
    func outsideTheYear() {
        let row = line(entries: [("2026-03-31", 10), ("2026-04-01", 20), ("2027-04-01", 30)])
        let merged = record().merging(imported(lines: [row])).record
        #expect(merged.lines[0].entries == dated([("2026-04-01", 20)]))
    }

    @Test("A file wholly of another year changes no line, not even its end date or what is still expected")
    func anotherYearsFile() {
        let kept = record(lines: [line(entries: [("2026-06-30", 1_000)], through: "2026-06-30", expectedMore: 3_000)])
        let next = line(entries: [("2027-06-30", 2_000)], through: "2027-09-30", expectedMore: 9_000)
        #expect(kept.merging(imported(from: "2027-04-01", lines: [next])).record.lines == kept.lines)
        #expect(record().merging(imported(from: "2027-04-01", lines: [next])).record.lines.isEmpty)
    }

    @Test("A hand line is never replaced by an import with its id, and the preview is told")
    func manualLineKept() {
        let mine = line(entries: [("2026-06-30", 999)], source: byHand)
        let theirs = line(entries: [("2026-06-30", 1_000)], through: "2026-06-30")
        let result = record(lines: [mine]).merging(imported(lines: [theirs]))
        #expect(result.record.lines == [mine])
        #expect(result.warnings == [.handLineKept(hand: mine, incoming: theirs)])
    }

    @Test("A file line matching a hand line's kind of income and amount is added, with a warning that it may count twice")
    func handLineDuplicated() {
        let mine = line("hand:nsc", .otherInterest, label: "NSC interest", entries: [("2027-03-31", 24_000)], source: byHand)
        let theirs = line("ais:example:depositInterest", .depositInterest, label: "Example post office",
                          entries: [("2027-03-31", 24_000)], source: source(.annualInformationStatement))
        let result = record(lines: [mine]).merging(imported(.annualInformationStatement, lines: [theirs]))
        #expect(result.record.lines == [mine, theirs])
        #expect(result.warnings == [.alsoEnteredByHand(hand: mine, incoming: theirs)])

        let dividend = line("ais:example:dividend", .dividend, entries: [("2026-06-20", 24_000)],
                            source: source(.annualInformationStatement))
        #expect(record(lines: [mine]).merging(imported(.annualInformationStatement, lines: [dividend])).warnings.isEmpty,
                "a dividend of the same size is not interest")
    }

    @Test("The same challan from the bank statement and the AIS is one payment, under the AIS's own head")
    func challanFromTwoFiles() {
        // The bank only says CBDT, so what it calls advance tax may be self-assessment in the AIS.
        let bank = payment("bank:1", .advanceTax, "2026-07-04", 67_970, source: source(.bankStatement))
        let ais = payment("ais:1", .selfAssessment, "2026-07-04", 67_970, source: source(.annualInformationStatement))
        let first = record().merging(imported(payments: [bank])).record
        let both = first.merging(imported(.annualInformationStatement, payments: [ais])).record
        #expect(both.payments.count == 1)
        #expect(both.payments[0].kind == .selfAssessment)
        #expect(both.payments[0].id == "bank:1", "the id stays, so the row on screen does not jump")
        let bankAgain = both.merging(imported(payments: [bank])).record
        #expect(bankAgain.payments == both.payments)
    }

    @Test("Two equal challans in one file are two payments; a different date or amount is another payment")
    func distinctChallans() {
        let one = payment("bank:1", .advanceTax, "2026-09-14", 25_000, source: source(.bankStatement))
        var two = one
        two.id = "bank:1"
        let other = payment("bank:2", .advanceTax, "2026-09-15", 25_000, source: source(.bankStatement))
        let merged = record().merging(imported(payments: [one, two, other])).record
        #expect(merged.payments.count == 3)
        #expect(Set(merged.payments.map(\.id)).count == 3, "ids stay unique")
        #expect(merged.merging(imported(payments: [one, two, other])).record == merged)
    }

    @Test("A payment the year cannot take is left out and named; self-assessment after 31 March is this year's")
    func paymentsOutsideTheYear() {
        let early = payment("a", .selfAssessment, "2026-03-30", 100, source: source(.bankStatement))
        let lateAdvance = payment("b", .advanceTax, "2027-06-15", 200, source: source(.bankStatement))
        let lateSelf = payment("c", .selfAssessment, "2027-07-20", 300, source: source(.bankStatement))
        let result = record().merging(imported(payments: [early, lateAdvance, lateSelf]))
        #expect(result.record.payments == [lateSelf])
        #expect(result.warnings == [.paymentOutsideYear(early), .paymentOutsideYear(lateAdvance)])
    }

    @Test("Salary is replaced by a newer month, not by an older one; a hand figure stays")
    func salaryMerge() {
        let kept = record(salary: salary("2026-10"))
        #expect(kept.merging(imported(.payrollStatement, salary: salary("2026-11", taxable: 3_100_000))).record.salary?.asOfMonth == "2026-11")
        #expect(kept.merging(imported(.payrollStatement, salary: salary("2026-09"))).record.salary?.asOfMonth == "2026-10")

        let mine = record(salary: salary("2026-10", source: byHand))
        let result = mine.merging(imported(.payrollStatement, salary: salary("2026-11")))
        #expect(result.record.salary == mine.salary)
        #expect(result.warnings == [.handSalaryKept])

        let wrongYear = record().merging(imported(.payrollStatement, salary: salary("2026-03")))
        #expect(wrongYear.record.salary == nil)
        #expect(wrongYear.warnings == [.salaryOutsideYear("2026-03")])
    }

    @Test("One payslip a month, newest last; the later import of a month wins")
    func payslipMerge() {
        func slip(_ month: String, net: Double, on day: String = "2026-12-01") -> TaxPayslip {
            TaxPayslip(month: month, netPay: net, incomeTax: 1, source: source(.payslip, on: day))
        }
        let kept = record(payslips: [slip("2026-11", net: 10)])
        let result = kept.merging(imported(.payslip, payslips: [slip("2026-10", net: 20), slip("2026-11", net: 30), slip("2026-03", net: 40)]))
        #expect(result.record.payslips == [slip("2026-10", net: 20), slip("2026-11", net: 30)])
        #expect(result.warnings == [.payslipOutsideYear("2026-03")])
    }

    @Test("A document is recorded once per id, and an older file does not move its date back")
    func documents() {
        let december = imported(to: "2026-12-25")
        let once = record().merging(december).record
        #expect(once.documents == [december.document])
        let older = once.merging(imported(to: "2026-09-30")).record
        #expect(older.documents == [december.document])
        let newer = once.merging(imported(to: "2027-01-31")).record
        #expect(newer.documents.map(\.periodTo) == ["2027-01-31"])
    }
}

@Suite("Tax year: what a newer source replaces, and what tax debits were for")
struct TaxYearSupersedeTests {
    private let ais = source(.annualInformationStatement)

    @Test("An import can take out the lines and payments its figures replace, but never one entered by hand")
    func removals() {
        let kept = record(
            lines: [line("a", entries: [("2027-03-31", 500)], source: ais), line("hand", entries: [("2026-06-30", 9)], source: byHand)],
            payments: [payment("p1", .advanceTax, "2026-09-14", 25_000, source: source(.bankStatement)),
                       payment("p2", .advanceTax, "2026-06-10", 1_000, source: byHand)])
        var incoming = imported()
        incoming.removedLineIDs = ["a", "hand", "not there"]
        incoming.removedPaymentIDs = ["p1", "p2"]
        let result = kept.merging(incoming)
        #expect(result.record.lines.map(\.id) == ["hand"])
        #expect(result.record.payments.map(\.id) == ["p2"])
        #expect(result.warnings.isEmpty)
    }

    @Test("What a tax debit was for is remembered, the newest word replacing the older for that day and sum")
    func debitNotes() {
        let first = TaxDebitNote(date: "2026-09-14", amount: 25_000, answer: .somethingElse, byOwner: true)
        let other = TaxDebitNote(date: "2026-07-04", amount: 700, answer: .lastYearsReturn, byOwner: false)
        var incoming = imported()
        incoming.debitNotes = [first, other]
        let once = record().merging(incoming).record
        #expect(once.debitNotes == [other, first])
        var later = imported()
        later.debitNotes = [TaxDebitNote(date: "2026-09-14", amount: 25_000, answer: .advanceTax, byOwner: true)]
        #expect(once.merging(later).record.debitNotes == [other] + later.debitNotes)
    }

    @Test("A file that says nothing about this year can leave the record exactly as it was")
    func keepsNothing() {
        var incoming = imported(to: "2028-03-31")
        incoming.keepsDocument = false
        #expect(record().merging(incoming).record == record())
    }

    @Test("The notes survive a round trip, are absent from older records and are validated")
    func coding() throws {
        var kept = record()
        kept.debitNotes = [TaxDebitNote(date: "2026-09-14", amount: 25_000, answer: .propertyPurchase, byOwner: true)]
        #expect(try JSONDecoder().decode(TaxYearRecord.self, from: JSONEncoder().encode(kept)) == kept)
        try kept.validate()
        let older = try JSONDecoder().decode(TaxYearRecord.self, from: Data(#"{"year":"2026-27","regime":"new"}"#.utf8))
        #expect(older.debitNotes.isEmpty)
        kept.debitNotes[0].date = "14-09-2026"
        #expect(throws: FinanceError.self) { try kept.validate() }
    }
}

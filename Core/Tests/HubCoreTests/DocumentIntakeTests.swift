import Foundation
import Testing
@testable import HubCore

// One entry point from a file's bytes to a read document. Every name, number and amount is invented.

private func locked(_ rows: TestRows, password: String = "Fictional-1") -> Data {
    TestOfficeEncryptor.encrypt(TestWorkbook.make("Sheet1", rows), password: password)
}

private func book(_ rows: TestRows, sheet: String = "Sheet1") -> Data { TestWorkbook.make(sheet, rows) }

private func refusal(_ data: Data, password: String? = nil, year: String? = "2026-27") -> DocumentIntakeError? {
    do {
        _ = try DocumentIntake.read(workbook: data, password: password, expectingYear: year)
        return nil
    } catch {
        return error as? DocumentIntakeError
    }
}

private func refusal(pages: [String], year: String? = "2026-27") -> DocumentIntakeError? {
    do {
        _ = try DocumentIntake.read(pdfPages: pages, expectingYear: year)
        return nil
    } catch {
        return error as? DocumentIntakeError
    }
}

@Suite("Document intake")
struct DocumentIntakeTests {
    @Test("Each PDF is told by its title and read by its own reader")
    func pdfs() throws {
        guard case .payrollStatement(let statement) = try DocumentIntake.read(pdfPages: PayrollFixture.pages(), expectingYear: "2026-27") else {
            Issue.record("not the payroll statement"); return
        }
        #expect(statement.totalTax == 208_000)
        guard case .payslip(let payslip) = try DocumentIntake.read(pdfPages: PayslipFixture.pages(), expectingYear: "2026-27") else {
            Issue.record("not the payslip"); return
        }
        #expect(payslip.month == "2026-11")
        guard case .annualInformationStatement(let ais) = try DocumentIntake.read(pdfPages: AISFixture.pages, expectingYear: nil) else {
            Issue.record("not the AIS"); return
        }
        #expect(ais.taxYear == "2026-27")
    }

    @Test("Each workbook is told by what is in it, never by a name")
    func workbooks() throws {
        func read(_ data: Data) throws -> ImportedDocument {
            try DocumentIntake.read(workbook: data, password: nil, expectingYear: "2026-27")
        }
        func bank(_ document: ImportedDocument) -> BankName? {
            if case .bankStatement(let summary) = document { summary.bank } else { nil }
        }
        #expect(bank(try read(book(BankFixture.sbi()))) == .sbi)
        #expect(bank(try read(book(BankFixture.idfc()))) == .idfcFirst)
        #expect(bank(try read(book(BankFixture.indusInd()))) == .indusInd)
        guard case .growwGains(let gains) = try read(book(BrokerFixture.groww())) else { Issue.record("not Groww"); return }
        #expect(gains.rows == 6)
        guard case .indmoneyTaxReport(let report) = try read(BrokerFixture.indmoney()) else { Issue.record("not INDmoney"); return }
        #expect(report.taxYear == "2026-27")
    }

    @Test("A protected workbook asks for its password, refuses a wrong one and reads with the right one")
    func passwords() throws {
        let data = locked(BankFixture.sbi())
        #expect(DocumentIntake.needsPassword(workbook: data))
        #expect(!DocumentIntake.needsPassword(workbook: book(BankFixture.sbi())))
        #expect(refusal(data) == .passwordNeeded)
        #expect(refusal(data, password: "") == .passwordNeeded)
        #expect(refusal(data, password: "Fictional-2") == .wrongPassword)
        #expect(refusal(data, password: "Fictional-1") == nil)
    }

    @Test("A file of no known kind is not recognised")
    func unknown() {
        #expect(refusal(book([["Date", "Narration", "Amount"]])) == .notRecognised)
        #expect(refusal(Data("Date,Balance".utf8)) == .notRecognised)
        #expect(refusal(pages: ["A letter about something else"]) == .notRecognised)
        #expect(refusal(pages: []) == .notRecognised)
    }

    @Test("A document of another tax year is refused with both years named")
    func wrongYear() {
        #expect(refusal(pages: PayrollFixture.pages(), year: "2027-28") == .wrongTaxYear(expected: "2027-28", found: "2026-27"))
        #expect(refusal(pages: AISFixture.pages, year: "2027-28") == .wrongTaxYear(expected: "2027-28", found: "2026-27"))
        #expect(refusal(pages: PayslipFixture.pages(), year: "2027-28") == .wrongTaxYear(expected: "2027-28", found: "2026-27"))
        #expect(refusal(BrokerFixture.indmoney(), year: "2027-28") == .wrongTaxYear(expected: "2027-28", found: "2026-27"))
        #expect(refusal(book(BrokerFixture.groww()), year: "2027-28") == .wrongTaxYear(expected: "2027-28", found: "2026-27"))
        #expect(refusal(book(BankFixture.sbi()), year: "2027-28") == .wrongTaxYear(expected: "2027-28", found: "2026-27"))
        // A statement that only starts before the year is this year's too.
        #expect(refusal(book(BankFixture.indusInd()), year: "2026-27") == nil)
        #expect(refusal(book(BankFixture.sbi()), year: nil) == nil)
    }

    @Test("A report that runs over two tax years cannot be split, so it is refused")
    func twoYears() {
        let rows = BrokerFixture.groww { $0[1] = ["Capital Gains Statement for stocks from 01-04-2025 To 24-12-2026"] }
        #expect(refusal(book(rows)) == .wrongTaxYear(expected: "2026-27", found: "2025-26"))
    }

    @Test("A reader's refusal comes through in its own words")
    func readerRefusals() {
        let broken = book(BankFixture.sbi { $0[2] = [] })
        #expect(refusal(broken) == .refused(BankStatementError.missing("account number").errorDescription!))
        #expect(refusal(broken)?.errorDescription == BankStatementError.missing("account number").errorDescription)
        #expect(refusal(pages: PayrollFixture.pages(n: nil))
                == .refused(TaxDocumentError.missing("N) Total Tax to be Paid").errorDescription!))
        let groww = book(BrokerFixture.groww { $0[6] = ["Short Term P&L", 1] })
        #expect(refusal(groww) == .refused(BrokerReportError.sumMismatch("short term trades").errorDescription!))
    }

    @Test("Every refusal is a sentence for the owner")
    func words() {
        for error: DocumentIntakeError in [.notRecognised, .wrongPassword, .passwordNeeded,
                                           .wrongTaxYear(expected: "2026-27", found: "2025-26")] {
            let text = error.errorDescription ?? ""
            #expect(text.hasSuffix("."), "\(error)")
        }
        #expect(DocumentIntakeError.wrongTaxYear(expected: "2026-27", found: "2025-26").errorDescription?.contains("2025-26") == true)
    }
}

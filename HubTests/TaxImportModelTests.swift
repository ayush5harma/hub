import Foundation
import PDFKit
import UIKit
import XCTest
import HubCore
@testable import Hub

/// "Update from files" on the phone: PDFs and workbooks read through PDFKit and the readers, passwords, and
/// the one save Apply makes. Every file is made here or is a fictional fixture.
@MainActor final class TaxImportModelTests: XCTestCase {
    private static let statement = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Core/Tests/HubCoreTests/Fixtures/ExampleTaxBankStatement.xlsx")

    private static let payslipLines = [
        "EXAMPLE SOFTWARE PRIVATE LIMITED", "Payslip for the month of Nov 2026", "Name: Example Person",
        "Earnings Master Amount", "BASIC 100000 100,000.00", "HOUSE RENT ALLOWANCE 50000 50,000.00",
        "SPECIAL ALLOWANCE 30000 30,000.00", "PF 1,800.00", "PROF TAX 200.00", "INCOME TAX 17,334.00",
        "Total Earnings 180,000.00 180,000.00 Total Deductions 19,334.00", "Net Pay for the Month 160666"
    ]

    private func pdf(_ lines: [String], password: String? = nil) -> Data {
        let format = UIGraphicsPDFRendererFormat()
        if let password {
            format.documentInfo = [kCGPDFContextUserPassword as String: password,
                                   kCGPDFContextOwnerPassword as String: password + "-owner"]
        }
        let bounds = CGRect(x: 0, y: 0, width: 595, height: 842)
        return UIGraphicsPDFRenderer(bounds: bounds, format: format).pdfData { context in
            context.beginPage()
            for (index, line) in lines.enumerated() {
                (line as NSString).draw(at: CGPoint(x: 40, y: 40 + CGFloat(index) * 20),
                                        withAttributes: [.font: UIFont.systemFont(ofSize: 11)])
            }
        }
    }

    private func picked(_ name: String, _ data: Data) -> TaxImportPicked { TaxImportPicked(name: name, data: .success(data)) }

    private func temporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private func store(_ change: (inout FinanceWorkspace) -> Void = { _ in }) throws -> (PlanStore, URL) {
        let directory = try temporaryDirectory()
        let store = PlanStore(directory: directory)
        var finance = FinanceWorkspace()
        finance.taxYear = TaxYearRecord(
            year: "2026-27",
            salary: TaxSalary(taxableIncome: 2_400_000, taxForYear: 312_000, taxCutToDate: 208_000, asOfMonth: "2026-11",
                              source: TaxSource(kind: .manual, importedOn: "2026-12-01")))
        change(&finance)
        store.financeWorkspace = finance
        return (store, directory)
    }

    private func review(_ model: TaxImportModel, _ store: PlanStore) -> TaxImportReview {
        TaxImportReview(files: model.files.documents, importedOn: "2026-12-26", workspace: store.financeWorkspace,
                        choices: model.choices)
    }

    /// The text the readers see is PDFKit's own, page by page: nothing is trimmed, joined or re-flowed, and a page
    /// with no text is still a page. Checks of real files extract it the same way.
    func testAPDFsTextIsEachPageAsPDFKitGivesIt() throws {
        let data = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 595, height: 842)).pdfData { context in
            for lines in [["   Indented line", "", "Amount      1,000.00"], [], ["Last page  "]] {
                context.beginPage()
                for (index, line) in lines.enumerated() {
                    (line as NSString).draw(at: CGPoint(x: 40, y: 40 + CGFloat(index) * 20),
                                            withAttributes: [.font: UIFont.systemFont(ofSize: 11)])
                }
            }
        }
        let document = try XCTUnwrap(PDFDocument(data: data))
        let pages = try TaxImportReader.pageTexts(of: document)
        XCTAssertEqual(pages, (0..<3).map { document.page(at: $0)?.string ?? "" })
        XCTAssertEqual(pages.count, 3)
        XCTAssertTrue(pages[0].contains("\n"), "lines stay lines")
        XCTAssertEqual(pages[1], "")
    }

    func testAPDFAndAWorkbookAreReadThroughTheRealReaders() async throws {
        let model = TaxImportModel(year: "2026-27")
        model.add([picked("statement.xlsx", try Data(contentsOf: Self.statement)), picked("payslip.pdf", pdf(Self.payslipLines))])
        XCTAssertTrue(model.isBusy)
        await model.settle()
        XCTAssertFalse(model.isBusy)
        let documents = model.files.documents
        XCTAssertEqual(documents.map(\.fileName), ["statement.xlsx", "payslip.pdf"])
        guard case .payslip(let payslip) = documents.last?.document else { return XCTFail("not a payslip") }
        XCTAssertEqual(payslip.incomeTax, 17_334)
    }

    func testAProtectedPDFAsksThreeTimesThenIsNotOpened() async {
        let model = TaxImportModel(year: "2026-27")
        model.add([picked("locked.pdf", pdf(Self.payslipLines, password: "Fictional-1"))])
        await model.settle()
        XCTAssertEqual(model.files.all.map(\.state), [.locked])
        XCTAssertEqual(model.files.all.first?.kind, .pdf)
        for _ in 0..<3 {
            model.unlock(0, password: "Fictional-2")
            await model.settle()
        }
        XCTAssertEqual(model.files.all.map(\.state), [.refused(TaxText.importNotOpened)])
        model.unlock(0, password: "Fictional-1")
        await model.settle()
        XCTAssertEqual(model.files.all.map(\.state), [.refused(TaxText.importNotOpened)])
    }

    func testTheRightPasswordOpensIt() async {
        let model = TaxImportModel(year: "2026-27")
        model.add([picked("locked.pdf", pdf(Self.payslipLines, password: "Fictional-1"))])
        await model.settle()
        model.unlock(0, password: "Fictional-1")
        await model.settle()
        XCTAssertEqual(model.files.documents.count, 1)
    }

    func testTheSameFileTwiceAndAFileThatCouldNotBeTakenIn() async {
        let model = TaxImportModel(year: "2026-27")
        let data = pdf(Self.payslipLines)
        model.add([picked("a.pdf", data), TaxImportPicked(name: "big.pdf", data: .failure(.tooLarge))])
        model.add([picked("a copy.pdf", data)])
        await model.settle()
        XCTAssertEqual(model.files.all.map(\.name), ["a.pdf", "big.pdf"])
        XCTAssertEqual(model.files.all.last?.state, .refused(TaxImportPickError.tooLarge.localizedDescription))
        XCTAssertEqual(model.files.documents.count, 1)
    }

    func testAPickedFileIsReadFromWhereItIs() async throws {
        let model = TaxImportModel(year: "2026-27")
        model.pick([Self.statement, URL(fileURLWithPath: "/nowhere/missing.pdf")])
        XCTAssertTrue(model.isBusy)
        await model.settle()
        XCTAssertEqual(model.files.documents.map(\.fileName), ["ExampleTaxBankStatement.xlsx"])
        XCTAssertEqual(model.files.all.last?.state, .refused(TaxImportPickError.unreadable.localizedDescription))
    }

    func testClosingTheScreenDropsWhatIsStillBeingRead() async {
        let model = TaxImportModel(year: "2026-27") { _, _, _ in
            try? await Task.sleep(for: .seconds(30))
            return .refused("too late")
        }
        model.add([picked("a.pdf", pdf(Self.payslipLines)), picked("b.pdf", pdf(["Example"]))])
        await Task.yield()
        model.cancel()
        await model.settle()
        XCTAssertFalse(model.files.all.contains { if case .refused = $0.state { true } else { false } })
    }

    func testApplySavesOnceMovesTheReminderFigureAndASecondImportChangesNothing() async throws {
        let (store, directory) = try store {
            // Income payroll cuts nothing from, so there is advance tax for the reminder to carry.
            $0.taxYear?.lines = [TaxIncomeLine(id: "hand:line-1", kind: .otherInterest, label: "Example certificate",
                                               entries: [TaxDatedAmount(date: "2026-10-01", amount: 100_000)],
                                               source: TaxSource(kind: .manual, importedOn: "2026-12-01"))]
            $0.roadmap = FinanceRoadmap(asOf: "2026-12-01", events: [
                RoadmapEvent(id: "adv-tax-mar", date: "2027-03-15", title: "Example advance tax", kind: .tax,
                             direction: .outflow, amount: 30_000, status: .toConfirm, remind: true)])
        }
        let model = TaxImportModel(year: "2026-27")
        model.add([picked("statement.xlsx", try Data(contentsOf: Self.statement)), picked("payslip.pdf", pdf(Self.payslipLines))])
        await model.settle()
        let question = try XCTUnwrap(review(model, store).cards.flatMap(\.questions).first)
        model.choices.answers[question.id] = .advanceTax
        let before = try XCTUnwrap(store.financeWorkspace.taxYear)

        try store.applyTaxImport(review(model, store))
        let saved = try XCTUnwrap(PlanStore(directory: directory).financeWorkspace.taxYear)
        XCTAssertEqual(saved.payments.map(\.amount), [15_000])
        XCTAssertEqual(saved.payslips.map(\.month), ["2026-11"])
        XCTAssertEqual(store.financeWorkspace.accounts?.map(\.balance), [88_000])
        XCTAssertNil(store.financeWorkspace.bankCash, "only when switched on")
        XCTAssertTrue(TaxPage.advanceFigureChanged(from: before, to: saved, roadmap: store.financeWorkspace.roadmap,
                                                   today: "2026-12-26"), "the page offers the reminder again")

        let once = store.financeWorkspace
        XCTAssertTrue(review(model, store).isNothingNew)
        try store.applyTaxImport(review(model, store))
        XCTAssertEqual(store.financeWorkspace, once)
    }

    func testNothingIsSavedWhenAnyPartFails() async throws {
        let (store, directory) = try store {
            $0.heldMoney = [HeldMoney(id: "held-1", person: "Example Relative", accountLabel: "Example savings",
                                      accountLast4: "0042", principal: 200_000, heldFrom: "2026-09-02", taxRatePercent: 31.2)]
        }
        let model = TaxImportModel(year: "2026-27")
        model.add([picked("statement.xlsx", try Data(contentsOf: Self.statement))])
        await model.settle()
        let made = review(model, store)
        var finance = store.financeWorkspace
        finance.taxYear = nil
        store.financeWorkspace = finance
        XCTAssertThrowsError(try store.applyTaxImport(made))
        XCTAssertNil(PlanStore(directory: directory).financeWorkspace.taxYear)
        XCTAssertNil(store.financeWorkspace.accounts)
    }
}

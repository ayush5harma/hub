import Foundation
import Testing
@testable import HubCore

// "Update from files" apart from its views: reading and password tries, the preview's order, the owner's
// answers and choices, and what Apply saves. Every name, account and amount is invented.

private let today = "2026-12-26"

private func dated(_ values: [(String, Double)]) -> [BankDatedAmount] {
    values.map { BankDatedAmount(date: $0.0, amount: $0.1) }
}

private func bank(_ name: BankName = .sbi, last4: String = "2345", to: String = "2026-12-25", balance: Double = 40_000,
                  savings: [(String, Double)] = [("2026-09-30", 1_000)], tax: [(String, Double)] = [],
                  statement: SavingsStatement? = nil) -> ImportedDocument {
    .bankStatement(BankStatementSummary(
        bank: name, accountLast4: last4, periodFrom: "2026-04-01", periodTo: to, closingBalance: balance,
        savingsInterest: dated(savings), depositInterest: [], taxPayments: dated(tax), dividends: [], rows: 1,
        savingsStatement: statement))
}

private let payslip = ImportedDocument.payslip(Payslip(month: "2026-11", incomeTax: 17_334, totalEarnings: 180_000,
                                                       totalDeductions: 19_334, netPay: 160_666))

private let ais = ImportedDocument.annualInformationStatement(AnnualInformationStatement(
    taxYear: "2026-27", salary: [], dividends: [], savingsInterest: [], depositInterest: [], otherInterest: [],
    payments: [], paymentsNotCounted: [], paymentParts: 1, propertyTax: []))

private func file(_ document: ImportedDocument, _ name: String = "example.file") -> ImportFile {
    ImportFile(fileName: name, document: document)
}

private func workspace(_ change: (inout FinanceWorkspace) -> Void = { _ in }) -> FinanceWorkspace {
    var workspace = FinanceWorkspace()
    workspace.taxYear = TaxYearRecord(
        year: "2026-27",
        salary: TaxSalary(taxableIncome: 2_400_000, taxForYear: 312_000, taxCutToDate: 208_000, asOfMonth: "2026-11",
                          source: TaxSource(kind: .manual, importedOn: today)))
    change(&workspace)
    return workspace
}

private func review(_ files: [ImportFile], _ workspace: FinanceWorkspace, choices: TaxImportChoices = TaxImportChoices(),
                    importedOn: String = today) -> TaxImportReview {
    TaxImportReview(files: files, importedOn: importedOn, workspace: workspace, choices: choices)
}

private func heldEntry(statement: HeldMoneyStatement? = nil) -> HeldMoney {
    HeldMoney(id: "held-1", person: "Example Relative", accountLabel: "Example savings", accountLast4: "2345",
              principal: 5_000, heldFrom: "2026-04-02", taxRatePercent: 31.2, statement: statement)
}

private func idfcStatement() throws -> ImportedDocument {
    try DocumentIntake.read(workbook: TestWorkbook.make("Sheet1", BankFixture.idfc()), password: nil, expectingYear: "2026-27")
}

private let debit = [("2026-09-14", 15_000.0)]

@Suite("Tax import: reading files")
struct TaxImportFilesTests {
    private func one(_ kind: TaxImportFileKind = .pdf) -> (TaxImportFiles, Int) {
        var files = TaxImportFiles()
        let id = files.add("example.pdf", kind: kind)
        files.start(id)
        return (files, id)
    }

    @Test("Three wrong passwords and the file is listed as not opened")
    func retries() {
        var (files, id) = one()
        files.finish(id, .locked)
        #expect(files.all[0].state == .locked)
        #expect(!files.isBusy, "waiting for a password is not work in progress")
        for left in [2, 1] {
            files.start(id)
            #expect(files.all[0].state == .reading)
            files.finish(id, .wrongPassword)
            #expect(files.all[0].state == .locked)
            #expect(files.all[0].triesLeft == left)
        }
        files.start(id)
        files.finish(id, .wrongPassword)
        #expect(files.all[0].state == .refused(TaxText.importNotOpened))
        files.start(id)
        #expect(files.all[0].state == .refused(TaxText.importNotOpened), "no fourth try")
    }

    @Test("The right password after a wrong one reads the file")
    func rightAfterWrong() {
        var (files, id) = one()
        files.finish(id, .locked)
        files.start(id)
        files.finish(id, .wrongPassword)
        files.start(id)
        files.finish(id, .read(payslip))
        #expect(files.all[0].state == .read(payslip))
        #expect(files.documents == [ImportFile(fileName: "example.pdf", document: payslip)])
    }

    @Test("A result for a file that is not being read is ignored")
    func stray() {
        var files = TaxImportFiles()
        let id = files.add("a.pdf", kind: .pdf)
        files.finish(id, .read(payslip))
        #expect(files.all[0].state == .waiting && files.isBusy)
        files.finish(99, .read(payslip))
        #expect(files.all.count == 1)
    }

    @Test("A file is told by its bytes")
    func kinds() {
        #expect(TaxImportFileKind(Data("%PDF-1.7 example".utf8)) == .pdf)
        #expect(TaxImportFileKind(Data([0x50, 0x4B, 0x03, 0x04])) == .workbook)
        #expect(TaxImportFileKind(Data()) == .workbook)
        #expect(TaxImportFileKind.workbook.passwordHint == "Your bank's e-mail says what it is.")
        #expect(TaxImportFileKind.pdf.passwordHint
                == "For the AIS it is your PAN in small letters followed by your date of birth as ddmmyyyy.")
    }

    @Test("A workbook's password is asked for, checked and used")
    func workbook() {
        let data = TestOfficeEncryptor.encrypt(TestWorkbook.make("Sheet1", BankFixture.sbi()), password: "Fictional-1")
        #expect(TaxImportReading.workbook(data, password: nil, year: "2026-27") == .locked)
        #expect(TaxImportReading.workbook(data, password: "Fictional-2", year: "2026-27") == .wrongPassword)
        guard case .read(.bankStatement) = TaxImportReading.workbook(data, password: "Fictional-1", year: "2026-27") else {
            Issue.record("not read"); return
        }
        #expect(TaxImportReading.workbook(Data("nothing".utf8), password: nil, year: "2026-27")
                == .refused(TaxText.importRefusal(.notRecognised)))
    }

    @Test("A file of another tax year says which, and that nothing changed")
    func otherYear() {
        let data = TestWorkbook.make("Sheet1", BankFixture.sbi())
        #expect(TaxImportReading.workbook(data, password: nil, year: "2027-28")
                == .refused("This is for 2026-27. Hub is tracking 2027-28, so nothing was changed."))
    }

    @Test("The workbook the app's tests pick reads as written by scripts/make_tax_import_fixture.py")
    func fixture() throws {
        let url = try #require(Bundle.module.url(forResource: "ExampleTaxBankStatement", withExtension: "xlsx",
                                                 subdirectory: "Fixtures"))
        guard case .read(.bankStatement(let statement)) = TaxImportReading.workbook(
            try Data(contentsOf: url), password: nil, year: "2026-27") else {
            Issue.record("not read"); return
        }
        #expect(statement.bank == .sbi && statement.accountLast4 == "2345" && statement.closingBalance == 88_000)
        #expect(statement.savingsInterest.map(\.amount) == [2_000, 1_000])
        #expect(statement.taxPayments == [BankDatedAmount(date: "2026-09-14", amount: 15_000)])
    }

    @Test("A PDF's pages are read, and one that is not known is refused in the reader's words")
    func pages() {
        guard case .read(.payslip) = TaxImportReading.pdf(pages: PayslipFixture.pages(), year: "2026-27") else {
            Issue.record("not read"); return
        }
        #expect(TaxImportReading.pdf(pages: ["Example text"], year: "2026-27")
                == .refused(TaxText.importRefusal(.notRecognised)))
        #expect(TaxImportReading.pdf(pages: ["  ", "\n"], year: "2026-27") == .refused(TaxText.importNoText))
    }
}

@Suite("Tax import: preview and apply")
struct TaxImportReviewTests {
    @Test("Cards come in the planner's order, and Apply merges them in it")
    func ordering() throws {
        let files = [file(ais, "c"), file(bank(), "b"), file(payslip, "a")]
        let made = review(files, workspace())
        #expect(made.cards.map(\.plan.fileName) == ["a", "b", "c"])
        let next = try made.applied(to: workspace())
        var expected = try #require(workspace().taxYear)
        for card in made.cards { expected = expected.merging(card.plan.taxImport).record }
        #expect(next.taxYear == expected)
        #expect(next.taxYear?.payslips.map(\.month) == ["2026-11"])
        #expect(next.taxYear?.lines.count == 1)
    }

    @Test("A payment counts only once it is said to be advance tax, and the answer can be taken back")
    func answering() throws {
        let files = [file(bank(tax: debit))]
        let open = review(files, workspace())
        let question = try #require(open.cards[0].questions.first)
        #expect(question.question.answer == nil && question.canBeUnanswered)
        #expect(try open.applied(to: workspace()).taxYear?.payments.isEmpty == true)

        var choices = TaxImportChoices()
        choices.answers[question.question.id] = .advanceTax
        let answered = review(files, workspace(), choices: choices)
        #expect(answered.cards[0].questions.first?.question.answer == .advanceTax)
        #expect(answered.cards[0].questions.first?.canBeUnanswered == true, "he may still take it back")
        #expect(try answered.applied(to: workspace()).taxYear?.payments.map(\.amount) == [15_000])

        choices.answers[question.question.id] = .somethingElse
        let other = try review(files, workspace(), choices: choices).applied(to: workspace())
        #expect(other.taxYear?.payments.isEmpty == true)
        #expect(other.taxYear?.debitNotes.map(\.answer) == [.somethingElse])
    }

    @Test("One payment seen in two statements is asked once and counted once")
    func askedOnce() throws {
        let files = [file(bank(to: "2026-10-31", tax: debit), "older"), file(bank(tax: debit), "newer")]
        let open = review(files, workspace())
        #expect(open.cards.map(\.questions.count) == [1, 0])
        var choices = TaxImportChoices()
        choices.answers[try #require(open.cards[0].questions.first).question.id] = .advanceTax
        let answered = review(files, workspace(), choices: choices)
        #expect(try answered.applied(to: workspace()).taxYear?.payments.map(\.amount) == [15_000])
        let later = answered.cards[1].plan.rows.filter { $0.label.hasPrefix("Advance tax paid") }
        #expect(later.map(\.state) == [.unchanged], "the later card sees what the earlier one adds")
    }

    @Test("A newer balance updates its account unless switched off")
    func balance() throws {
        let files = [file(bank(balance: 88_000))]
        let made = review(files, workspace())
        let offer = try #require(made.cards[0].balance)
        #expect(offer.isOn)
        #expect(try made.applied(to: workspace()).accounts?.map(\.balance) == [88_000])

        var choices = TaxImportChoices()
        choices.keptBalances.insert(offer.key)
        let off = review(files, workspace(), choices: choices)
        #expect(off.cards[0].balance?.isOn == false)
        #expect(try off.applied(to: workspace()).accounts == nil)
    }

    @Test("Total bank cash is offered when it would differ, and is off until switched on")
    func bankCash() throws {
        let start = workspace {
            $0.bankCash = 650_000
            $0.asOf = "2026-11-01"
            $0.accounts = [BankAccount(id: "idfc-9999", bank: "IDFC FIRST", last4: "9999", balance: 2_000,
                                       asOf: "2026-10-01", fromStatement: true)]
        }
        let files = [file(bank(balance: 88_000))]
        let made = review(files, start)
        let offer = try #require(made.bankCash)
        #expect(!offer.isOn)
        #expect(offer.total == BankCashTotal(bankCash: 90_000, asOf: "2026-10-01"))
        #expect(offer.accounts == ["IDFC FIRST ending 9999", "SBI ending 2345"])
        let kept = try made.applied(to: start)
        #expect(kept.bankCash == 650_000 && kept.asOf == "2026-11-01")

        var choices = TaxImportChoices()
        choices.setsBankCash = true
        let set = try review(files, start, choices: choices).applied(to: start)
        #expect(set.bankCash == 90_000 && set.asOf == "2026-10-01")
        #expect(review(files, set).bankCash == nil, "it now matches")
        #expect(review([file(payslip)], start).bankCash == nil, "no bank statement, no offer")
    }

    @Test("A total leaves the card dues on the day they were read")
    func cardDay() throws {
        let start = workspace { $0.bankCash = 1; $0.cardDues = 0; $0.asOf = "2026-11-01" }
        var choices = TaxImportChoices()
        choices.setsBankCash = true
        let set = try review([file(bank(balance: 88_000))], start, choices: choices).applied(to: start)
        #expect(set.bankCash == 88_000)
        #expect(set.cardsSettledThrough == "2026-11-01")
    }

    @Test("A statement that covers held money updates it unless switched off")
    func held() throws {
        let start = workspace { $0.heldMoney = [heldEntry()] }
        let files = [file(try idfcStatement())]
        let made = review(files, start)
        let offer = try #require(made.cards[0].statements.first)
        #expect(offer.person == "Example Relative" && offer.isOn)
        #expect(try made.applied(to: start).heldMoney?.first?.statement == offer.statement)

        var choices = TaxImportChoices()
        choices.keptStatements.insert(offer.key)
        let off = review(files, start, choices: choices)
        #expect(off.cards[0].statements.first?.isOn == false)
        #expect(try off.applied(to: start).heldMoney?.first?.statement == nil)
    }

    @Test("If any part cannot be applied, nothing is")
    func atomic() throws {
        let start = workspace { $0.heldMoney = [heldEntry()] }
        let made = review([file(try idfcStatement())], start)
        // Changed since the preview: a kept statement that leaves days uncovered cannot be joined.
        var changed = start
        changed.heldMoney = [heldEntry(statement: HeldMoneyStatement(
            importedOn: today, periodFrom: "2027-02-01", periodTo: "2027-02-28",
            balances: [HeldMoneyBalance(date: "2027-02-01", balance: 1)], interestCredits: []))]
        #expect(throws: (any Error).self) { try made.applied(to: changed) }
        var gone = start
        gone.heldMoney = nil
        #expect(throws: TaxImportError.heldMoneyGone) { try made.applied(to: gone) }
        var noYear = start
        noYear.taxYear = nil
        #expect(throws: TaxImportError.noTaxYear) { try made.applied(to: noYear) }
    }

    @Test("Left to pay is shown before and after, as the engine has it")
    func standing() throws {
        let files = [file(bank(tax: debit))]
        var choices = TaxImportChoices()
        choices.answers[try #require(review(files, workspace()).cards[0].questions.first).question.id] = .advanceTax
        let made = review(files, workspace(), choices: choices)
        let standing = try #require(made.standing(workspace(), today: today))
        let was = try #require(workspace().taxYear)
        let before = try #require(TaxEngine.estimate(was, today: today))
        let will = try #require(try made.applied(to: workspace()).taxYear)
        let after = try #require(TaxEngine.estimate(will, today: today))
        #expect(standing.before == TaxImportStanding(before))
        #expect(standing.after == TaxImportStanding(after))
        #expect(standing.before != standing.after)
        #expect(TaxImportStanding(before).title == "Left to pay")
    }

    @Test("The same files a second time change nothing, the same day or later", arguments: [today, "2026-12-31"])
    func again(later: String) throws {
        let start = workspace { $0.heldMoney = [heldEntry()] }
        let files = [file(payslip), file(bank(tax: debit)), file(try idfcStatement()), file(ais)]
        var choices = TaxImportChoices()
        let asked = review(files, start).cards.flatMap(\.questions)
        choices.answers[try #require(asked.first { $0.question.amount == 15_000 }).question.id] = .advanceTax
        let first = review(files, start, choices: choices)
        #expect(!first.isNothingNew)
        let once = try first.applied(to: start)
        #expect(once != start)

        let second = review(files, once, importedOn: later)
        #expect(second.isNothingNew)
        #expect(second.cards.flatMap(\.plan.rows).allSatisfy { $0.state == .unchanged })
        #expect(second.cards.allSatisfy { $0.balance == nil && $0.statements.isEmpty })
        #expect(try second.applied(to: once) == once)
    }

    @Test("Money that may count twice is pointed out")
    func twice() {
        let start = workspace {
            $0.taxYear?.lines = [TaxIncomeLine(
                id: "hand:line-1", kind: .savingsInterest, label: "Example savings", 
                entries: [TaxDatedAmount(date: "2026-09-30", amount: 1_000)],
                source: TaxSource(kind: .manual, importedOn: today))]
        }
        #expect(review([file(bank())], start).cards[0].problems.contains { $0.contains("not counted twice") })
    }

    @Test("A newer file with the same figures is still saved")
    func newerDate() throws {
        let once = try review([file(bank(to: "2026-11-30"))], workspace()).applied(to: workspace())
        let newer = review([file(bank())], once)
        #expect(try newer.applied(to: once) != once)
    }
}

@Suite("Tax import: one payment on two cards")
struct TaxImportSharedPaymentTests {
    private let statement = bank(tax: [("2026-07-04", 15_000)])
    private let paper = ImportedDocument.annualInformationStatement(AnnualInformationStatement(
        taxYear: "2026-27", salary: [], dividends: [], savingsInterest: [], depositInterest: [], otherInterest: [],
        payments: [AnnualInformationStatement.Payment(minorHead: .selfAssessment, total: 15_000, date: "2026-07-04",
                                                      financialYear: "2026-27")],
        paymentsNotCounted: [], paymentParts: 1, propertyTax: []))

    private func said(_ made: TaxImportReview) -> [String] {
        made.cards[0].plan.crossChecks.filter { $0.amount == 15_000 }.map(\.reason)
    }

    @Test("Answering on the AIS's card changes what the statement's card says of the same payment")
    func followsTheAnswer() throws {
        let files = [file(statement), file(paper)]
        let open = review(files, workspace())
        let question = try #require(open.cards[1].questions.first)
        #expect(said(open) == ["The Annual Information Statement shows this is probably tax for last year's return, so it "
            + "is not counted."])

        var choices = TaxImportChoices()
        choices.answers[question.id] = .advanceTax
        #expect(said(review(files, workspace(), choices: choices))
            == ["You said this was advance tax for this year, so it is counted from the Annual Information Statement."])
        choices.answers[question.id] = .somethingElse
        #expect(said(review(files, workspace(), choices: choices)) == ["You said this was something else, so it is not counted."])
    }

    @Test("An answer given before is said the same way on both cards")
    func followsTheSavedAnswer() throws {
        let files = [file(statement), file(paper)]
        var choices = TaxImportChoices()
        choices.answers[try #require(review(files, workspace()).cards[1].questions.first).id] = .lastYearsReturn
        let saved = try review(files, workspace(), choices: choices).applied(to: workspace())
        let again = review(files, saved)
        #expect(said(again) == ["You said this was tax for last year's return, so it is not counted."])
        #expect(try again.applied(to: saved) == saved)
    }
}

@Suite("Tax import: words")
struct TaxImportTextTests {
    @Test("A refused file keeps the reader's sentence; the card's own line is the only one saying nothing is used")
    func refusalOnce() {
        let why = "The last balance is not the statement's closing balance."
        #expect(TaxText.importRefusal(.refused("\(why) Nothing was saved.")) == why)
        #expect(TaxText.importRefusal(.notRecognised).hasSuffix("reports from Groww and INDmoney."))
        // The error itself is worded as before, for the other screens that show it.
        #expect(DocumentIntakeError.notRecognised.localizedDescription.hasSuffix(" Nothing was saved."))
    }

    @Test("Each row says what Apply would do to it")
    func rows() {
        #expect(TaxText.importRow(.new) == "New")
        #expect(TaxText.importRow(.unchanged) == "No change")
        #expect(TaxText.importRow(.changed(old: 100, new: 250)) == "Changed from ₹100")
        #expect(TaxText.importRow(.changed(old: 100, new: 0)) == "Taken out. It was ₹100.")
        #expect(TaxText.importRow(.notCounted("It is outside this tax year."))
                == "Not counted. It is outside this tax year.")
        #expect(TaxText.importUnchanged(1) == "1 figure unchanged")
        #expect(TaxText.importUnchanged(3) == "3 figures unchanged")
    }

    @Test("A figure to look at says so in words, not by colour")
    func checks() {
        let plain = ImportCrossCheck(id: "a", label: "Dividends", amount: 450, reason: "Only a check.", isWarning: false)
        #expect(TaxText.importCheck(plain) == "Dividends: ₹450. Only a check.")
        let warning = ImportCrossCheck(id: "b", label: "Old tax regime", amount: nil, reason: "Look.", isWarning: true)
        #expect(TaxText.importCheck(warning) == "Check this. Old tax regime. Look.")
    }

    @Test("The switches say what they will do")
    func toggles() {
        let update = BankAccountUpdate(bank: .sbi, last4: "2345", balance: 88_000.4, asOf: "2026-12-25")
        #expect(TaxText.importBalance(update) == "Update this account's balance to ₹88,000 as of 25 Dec 2026")
        #expect(TaxText.importBankCash(BankCashTotal(bankCash: 90_000, asOf: "2026-10-01"))
                == "Set total bank cash to ₹90,000 (the oldest balance is from 1 Oct 2026)")
        #expect(TaxText.importStatement("Example Relative") == "Update the statement for Example Relative")
        #expect(TaxText.importCovers(["SBI ending 2345", "IDFC FIRST ending 9999"], typed: 650_000)
                == "This adds up SBI ending 2345 and IDFC FIRST ending 9999. Total bank cash now says ₹6,50,000.")
        #expect(TaxText.importCovers(["SBI ending 2345"], typed: nil)
                == "This adds up SBI ending 2345. Total bank cash is not set now.")
    }

    @Test("A question says where its payment stands")
    func questions() {
        #expect(TaxText.importAnswer(nil) == "Not counted until you say what it was")
        #expect(TaxText.importAnswer(.advanceTax) == "Counted as advance tax")
        #expect(TaxText.importAnswer(.propertyPurchase) == "Not counted")
        #expect(TaxText.importTries(2) == "That password does not open this file. 2 tries left.")
        #expect(TaxText.importTries(1) == "That password does not open this file. 1 try left.")
    }
}

import Foundation

/// From read documents to a previewable plan. The rules that keep the figures right:
/// - a line's id is its source and account, so a newer file updates the same line;
/// - salary comes from the payroll statement and payslips, interest from the bank's own statement, dividends
///   and gains from the brokers; the AIS only checks those, and fills in what none of them covers;
/// - a bank's debit to the tax department is never counted by itself;
/// - nothing is counted twice, whichever order the files are picked in.
/// The preview is worked out by merging into the record, so it cannot disagree with Apply.
public enum ImportPlanner {
    /// One file against the record as it is. For several files use `plan(files:)`, which puts them in the order
    /// that lets one answer for another.
    public static func plan(_ document: ImportedDocument, fileName: String, importedOn: String, record: TaxYearRecord,
                            accounts: [BankAccount], heldMoney: [HeldMoney] = []) -> ImportPlan {
        plan(document, fileName: fileName, context: Context(record: record, accounts: accounts, heldMoney: heldMoney,
                                                            importedOn: importedOn, challans: []))
    }

    /// The plans in the order to apply them, each made against the record as the ones before it leave it.
    public static func plan(files: [ImportFile], importedOn: String, record: TaxYearRecord, accounts: [BankAccount],
                            heldMoney: [HeldMoney] = []) -> [ImportPlan] {
        var context = Context(record: record, accounts: accounts, heldMoney: heldMoney, importedOn: importedOn, challans: [])
        for case .annualInformationStatement(let statement) in files.map(\.document) where statement.taxYear == record.year {
            // Two copies of the AIS list one challan twice, so for each day and sum the longer list stands.
            let listed = challanNotes(statement)
            for (day, challans) in Dictionary(grouping: listed, by: { key($0.note.date, $0.note.amount) }) {
                let held = context.challans.filter { key($0.note.date, $0.note.amount) == day }
                guard challans.count >= held.count else { continue }
                context.challans.removeAll { key($0.note.date, $0.note.amount) == day }
                context.challans += challans
            }
        }
        // The AIS last, so that it checks against every statement and report of the batch; older before newer.
        let ordered = files.enumerated().sorted {
            (order($0.element.document).rank, order($0.element.document).until, $0.offset)
                < (order($1.element.document).rank, order($1.element.document).until, $1.offset)
        }
        return ordered.map { _, file in
            let made = plan(file.document, fileName: file.fileName, context: context)
            context.record = context.record.merging(made.taxImport).record
            if let update = made.accountUpdate {
                let workspace = FinanceWorkspace.holding(context.accounts).applying(update)
                context.accounts = workspace.accounts ?? []
            }
            for held in made.heldMoneyStatements {
                if let index = context.heldMoney.firstIndex(where: { $0.id == held.entryID }),
                   let next = try? context.heldMoney[index].importing(held.statement) {
                    context.heldMoney[index] = next
                }
            }
            return made
        }
    }

    /// The plan with one question answered, or answered anew.
    public static func answering(_ plan: ImportPlan, _ question: ImportQuestion.ID, with answer: ImportAnswer) -> ImportPlan {
        var next = plan
        guard let index = next.questions.firstIndex(where: { $0.id == question }) else { return plan }
        next.questions[index].answer = answer
        next.questions[index].byOwner = true
        assemble(&next)
        return next
    }

    /// The plan with what it says of a payment asked about on another card brought to what is answered there.
    /// `said` holds the batch's questions as they now stand.
    static func following(_ plan: ImportPlan, _ said: [ImportQuestion.ID: ImportQuestion]) -> ImportPlan {
        var next = plan
        for index in next.crossChecks.indices {
            guard let id = next.crossChecks[index].follows, let question = said[id], question.byOwner,
                  let answer = question.answer else { continue }
            next.crossChecks[index].reason = reason(answer, byOwner: true)
        }
        return next
    }

    // MARK: One file

    struct Context {
        var record: TaxYearRecord
        var accounts: [BankAccount]
        var heldMoney: [HeldMoney]
        let importedOn: String
        /// What the AIS files of this batch say each challan was.
        var challans: [BatchChallan]
    }

    struct BatchChallan {
        let note: TaxDebitNote
        /// The question the AIS's plan puts about it, when it puts one.
        let question: ImportQuestion.ID?
    }

    /// What one reader's result comes to, before the preview is worked out.
    struct Draft {
        var fixed: TaxImport
        var crossChecks: [ImportCrossCheck] = []
        var questions: [ImportQuestion] = []
        var accountUpdate: BankAccountUpdate?
        var held: [HeldMoneyStatementImport] = []

        init(_ kind: TaxDocumentKind, id: String, title: String, periodFrom: String? = nil, periodTo: String? = nil,
             importedOn: String) {
            fixed = TaxImport(document: TaxDocumentRecord(id: id, kind: kind, title: title, periodTo: periodTo,
                                                          importedOn: importedOn), periodFrom: periodFrom)
        }

        var source: TaxSource { TaxSource(kind: .document(fixed.document.kind), importedOn: fixed.document.importedOn) }

        mutating func check(_ label: String, _ amount: Double?, _ reason: String, warning: Bool = false,
                            follows: ImportQuestion.ID? = nil) {
            crossChecks.append(ImportCrossCheck(id: "\(fixed.document.id):check:\(crossChecks.count)", label: label,
                                                amount: amount, reason: reason, isWarning: warning, follows: follows))
        }

        mutating func ask(_ id: String, _ date: String, _ amount: Double, answer: ImportAnswer?, byOwner: Bool,
                          replaces: String? = nil) {
            questions.append(ImportQuestion(
                id: id, date: date, amount: amount, text: "What was this payment of \(rupees(amount)) on \(day(date)) for?",
                answer: answer, source: fixed.document.kind, byOwner: byOwner, replaces: replaces))
        }
    }

    private static func plan(_ document: ImportedDocument, fileName: String, context: Context) -> ImportPlan {
        let other = document.otherTaxYear(than: context.record.year)
        var draft: Draft
        if let other {
            draft = Draft(kind(document), id: "otherYear", title: "A file of another tax year", importedOn: context.importedOn)
            draft.fixed.keepsDocument = false
            draft.check("This file", nil,
                        "This file is for tax year \(other), but Hub is working on \(context.record.year), so nothing is changed.",
                        warning: true)
        } else {
            draft = switch document {
            case .payrollStatement(let statement): payroll(statement, context)
            case .payslip(let payslip): self.payslip(payslip, context)
            case .annualInformationStatement(let statement): ais(statement, context)
            case .bankStatement(let statement): bank(statement, context)
            case .growwGains(let gains): groww(gains, context)
            case .indmoneyTaxReport(let report): indmoney(report, context)
            }
        }
        var made = ImportPlan(fileName: fileName, taxImport: draft.fixed, rows: [], crossChecks: draft.crossChecks,
                              questions: draft.questions, mergeWarnings: [], accountUpdate: draft.accountUpdate,
                              heldMoneyStatements: draft.held, wrongTaxYear: other, base: context.record, fixed: draft.fixed)
        assemble(&made)
        return made
    }

    private static func kind(_ document: ImportedDocument) -> TaxDocumentKind {
        switch document {
        case .payrollStatement: .payrollStatement
        case .payslip: .payslip
        case .annualInformationStatement: .annualInformationStatement
        case .bankStatement: .bankStatement
        case .growwGains: .brokerGains
        case .indmoneyTaxReport: .consolidatedTaxReport
        }
    }

    private static func order(_ document: ImportedDocument) -> (rank: Int, until: String) {
        switch document {
        case .growwGains(let gains): (0, gains.periodTo)
        case .indmoneyTaxReport: (1, "")
        case .payrollStatement(let statement): (2, statement.asOfMonth)
        case .payslip(let payslip): (3, payslip.month)
        case .bankStatement(let statement): (4, statement.periodTo)
        case .annualInformationStatement: (5, "")
        }
    }

    // MARK: The import and its preview

    /// Puts the answers into the import and compares the record merged with it against the record as it is.
    static func assemble(_ plan: inout ImportPlan) {
        var incoming = plan.fixed
        let base = plan.base
        for question in plan.questions {
            guard let answer = question.answer else { continue }
            incoming.debitNotes.append(TaxDebitNote(date: question.date, amount: question.amount, answer: answer,
                                                    byOwner: question.byOwner,
                                                    debit: question.source == .bankStatement ? question.id : nil))
            if answer == .advanceTax {
                incoming.payments.append(TaxPayment(
                    id: question.id, kind: .advanceTax, date: question.date, amount: question.amount,
                    source: TaxSource(kind: .document(question.source), importedOn: incoming.document.importedOn)))
            }
        }
        // A debit that is no longer advance tax takes out the payment counted for it.
        for question in plan.questions where question.source == .bankStatement {
            guard let answer = question.answer, answer != .advanceTax else { continue }
            incoming.removedPaymentIDs += base.payments.filter {
                $0.source.kind != .manual && ($0.id == question.id || $0.id == question.replaces)
            }.map(\.id)
        }
        // For a challan, a payment counted earlier comes out when the answers for its day and sum no longer
        // cover it. A debit that is another payment than the challan is left alone.
        let challans = plan.questions.filter { $0.source != .bankStatement }
        var done = Set<String>()
        for question in challans where done.insert(key(question.date, question.amount)).inserted {
            let alike = challans.filter { key($0.date, $0.amount) == key(question.date, question.amount) }
            let held = base.payments.filter {
                $0.source.kind != .manual && isChallan($0, date: question.date, amount: question.amount)
                    && !incoming.removedPaymentIDs.contains($0.id)
                    && (!TaxDebitID.namesAccount($0.id) || base.challanCanBe($0.id, date: $0.date, amount: $0.amount))
            }
            let no = alike.filter { $0.answer != nil && $0.answer != .advanceTax }.count
            let yes = alike.filter { $0.answer == .advanceTax }.count
            let surplus = max(min(no, held.count - yes), 0)
            incoming.removedPaymentIDs += held.suffix(surplus).map(\.id)
        }
        let result = base.merging(incoming)
        plan.taxImport = incoming
        plan.mergeWarnings = result.warnings
        plan.rows = rows(base, result, incoming)
    }

    private static func rows(_ before: TaxYearRecord, _ result: TaxMergeResult,
                             _ incoming: TaxImport) -> [ImportPreviewRow] {
        let after = result.record, warnings = result.warnings
        var rows: [ImportPreviewRow] = []
        func add(_ id: String, _ label: String, old: Double?, new: Double) {
            let state: ImportPreviewRow.State = if let old {
                abs(old - new) < 0.005 ? .unchanged : .changed(old: old, new: new)
            } else {
                .new
            }
            rows.append(ImportPreviewRow(id: id, label: label, amount: new, state: state))
        }
        func leave(_ id: String, _ label: String, _ amount: Double, _ why: String) {
            rows.append(ImportPreviewRow(id: id, label: label, amount: amount, state: .notCounted(why)))
        }

        if let salary = incoming.salary {
            let fields: [(String, String, (TaxSalary) -> Double)] = [
                ("salary:taxable", "Taxable salary for the year", \.taxableIncome),
                ("salary:tax", "Tax payroll will deduct this year", \.taxForYear),
                ("salary:cut", "Tax deducted from salary so far", \.taxCutToDate)
            ]
            for (id, label, value) in fields {
                if after.salary == salary {
                    add(id, label, old: before.salary.map(value), new: value(salary))
                } else {
                    leave(id, label, value(salary), warnings.contains(.handSalaryKept)
                          ? "You entered the salary by hand, so your figures are kept." : "A newer payroll statement is already in.")
                }
            }
        }
        for payslip in incoming.payslips {
            let label = "Tax on the \(HeldMoneyText.month(payslip.month)) payslip"
            if after.payslips.contains(payslip) {
                add("payslip:\(payslip.month)", label, old: before.payslips.first { $0.month == payslip.month }?.incomeTax,
                    new: payslip.incomeTax)
            } else {
                leave("payslip:\(payslip.month)", label, payslip.incomeTax,
                      warnings.contains(.handPayslipKept(month: payslip.month))
                          ? "You entered this payslip by hand, so it is kept." : "A later copy of this payslip is already in.")
            }
        }
        for line in incoming.lines {
            let old = before.lines.first { $0.id == line.id }.map { $0.amount(in: before.year) }
            guard let kept = after.lines.first(where: { $0.id == line.id }) else {
                leave(line.id, line.label, line.amount, "It is outside this tax year.")
                continue
            }
            if kept.source.kind == .manual, line.source.kind != .manual {
                leave(line.id, line.label, line.amount(in: after.year), "You entered this by hand, so your figure is kept.")
            } else {
                add(line.id, line.label, old: old, new: kept.amount(in: after.year))
            }
        }
        for line in before.lines where incoming.removedLineIDs.contains(line.id) && !after.lines.contains(where: { $0.id == line.id }) {
            add(line.id, line.label, old: line.amount(in: before.year), new: 0)
        }

        // A payment given a newer form of id is the same payment, not a new one.
        let known = Set(before.payments.map(\.id)).union(result.renamed)
        var added = after.payments.filter { !known.contains($0.id) }
        var held = after.payments.filter { known.contains($0.id) }
        for (index, payment) in incoming.payments.enumerated() {
            let id = "payment:\(index)", label = label(payment)
            if let found = added.firstIndex(where: { $0.date == payment.date && abs($0.amount - payment.amount) < 0.005 && $0.kind == payment.kind }) {
                added.remove(at: found)
                add(id, label, old: nil, new: payment.amount)
            } else if let found = held.firstIndex(where: { $0.date == payment.date && abs($0.amount - payment.amount) < 0.005 }) {
                held.remove(at: found)
                add(id, label, old: payment.amount, new: payment.amount)
            } else {
                leave(id, label, payment.amount, "It is outside this tax year.")
            }
        }
        for payment in before.payments where incoming.removedPaymentIDs.contains(payment.id)
            && !after.payments.contains(where: { $0.id == payment.id }) {
            add("removed:\(payment.id)", label(payment), old: payment.amount, new: 0)
        }
        return rows
    }

    private static func label(_ payment: TaxPayment) -> String {
        let what = switch payment.kind {
        case .advanceTax: "Advance tax paid"
        case .selfAssessment: "Self-assessment tax paid"
        case .taxDeductedElsewhere: "Tax already deducted"
        case .foreignTax: "Tax withheld abroad"
        }
        return "\(what) on \(day(payment.date))"
    }

    // MARK: Words and matching

    static func rupees(_ value: Double) -> String { Rupees.text(value.rounded(.toNearestOrAwayFromZero)) }

    static func day(_ date: String) -> String { HeldMoneyText.date(date) }

    /// An advance or self-assessment payment of this day and sum: the two a bank debit can be.
    static func isChallan(_ payment: TaxPayment, date: String, amount: Double) -> Bool {
        (payment.kind == .advanceTax || payment.kind == .selfAssessment) && payment.date == date
            && abs(payment.amount - amount) < 0.005
    }

    /// For ids: one day's payment of one sum.
    static func key(_ date: String, _ amount: Double) -> String { "\(date):\(Int(saturating: (amount * 100).rounded()))" }
}

extension FinanceWorkspace {
    /// A workspace with only these accounts, to apply a batch's balances one after another.
    static func holding(_ accounts: [BankAccount]) -> FinanceWorkspace {
        var workspace = FinanceWorkspace()
        workspace.accounts = accounts
        return workspace
    }
}

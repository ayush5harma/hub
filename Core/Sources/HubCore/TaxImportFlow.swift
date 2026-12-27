import Foundation

// "Update from files" apart from its views and PDFKit, so it is tested with `swift test`: which files are
// read, what their plans come to with the owner's answers and choices, and what Apply saves. ImportPlanner
// makes the plans; nothing here works a tax figure out.

// MARK: Reading

/// What one try at reading a file came to. No case keeps the password that was tried.
public enum TaxImportReading: Equatable, Sendable {
    case read(ImportedDocument)
    /// Protected, and no password was given.
    case locked
    case wrongPassword
    /// Why, in the owner's words.
    case refused(String)

    public static func workbook(_ data: Data, password: String?, year: String) -> TaxImportReading {
        attempt { try DocumentIntake.read(workbook: data, password: password, expectingYear: year) }
    }

    /// The pages of a PDF already opened, and unlocked, by the app.
    public static func pdf(pages: [String], year: String) -> TaxImportReading {
        guard pages.contains(where: { !$0.allSatisfy(\.isWhitespace) }) else { return .refused(TaxText.importNoText) }
        return attempt { try DocumentIntake.read(pdfPages: pages, expectingYear: year) }
    }

    private static func attempt(_ read: () throws -> ImportedDocument) -> TaxImportReading {
        do {
            return .read(try read())
        } catch DocumentIntakeError.passwordNeeded {
            return .locked
        } catch DocumentIntakeError.wrongPassword {
            return .wrongPassword
        } catch let error as DocumentIntakeError {
            return .refused(TaxText.importRefusal(error))
        } catch {
            return .refused(error.localizedDescription)
        }
    }
}

/// Told from the bytes: a file name says nothing reliable.
public enum TaxImportFileKind: Equatable, Sendable {
    case pdf, workbook

    public init(_ data: Data) {
        // A PDF's header may follow a few stray bytes.
        self = data.prefix(1_024).range(of: Data("%PDF".utf8)) == nil ? .workbook : .pdf
    }

    public var passwordHint: String {
        switch self {
        case .pdf: "For the AIS it is your PAN in small letters followed by your date of birth as ddmmyyyy."
        case .workbook: "Your bank's e-mail says what it is."
        }
    }
}

public struct TaxImportFile: Identifiable, Equatable, Sendable {
    public enum State: Equatable, Sendable {
        case waiting, reading
        /// Waiting for its password.
        case locked
        case read(ImportedDocument)
        case refused(String)
    }

    public let id: Int
    /// Shown while the screen is open; never stored.
    public let name: String
    public let kind: TaxImportFileKind
    public internal(set) var state: State
    public internal(set) var wrongTries = 0

    public var triesLeft: Int { max(TaxImportFiles.passwordTries - wrongTries, 0) }
}

/// The files picked so far and how far each has got.
public struct TaxImportFiles: Equatable, Sendable {
    public static let passwordTries = 3

    public private(set) var all: [TaxImportFile] = []

    public init() {}

    @discardableResult public mutating func add(_ name: String, kind: TaxImportFileKind) -> Int {
        let id = (all.last?.id ?? -1) + 1
        all.append(TaxImportFile(id: id, name: name, kind: kind, state: .waiting))
        return id
    }

    /// A file that could not even be taken in.
    public mutating func addRefused(_ name: String, why: String) {
        add(name, kind: .workbook)
        all[all.count - 1].state = .refused(why)
    }

    public mutating func start(_ id: Int) {
        change(id) { if $0.state == .waiting || $0.state == .locked { $0.state = .reading } }
    }

    public mutating func finish(_ id: Int, _ reading: TaxImportReading) {
        change(id) { file in
            guard file.state == .reading else { return }
            switch reading {
            case .read(let document): file.state = .read(document)
            case .locked: file.state = .locked
            case .refused(let why): file.state = .refused(why)
            case .wrongPassword:
                file.wrongTries += 1
                file.state = file.triesLeft == 0 ? .refused(TaxText.importNotOpened) : .locked
            }
        }
    }

    /// Something is still being read. A file waiting for its password is not.
    public var isBusy: Bool { all.contains { $0.state == .waiting || $0.state == .reading } }

    /// The files read, in the order picked.
    public var documents: [ImportFile] {
        all.compactMap { file in
            if case .read(let document) = file.state { ImportFile(fileName: file.name, document: document) } else { nil }
        }
    }

    private mutating func change(_ id: Int, _ body: (inout TaxImportFile) -> Void) {
        if let index = all.firstIndex(where: { $0.id == id }) { body(&all[index]) }
    }
}

// MARK: The preview

/// What the owner has said and switched on the preview. Kept apart from the plans, so that reading one more
/// file plans the batch again without losing any of it.
public struct TaxImportChoices: Equatable, Sendable {
    public var answers: [ImportQuestion.ID: ImportAnswer] = [:]
    /// Balance and statement updates are on until switched off.
    public var keptBalances: Set<String> = []
    public var keptStatements: Set<String> = []
    /// Off until switched on.
    public var setsBankCash = false

    public init() {}
}

public struct TaxImportQuestion: Equatable, Identifiable, Sendable {
    public let question: ImportQuestion
    /// Nothing was known about the payment, so it may be left unanswered.
    public let canBeUnanswered: Bool
    public var id: ImportQuestion.ID { question.id }
}

public struct TaxImportBalance: Equatable, Sendable {
    public let key: String
    public let update: BankAccountUpdate
    public let isOn: Bool
}

public struct TaxImportStatementOffer: Equatable, Identifiable, Sendable {
    public let key: String
    public let entryID: String
    public let person: String
    public let statement: HeldMoneyStatement
    public let isOn: Bool
    public var id: String { key }
}

/// One file of the preview.
public struct TaxImportCard: Equatable, Identifiable, Sendable {
    /// Its place in the order of applying.
    public let id: Int
    public let plan: ImportPlan
    /// Those not already asked on an earlier card.
    public let questions: [TaxImportQuestion]
    public let balance: TaxImportBalance?
    public let statements: [TaxImportStatementOffer]
    /// What should be looked at: money that may count twice or falls outside the year, and held money that
    /// cannot be updated.
    public let problems: [String]
    /// What needs nothing done.
    public let notes: [String]

    /// Nothing on this card would change a figure.
    public var isNothingNew: Bool {
        balance == nil && statements.isEmpty && plan.rows.allSatisfy { row in
            switch row.state {
            case .new, .changed: false
            case .unchanged, .notCounted: true
            }
        }
    }
}

public struct TaxImportBankCash: Equatable, Sendable {
    public let total: BankCashTotal
    /// What "total bank cash" says now.
    public let typed: Double?
    /// The accounts the sum covers.
    public let accounts: [String]
    public let isOn: Bool
}

/// Where the year's tax stands.
public struct TaxImportStanding: Equatable, Sendable {
    public let title: String
    public let amount: Double

    public init(_ estimate: TaxEstimate) {
        let refund = estimate.refundDue >= 0.5
        title = refund ? "Refund due" : "Left to pay"
        amount = refund ? estimate.refundDue : estimate.leftToPay
    }
}

public enum TaxImportError: Error, Equatable, LocalizedError {
    case noTaxYear
    case heldMoneyGone

    public var errorDescription: String? {
        switch self {
        case .noTaxYear: "There is no tax year to update."
        case .heldMoneyGone: "Money held for someone was removed while this was open."
        }
    }
}

/// The preview of a batch of read files against the plan as it is, and the Apply that matches it.
public struct TaxImportReview: Equatable, Sendable {
    public let cards: [TaxImportCard]
    /// Nil when there is nothing to offer.
    public let bankCash: TaxImportBankCash?
    private let year: String?

    public init(files: [ImportFile], importedOn: String, workspace: FinanceWorkspace,
                choices: TaxImportChoices = TaxImportChoices()) {
        guard var record = workspace.taxYear, !files.isEmpty else {
            cards = []; bankCash = nil; year = workspace.taxYear?.year
            return
        }
        year = record.year
        let planned = ImportPlanner.plan(files: files, importedOn: importedOn, record: record,
                                         accounts: workspace.accounts ?? [], heldMoney: workspace.heldMoney ?? [])
        var running = workspace
        var asked = Set<ImportQuestion.ID>()
        var made: [TaxImportCard] = []
        // Every question as it now stands: a card may speak of a payment another card asks about.
        var said: [ImportQuestion.ID: ImportQuestion] = [:]
        for question in planned.flatMap(\.questions) {
            var now = question
            if let answer = choices.answers[question.id] { now.answer = answer; now.byOwner = true }
            said[question.id] = now
        }
        for (index, first) in planned.enumerated() {
            var plan = ImportPlanner.following(first, said)
            // Against the record as the cards above leave it, answers included, so a card never calls a figure
            // new that an earlier one adds.
            plan.base = record
            let open = Set(first.questions.filter { $0.answer == nil }.map(\.id))
            for question in first.questions {
                if let answer = choices.answers[question.id] { plan = ImportPlanner.answering(plan, question.id, with: answer) }
            }
            ImportPlanner.assemble(&plan)
            record = record.merging(plan.taxImport).record

            var balance: TaxImportBalance?
            if let update = plan.accountUpdate, running.applying(update) != running {
                let key = "\(update.id)|\(update.asOf)"
                balance = TaxImportBalance(key: key, update: update, isOn: !choices.keptBalances.contains(key))
                if balance?.isOn == true { running = running.applying(update) }
            }

            var statements: [TaxImportStatementOffer] = [], notes: [String] = []
            // A figure entered by hand and kept is already said on its row.
            var problems = plan.mergeWarnings.compactMap { warning -> String? in
                switch warning {
                case .handLineKept, .handSalaryKept, .handPayslipKept: nil
                case .alsoEnteredByHand, .salaryOutsideYear, .payslipOutsideYear, .paymentOutsideYear: TaxText.warning(warning)
                }
            }
            for held in plan.heldMoneyStatements {
                guard let place = running.heldMoney?.firstIndex(where: { $0.id == held.entryID }),
                      let entry = running.heldMoney?[place] else { continue }
                do {
                    let next = try entry.importing(held.statement)
                    guard Self.figures(next.statement) != Self.figures(entry.statement) else {
                        notes.append(TaxText.importStatementCovered(entry.person))
                        continue
                    }
                    let key = "\(held.entryID)|\(held.statement.periodFrom)|\(held.statement.periodTo)"
                    let isOn = !choices.keptStatements.contains(key)
                    statements.append(TaxImportStatementOffer(key: key, entryID: held.entryID, person: entry.person,
                                                              statement: held.statement, isOn: isOn))
                    if isOn { running.heldMoney?[place] = next }
                } catch {
                    problems.append("Money held for \(entry.person): \(error.localizedDescription)")
                }
            }

            made.append(TaxImportCard(
                id: index, plan: plan,
                questions: plan.questions.filter { asked.insert($0.id).inserted }
                    .map { TaxImportQuestion(question: $0, canBeUnanswered: open.contains($0.id)) },
                balance: balance, statements: statements, problems: problems, notes: notes))
        }
        cards = made

        var offer: TaxImportBankCash?
        if made.contains(where: { $0.plan.taxImport.document.kind == .bankStatement && $0.plan.wrongTaxYear == nil }),
           let total = running.accountsTotal,
           workspace.bankCash.map({ abs($0 - total.bankCash) >= 0.5 }) ?? true {
            let accounts = (running.accounts ?? []).map { $0.bank + ($0.last4.map { " ending \($0)" } ?? "") }
            offer = TaxImportBankCash(total: total, typed: workspace.bankCash, accounts: accounts, isOn: choices.setsBankCash)
        }
        bankCash = offer
    }

    /// The workspace with everything on the preview applied, or an error and nothing applied. Files that only
    /// repeat what is there leave it exactly as it was.
    public func applied(to workspace: FinanceWorkspace) throws -> FinanceWorkspace {
        guard var record = workspace.taxYear, record.year == year else { throw TaxImportError.noTaxYear }
        var next = workspace
        for card in cards where card.plan.wrongTaxYear == nil {
            record = record.merging(card.plan.taxImport).record
            if let balance = card.balance, balance.isOn { next = next.applying(balance.update) }
            for offer in card.statements where offer.isOn {
                guard let place = next.heldMoney?.firstIndex(where: { $0.id == offer.entryID }),
                      let entry = next.heldMoney?[place] else { throw TaxImportError.heldMoneyGone }
                next.heldMoney?[place] = try entry.importing(offer.statement)
            }
        }
        next.taxYear = record
        if bankCash?.isOn == true, let total = next.accountsTotal {
            // The card dues keep the day they were read, so a newer statement does not mark bills paid.
            next.setBankBalance(total.bankCash, asOf: total.asOf)
        }
        var before = workspace, after = next
        before.taxYear = before.taxYear?.ignoringImportDates
        after.taxYear = after.taxYear?.ignoringImportDates
        return before == after ? workspace : next
    }

    /// Left to pay as it is and as Apply would leave it; nil without a tax year that has rules.
    public func standing(_ workspace: FinanceWorkspace, today: String)
        -> (before: TaxImportStanding, after: TaxImportStanding)? {
        guard let record = workspace.taxYear else { return nil }
        let next = (try? applied(to: workspace))?.taxYear ?? record
        guard let before = TaxEngine.estimate(record, today: today), let after = TaxEngine.estimate(next, today: today) else { return nil }
        return (TaxImportStanding(before), TaxImportStanding(after))
    }

    /// No figure, balance or statement would change.
    public var isNothingNew: Bool { cards.allSatisfy(\.isNothingNew) && bankCash?.isOn != true }

    /// A statement without the day it was imported, to tell a new one from the same one again.
    private static func figures(_ statement: HeldMoneyStatement?) -> HeldMoneyStatement? {
        var next = statement
        next?.importedOn = ""
        return next
    }
}

extension TaxYearRecord {
    /// The record without the days its figures were imported on.
    var ignoringImportDates: TaxYearRecord {
        var next = self
        next.salary?.source.importedOn = ""
        for index in next.payslips.indices { next.payslips[index].source.importedOn = "" }
        for index in next.lines.indices { next.lines[index].source.importedOn = "" }
        for index in next.payments.indices { next.payments[index].source.importedOn = "" }
        for index in next.documents.indices { next.documents[index].importedOn = "" }
        return next
    }
}

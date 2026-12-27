import Foundation

// What the preview of an import shows, before anything is saved.

/// One figure the import gives, and what Apply would do to it.
public struct ImportPreviewRow: Equatable, Identifiable, Sendable {
    public enum State: Equatable, Sendable {
        case new
        case changed(old: Double, new: Double)
        case unchanged
        /// Why the figure is left as it was.
        case notCounted(String)
    }

    public let id: String
    public let label: String
    public let amount: Double
    public let state: State
}

/// A figure seen in the file and deliberately not counted, or taken out, with the reason.
public struct ImportCrossCheck: Equatable, Identifiable, Sendable {
    public let id: String
    public let label: String
    public let amount: Double?
    public internal(set) var reason: String
    /// Something the owner should look at, because the total may be short.
    public let isWarning: Bool
    /// The question on another card about the same payment, whose answer this reason has to agree with.
    var follows: ImportQuestion.ID? = nil
}

/// Money sent to the tax department that only the owner can explain.
public struct ImportQuestion: Equatable, Identifiable, Sendable {
    public typealias ID = String
    public let id: ID
    public let date: String
    public let amount: Double
    public let text: String
    /// Nil until answered. Filled in already when he has answered before, or the AIS suggests an answer.
    public var answer: ImportAnswer?
    /// Whose payment it is if it counts, and whether the answer is the owner's.
    let source: TaxDocumentKind
    var byOwner: Bool
    /// The id a payment already counted for this debit was saved under by an earlier build.
    var replaces: String? = nil
}

/// A statement for one held-money entry, ready for `HeldMoney.importing`.
public struct HeldMoneyStatementImport: Equatable, Sendable {
    public let entryID: String
    public let statement: HeldMoneyStatement
    public init(entryID: String, statement: HeldMoneyStatement) {
        self.entryID = entryID; self.statement = statement
    }
}

public struct ImportPlan: Equatable, Sendable {
    /// For the preview only: a file's name is never stored.
    public let fileName: String
    /// What Apply merges into the record (`TaxYearRecord.merging`).
    public internal(set) var taxImport: TaxImport
    public internal(set) var rows: [ImportPreviewRow]
    public internal(set) var crossChecks: [ImportCrossCheck]
    public internal(set) var questions: [ImportQuestion]
    public internal(set) var mergeWarnings: [TaxMergeWarning]
    /// For `FinanceWorkspace.applying`; nil when there is no newer balance.
    public let accountUpdate: BankAccountUpdate?
    public let heldMoneyStatements: [HeldMoneyStatementImport]
    /// The file's own tax year when it is another one; such a plan changes nothing.
    public let wrongTaxYear: String?
    /// The record the plan is compared against, and the import without the questions' answers. The preview of
    /// a batch moves `base` on as earlier files are answered (TaxImportReview).
    var base: TaxYearRecord
    let fixed: TaxImport
}

/// A file of one batch.
public struct ImportFile: Equatable, Sendable {
    public let fileName: String
    public let document: ImportedDocument
    public init(fileName: String, document: ImportedDocument) {
        self.fileName = fileName; self.document = document
    }
}

extension ImportAnswer {
    public var title: String {
        switch self {
        case .advanceTax: "Advance tax for this year"
        case .lastYearsReturn: "Tax for last year's return"
        case .propertyPurchase: "Tax deducted on a property purchase"
        case .somethingElse: "Something else"
        }
    }
}

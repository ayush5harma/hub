import Foundation

/// What the Annual Information Statement says about one tax year. No PAN, account number or identifier of a
/// source is carried: a source is its name.
public struct AnnualInformationStatement: Equatable, Sendable {
    /// A source that deducted tax at source (the part on tax deducted or collected). `code` is the statement's information code, "TDS-392".
    public struct Deduction: Equatable, Sendable {
        public let code: String
        public let source: String
        /// Paid or credited to the owner, as the statement totals it.
        public let amount: Double
        public let taxDeducted: Double
        /// Each payment or credit that is still active, with its date.
        public let entries: [TaxDocumentAmount]

        public init(code: String, source: String, amount: Double, taxDeducted: Double, entries: [TaxDocumentAmount]) {
            self.code = code
            self.source = source
            self.amount = amount
            self.taxDeducted = taxDeducted
            self.entries = entries
        }
    }

    /// One challan (the part on payment of taxes).
    public struct Payment: Equatable, Sendable {
        public enum MinorHead: Equatable, Sendable {
            case advanceTax, selfAssessment
            /// The head as printed.
            case other(String)
        }

        public let minorHead: MinorHead
        public let total: Double
        /// The day of deposit, yyyy-MM-dd.
        public let date: String
        public let financialYear: String

        public init(minorHead: MinorHead, total: Double, date: String, financialYear: String) {
            self.minorHead = minorHead
            self.total = total
            self.date = date
            self.financialYear = financialYear
        }

        /// Self-assessment tax deposited from April to July of the financial year the challan names is usually the
        /// year before's tax, paid when its return was filed. The paper does not say, so it is only flagged.
        public var mayBelongToPreviousYear: Bool {
            let start = financialYear.prefix(4)
            return minorHead == .selfAssessment && date >= "\(start)-04-01" && date <= "\(start)-07-31"
        }
    }

    /// Tax on a sale of property. It is kept apart because only one side of it is the owner's own credit.
    public struct PropertyTax: Equatable, Sendable {
        public enum Side: String, Equatable, Sendable {
            /// A buyer deducted it from what the owner was paid: the owner's credit.
            case deductedFromOwner
            /// The owner deducted and deposited it as a buyer: the seller's credit, not the owner's.
            case paidByOwner
        }

        /// One payment can be listed both ways, so the two are never to be added together.
        public enum Record: String, Equatable, Sendable {
            /// The entry in the part on tax deducted.
            case deduction
            /// The challan it was deposited with, in the part on payment of taxes.
            case challan
        }

        public let side: Side
        public let reportedIn: Record
        public let source: String
        public let tax: Double
        public let date: String

        public init(side: Side, reportedIn: Record, source: String, tax: Double, date: String) {
            self.side = side
            self.reportedIn = reportedIn
            self.source = source
            self.tax = tax
            self.date = date
        }
    }

    public let taxYear: String
    public let salary: [Deduction]
    public let dividends: [Deduction]
    /// Tax deducted on anything else, such as interest. The interest itself is in the SFT figures.
    public let otherDeductions: [Deduction]
    public let savingsInterest: [TaxDocumentAmount]
    public let depositInterest: [TaxDocumentAmount]
    /// SFT-016 interest that is neither savings nor a term deposit.
    public let otherInterest: [TaxDocumentAmount]
    /// Advance and self-assessment tax of this tax year.
    public let payments: [Payment]
    /// Challans of another year or head, reported and not counted.
    public let paymentsNotCounted: [Payment]
    /// How many parts of the statement are titled as payment of taxes. At 0 payments were never looked for,
    /// which is not the same as none having been made.
    public let paymentParts: Int
    public let propertyTax: [PropertyTax]
    /// Information codes among the specified transactions that Hub does not read, such as "SFT-015" or "SFT-18(Pur)".
    public let unreadCodes: [String]

    public init(taxYear: String, salary: [Deduction] = [], dividends: [Deduction] = [], otherDeductions: [Deduction] = [],
                savingsInterest: [TaxDocumentAmount] = [], depositInterest: [TaxDocumentAmount] = [],
                otherInterest: [TaxDocumentAmount] = [], payments: [Payment] = [], paymentsNotCounted: [Payment] = [], paymentParts: Int = 0,
                propertyTax: [PropertyTax] = [], unreadCodes: [String] = []) {
        self.taxYear = taxYear
        self.salary = salary
        self.dividends = dividends
        self.otherDeductions = otherDeductions
        self.savingsInterest = savingsInterest
        self.depositInterest = depositInterest
        self.otherInterest = otherInterest
        self.payments = payments
        self.paymentsNotCounted = paymentsNotCounted
        self.paymentParts = paymentParts
        self.propertyTax = propertyTax
        self.unreadCodes = unreadCodes
    }
}

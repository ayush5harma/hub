import Foundation

/// User-entered values stay optional until confirmed. Amounts are INR.
public struct FinanceWorkspace: Codable, Equatable, Sendable {
    /// Cash in the bank, all accounts together, read on `asOf`. The one stored copy: the forecast, the
    /// purchase figures and every screen read this. Negative when overdrawn.
    public var bankCash: Double? { didSet { if bankCash != oldValue { balanceSource = nil } } }
    public var cardDues: Double? { didSet { if cardDues != oldValue { cardDuesAsOf = nil } } }
    /// The day the snapshot was read. Entering a new day here dates the card dues with it too;
    /// `setBankBalance` moves the balance's day alone.
    public var asOf = "" { didSet { if asOf != oldValue { cardDuesAsOf = nil } } }
    /// The day the card dues were read, when it is not `asOf`: a new balance must not make old dues look new.
    public private(set) var cardDuesAsOf: String? = nil
    /// Where the bank balance came from, in words. Nil falls back to `sourceNote`.
    public var balanceSource: String? = nil
    public var sourceNote = ""
    public var cards: [FinanceCard] = []
    public var referenceSections: [FinanceReferenceSection]? = nil
    public var repayment = RepaymentInputs()
    /// The roadmap as saved: everything but its starting balance, which is the bank balance above.
    private(set) var savedRoadmap: FinanceRoadmap? = nil
    /// Money held for others in the owner's savings accounts (HeldMoney). Absent in plans saved before it existed.
    public var heldMoney: [HeldMoney]? = nil
    /// The figures "Tax this year" is worked from (TaxYearRecord). Absent in plans saved before it existed.
    public var taxYear: TaxYearRecord? = nil
    /// Each bank account's balance (BankAccount). Absent in plans saved before it existed.
    public var accounts: [BankAccount]? = nil
    /// The search for a higher-paying job (JobSwitchWorkspace). Absent in plans saved before it existed.
    public var jobSwitch: JobSwitchWorkspace? = nil
    public init() {}

    /// Written by hand only because the roadmap is stored under another name; a stored field left out
    /// of this list is not saved (BankBalanceTests compares the two).
    enum CodingKeys: String, CodingKey, CaseIterable {
        case bankCash, cardDues, asOf, cardDuesAsOf, balanceSource, sourceNote, cards, referenceSections, repayment
        case savedRoadmap = "roadmap"
        case heldMoney, taxYear, accounts, jobSwitch
    }

    /// Month-by-month inflows, outflows and milestones. Absent in plans saved before it existed. Its
    /// `openingBalance` is the bank balance: reading it gives `bankCash` on `asOf`, writing a different
    /// one saves those.
    public var roadmap: FinanceRoadmap? {
        get {
            guard var roadmap = savedRoadmap else { return nil }
            roadmap.openingBalance = openingBalance
            return roadmap
        }
        set {
            var next = newValue
            if let given = next?.openingBalance, given != openingBalance {
                if given.amount != bankCash || given.asOf != asOf { setBankBalance(given.amount, asOf: given.asOf) }
                balanceSource = given.source
            }
            next?.openingBalance = nil
            savedRoadmap = next
        }
    }

    /// The bank balance as the forecast takes it. An amount with no day is not dated for it.
    private var openingBalance: RoadmapBalance? {
        guard let bankCash, HealthEngine.date(asOf) != nil else { return nil }
        return RoadmapBalance(amount: bankCash, asOf: asOf, source: balanceSource ?? sourceNote)
    }

    /// A new bank balance, read on `day`. The card dues keep the day they were read.
    public mutating func setBankBalance(_ amount: Double?, asOf day: String, source: String? = nil) {
        let duesDay = cardDuesAsOf ?? asOf
        bankCash = amount
        asOf = day
        cardDuesAsOf = cardDues != nil && duesDay != day ? duesDay : nil
        if let source { balanceSource = source }
    }

    /// The day the card dues say nothing is owed on any card: every bill whose statement closed on or
    /// before it is paid, so the card schedule does not show it as due (owner, 25 Dec 2026: the pin showed a
    /// bill he had already paid). Nil when card dues are not entered, are above zero, or the day is unreadable.
    public var cardsSettledThrough: String? {
        let day = cardDuesAsOf ?? asOf
        guard let cardDues, abs(cardDues) < 0.5, HealthEngine.date(day) != nil else { return nil }
        return day
    }
}

extension PlanData {
    /// The purchase calculations' inputs, with the one bank balance in place of their own cash figure
    /// once it is entered.
    public var purchaseInputs: PurchaseInputs {
        var inputs = inputs
        // Overdrawn is nothing to spend; the purchase sums take no negative cash.
        if let cash = financeWorkspace?.bankCash { inputs.bankCash = max(0, cash) }
        return inputs
    }
}

public struct FinanceReferenceSection: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var title: String
    public var body: String
    public init(id: String, title: String, body: String) {
        self.id = id; self.title = title; self.body = body
    }
}

public struct FinanceCard: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var outstanding: Double?
    public var dueDate: String?
    public var note: String
    public init(id: String = UUID().uuidString, name: String, outstanding: Double? = nil,
                dueDate: String? = nil, note: String = "") {
        self.id = id; self.name = name; self.outstanding = outstanding
        self.dueDate = dueDate; self.note = note
    }
}

/// The Home loan page once ran on these hand-entered terms. It now reads the loan record and the
/// roadmap (LoanPlan); only `debtFreeGoal`, `incrementAllocationPercent`, `jobSwitchMonth` and
/// `addsInterestBeforeEMI` are still read. The rest stay so saved plans keep loading.
public struct RepaymentInputs: Codable, Equatable, Sendable {
    public var principal: Double?
    public var annualRate: Double?
    public var termMonths: Int?
    public var contractualEMI: Double?
    /// Date of the first payment in this projection; it is never inferred from today.
    public var firstPaymentDate: String?
    public var monthlyExtra: Double?
    public var oneOffAmount: Double?
    public var oneOffDate: String?
    public var baselineNetIncome: Double?
    public var targetNetIncome: Double?
    /// Zero means the new take-home starts with the first projected payment.
    public var jobSwitchDelayMonths = 0
    public var incrementAllocationPercent: Double = 100
    public var livingCosts: Double?
    public var monthlySIPs: Double?
    public var otherMonthlyObligations: Double?
    public var isSanctioned = false
    /// The month the owner wants to be debt-free by, "YYYY-MM". Nil until entered: no goal is ever
    /// assumed, and a plan saved before the field existed decodes with it absent.
    public var debtFreeGoal: String?
    /// The month, "YYYY-MM", a job switch is assumed to start paying, for the Home loan page's cases.
    public var jobSwitchMonth: String?
    /// True when interest before the first EMI joins the loan instead of being paid each month; nil,
    /// as in every plan saved before the field existed, means it is paid.
    public var addsInterestBeforeEMI: Bool?
    public init() {}
}

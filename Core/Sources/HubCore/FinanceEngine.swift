import Foundation

public enum FinanceError: Error, Equatable, LocalizedError {
    case invalidInput(String)
    case insufficientUnits

    public var errorDescription: String? {
        switch self {
        case .invalidInput(let field): return "Invalid value for \(field)."
        case .insufficientUnits: return "Confirmed lots do not cover the units to sell."
        }
    }
}

public struct PurchaseResult: Sendable {
    public let emi: Double
    public let stressEMI: Double
    public let renovationEMI: Double?
    public let ltvLimit: Double?
    public let purchaseLoan: Double
    public let knownAcquisitionCost: Double
    public let remainingCashRequired: Double
    public let spendableCash: Double?
    public let fundingGap: Double?
    public let maximumPreAgreementAdvance: Double
    public let tokenExcess: Double?
    public let tdsEstimate: Double?
    public let missingInputs: [String]
    public let warnings: [String]
}

public struct OffsetResult: Sendable {
    public let annualInterestSaving: Double
    public let annualNetBenefit: Double
    public let breakEvenBalance: Double?
    public let effectiveParkedBalance: Double
    public let warnings: [String]
}

public struct RedemptionResult: Sendable {
    public let grossProceeds: Double
    public let costBasis: Double
    public let shortTermGain: Double
    public let longTermGain: Double
    public let exitLoad: Double
    public let stt: Double
    public let taxBeforeCess: Double
    public let cess: Double
    public let taxEstimate: Double
    public let netProceeds: Double
    public let consumedLots: [String]
    public let warnings: [String]
}

public enum FinanceEngine {
    private static func nonnegative(_ value: Double, _ name: String) throws {
        guard value.isFinite, value >= 0 else { throw FinanceError.invalidInput(name) }
    }

    private static func optionalNonnegative(_ value: Double?, _ name: String) throws {
        if let value { try nonnegative(value, name) }
    }

    private static func finite(_ value: Double, _ name: String) throws {
        guard value.isFinite else { throw FinanceError.invalidInput(name) }
    }

    public static func emi(principal: Double, annualRate: Double, years: Int) throws -> Double {
        try nonnegative(principal, "principal")
        try nonnegative(annualRate, "annualRate")
        guard years > 0, years <= 100 else { throw FinanceError.invalidInput("years") }
        let months = Double(years * 12)
        if annualRate == 0 { return principal / months }
        let monthlyRate = annualRate / 1_200
        // This form avoids raising a large growth factor to a large power.
        let discount = pow(1 + monthlyRate, -months)
        let payment = principal * monthlyRate / (1 - discount)
        guard payment.isFinite else { throw FinanceError.invalidInput("emi") }
        return payment
    }

    public static func purchase(_ inputs: PurchaseInputs) throws -> PurchaseResult {
        let required: [(String, Double)] = [
            ("price", inputs.price), ("requestedLoan", inputs.requestedLoan),
            ("annualRate", inputs.annualRate), ("bankCash", inputs.bankCash),
            ("cardDues", inputs.cardDues), ("confirmedAdditionalCash", inputs.confirmedAdditionalCash),
            ("confirmedNetRedemptions", inputs.confirmedNetRedemptions),
            ("monthlyNetIncome", inputs.monthlyNetIncome), ("offsetBalance", inputs.offsetBalance),
            ("offsetRate", inputs.offsetRate), ("alternativeAfterTaxYield", inputs.alternativeAfterTaxYield),
            ("annualOffsetFees", inputs.annualOffsetFees)
        ]
        for (name, value) in required { try nonnegative(value, name) }
        let optional: [(String, Double?)] = [
            ("bankAcceptedCost", inputs.bankAcceptedCost), ("bankValuation", inputs.bankValuation),
            ("sanctionedLoan", inputs.sanctionedLoan), ("stampValue", inputs.stampValue),
            ("stampDuty", inputs.stampDuty), ("registrationFee", inputs.registrationFee),
            ("gst", inputs.gst), ("otherFees", inputs.otherFees),
            ("mortgageCharges", inputs.mortgageCharges), ("renovationBudget", inputs.renovationBudget),
            ("renovationLoan", inputs.renovationLoan), ("renovationRate", inputs.renovationRate),
            ("alreadyPaid", inputs.alreadyPaid), ("tokenRequested", inputs.tokenRequested),
            ("emergencyReserve", inputs.emergencyReserve), ("operatingReserve", inputs.operatingReserve),
            ("taxReserve", inputs.taxReserve), ("otherCommitted", inputs.otherCommitted),
            ("monthlySpending", inputs.monthlySpending), ("otherMonthlyEMIs", inputs.otherMonthlyEMIs),
            ("monthlySIPs", inputs.monthlySIPs)
        ]
        for (name, value) in optional { try optionalNonnegative(value, name) }
        if let surplus = inputs.expectedMonthlySurplus { try finite(surplus, "expectedMonthlySurplus") }
        guard inputs.price > 0 else { throw FinanceError.invalidInput("price") }
        var missing: [String] = []
        var warnings: [String] = []

        // Every known lower base constrains the scenario, even while the full
        // bank LTV limit remains unknown until both bank figures arrive.
        let knownLTVCeiling = 0.75 * min(inputs.price,
                                         inputs.bankAcceptedCost ?? inputs.price,
                                         inputs.bankValuation ?? inputs.price)
        let ltvLimit: Double?
        if let accepted = inputs.bankAcceptedCost, let valuation = inputs.bankValuation {
            ltvLimit = 0.75 * min(inputs.price, accepted, valuation)
        } else {
            ltvLimit = nil
            if inputs.bankAcceptedCost == nil { missing.append("bankAcceptedCost") }
            if inputs.bankValuation == nil { missing.append("bankValuation") }
            warnings.append("The loan is a scenario until the bank confirms its accepted cost and valuation.")
        }
        if inputs.sanctionedLoan == nil {
            missing.append("sanctionedLoan")
            warnings.append("Loan sanction is unconfirmed; the purchase loan is a scenario.")
        }
        let purchaseLoan = min(inputs.requestedLoan, knownLTVCeiling,
                               inputs.sanctionedLoan ?? .greatestFiniteMagnitude)
        let baseEMI = try emi(principal: purchaseLoan, annualRate: inputs.annualRate, years: inputs.years)
        let stressedEMI = try emi(principal: purchaseLoan, annualRate: inputs.annualRate + 2, years: inputs.years)

        var cost = inputs.price
        for (name, value) in [
            ("stampDuty", inputs.stampDuty), ("registrationFee", inputs.registrationFee),
            ("gst", inputs.gst), ("otherFees", inputs.otherFees),
            ("mortgageCharges", inputs.mortgageCharges), ("renovationBudget", inputs.renovationBudget)
        ] {
            if let value { cost += value } else { missing.append(name) }
        }
        if missing.contains(where: { ["stampDuty", "registrationFee", "gst", "otherFees", "mortgageCharges", "renovationBudget"].contains($0) }) {
            warnings.append("Acquisition cost and funding gap are known minimums until every fee and renovation budget is verified, including zero amounts.")
        }
        guard cost.isFinite else { throw FinanceError.invalidInput("knownAcquisitionCost") }

        var renovationFinancing = 0.0
        if let loan = inputs.renovationLoan {
            if let budget = inputs.renovationBudget {
                renovationFinancing = min(loan, budget)
                if loan > budget { warnings.append("Renovation loan is capped at the entered renovation budget.") }
                if loan > 0 { warnings.append("Renovation financing is an unconfirmed scenario and does not reduce required cash.") }
            } else {
                warnings.append("Renovation loan is excluded because the renovation budget is unknown.")
            }
        } else {
            missing.append("renovationLoan")
        }
        var renovationEMI: Double?
        if renovationFinancing > 0 {
            if let rate = inputs.renovationRate, let years = inputs.renovationYears {
                renovationEMI = try emi(principal: renovationFinancing, annualRate: rate, years: years)
            } else {
                if inputs.renovationRate == nil { missing.append("renovationRate") }
                if inputs.renovationYears == nil { missing.append("renovationYears") }
            }
        }
        if inputs.alreadyPaid == nil {
            missing.append("alreadyPaid")
            warnings.append("Prior payments are unknown; remaining cash assumes no prior payment until verified.")
        }
        let incompleteCosts = [inputs.stampDuty, inputs.registrationFee, inputs.gst,
                               inputs.otherFees, inputs.mortgageCharges, inputs.renovationBudget].contains(nil)
        if let paid = inputs.alreadyPaid, paid > cost {
            if incompleteCosts {
                warnings.append("Prior payments exceed known acquisition cost; verify missing fees and payment allocation.")
            } else {
                throw FinanceError.invalidInput("alreadyPaid")
            }
        }
        let unpaid = cost - purchaseLoan - (inputs.alreadyPaid ?? 0)
        guard unpaid.isFinite else { throw FinanceError.invalidInput("remainingCashRequired") }
        let remaining = max(0, unpaid)

        for (name, value) in [
            ("emergencyReserve", inputs.emergencyReserve), ("operatingReserve", inputs.operatingReserve),
            ("taxReserve", inputs.taxReserve), ("otherCommitted", inputs.otherCommitted)
        ] where value == nil { missing.append(name) }
        let spendable: Double?
        let gap: Double?
        if let emergency = inputs.emergencyReserve, let operating = inputs.operatingReserve,
           let tax = inputs.taxReserve, let other = inputs.otherCommitted {
            let netCash = inputs.bankCash + inputs.confirmedAdditionalCash + inputs.confirmedNetRedemptions
                - emergency - operating - inputs.cardDues - tax - other
            guard netCash.isFinite else { throw FinanceError.invalidInput("spendableCash") }
            spendable = max(0, netCash)
            let rawGap = remaining - netCash
            guard rawGap.isFinite else { throw FinanceError.invalidInput("fundingGap") }
            gap = max(0, rawGap)
            if netCash < 0 {
                warnings.append("Confirmed cash does not cover reserves and committed payments; the funding gap includes this deficit.")
            }
        } else {
            spendable = nil
            gap = nil
            warnings.append("Spendable cash is unknown until all reserves and commitments are entered.")
        }

        let advanceCap: Double
        var tokenExcess: Double?
        if inputs.isPromoterSale == true && !inputs.registeredAgreement {
            advanceCap = 0.1 * inputs.price
            if let paid = inputs.alreadyPaid, let token = inputs.tokenRequested {
                let cumulative = paid + token
                guard cumulative.isFinite else { throw FinanceError.invalidInput("tokenRequested") }
                tokenExcess = max(0, cumulative - advanceCap)
                if tokenExcess! > 0 { warnings.append("The cumulative proposed advance exceeds 10% before a registered promoter agreement.") }
            } else {
                if inputs.tokenRequested == nil { missing.append("tokenRequested") }
                warnings.append("Cumulative advance cannot be checked without both prior payments and the additional token.")
            }
        } else {
            advanceCap = 0
            if inputs.isPromoterSale == nil { missing.append("isPromoterSale") }
        }

        let tds: Double?
        switch inputs.sellerResident {
        case .some(true):
            if let stamp = inputs.stampValue {
                tds = max(inputs.price, stamp) >= 5_000_000 ? 0.01 * max(inputs.price, stamp) : 0
            } else {
                tds = nil
                missing.append("stampValue")
            }
        case .some(false):
            tds = nil
            warnings.append("Nonresident seller withholding needs a separate tax determination.")
        case .none:
            tds = nil
            missing.append("sellerResident")
        }
        if tds != nil { warnings.append("Seller TDS is withheld from the purchase price, not an extra acquisition cost.") }
        return PurchaseResult(emi: baseEMI, stressEMI: stressedEMI, renovationEMI: renovationEMI,
                              ltvLimit: ltvLimit, purchaseLoan: purchaseLoan, knownAcquisitionCost: cost,
                              remainingCashRequired: remaining, spendableCash: spendable, fundingGap: gap,
                              maximumPreAgreementAdvance: advanceCap, tokenExcess: tokenExcess,
                              tdsEstimate: tds, missingInputs: missing, warnings: warnings)
    }

    public static func offset(principal: Double, standardRate: Double, offsetRate: Double,
                              parkedBalance: Double, alternativeAfterTaxYield: Double,
                              annualFees: Double) throws -> OffsetResult {
        for (name, value) in [("principal", principal), ("standardRate", standardRate),
                              ("offsetRate", offsetRate), ("parkedBalance", parkedBalance),
                              ("alternativeAfterTaxYield", alternativeAfterTaxYield), ("annualFees", annualFees)] {
            try nonnegative(value, name)
        }
        let effective = min(principal, parkedBalance)
        let interestSaving = principal * standardRate / 100 - max(principal - parkedBalance, 0) * offsetRate / 100
        let benefit = interestSaving - parkedBalance * alternativeAfterTaxYield / 100 - annualFees
        guard interestSaving.isFinite, benefit.isFinite else { throw FinanceError.invalidInput("offset result") }
        var warnings: [String] = []
        if parkedBalance > principal { warnings.append("Balance above principal saves no additional loan interest but still has opportunity cost.") }
        let denominator = (offsetRate - alternativeAfterTaxYield) / 100
        let breakEven: Double?
        let benefitAtZero = principal * (standardRate - offsetRate) / 100 - annualFees
        if benefitAtZero >= 0 {
            breakEven = 0
        } else if denominator > 0 {
            let required = -benefitAtZero / denominator
            breakEven = required.isFinite ? required : nil
            if required > principal { warnings.append("Break-even balance exceeds the loan principal.") }
        } else {
            breakEven = nil
            warnings.append("Parked funds cannot overcome the rate premium and opportunity yield at any balance within principal.")
        }
        return OffsetResult(annualInterestSaving: interestSaving, annualNetBenefit: benefit,
                            breakEvenBalance: breakEven, effectiveParkedBalance: effective, warnings: warnings)
    }

    private static func date(_ text: String, _ name: String) throws -> Date {
        guard text.count == 10, text[text.index(text.startIndex, offsetBy: 4)] == "-",
              text[text.index(text.startIndex, offsetBy: 7)] == "-" else { throw FinanceError.invalidInput(name) }
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)!
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.isLenient = false
        guard let value = formatter.date(from: text), formatter.string(from: value) == text else {
            throw FinanceError.invalidInput(name)
        }
        return value
    }

    public static func fifo(lots: [TaxLot], instrument: String, folio: String, unitsToSell: Double,
                            saleNAV: Double, saleDate: String, remainingLTCGAllowance: Double,
                            surchargePercent: Double, slabRatePercent: Double, rules: TaxRules) throws -> RedemptionResult {
        guard !instrument.isEmpty else { throw FinanceError.invalidInput("instrument") }
        try nonnegative(unitsToSell, "unitsToSell")
        try nonnegative(saleNAV, "saleNAV")
        try nonnegative(remainingLTCGAllowance, "remainingLTCGAllowance")
        try nonnegative(surchargePercent, "surchargePercent")
        try nonnegative(slabRatePercent, "slabRatePercent")
        guard unitsToSell > 0, saleNAV > 0, surchargePercent <= 100, slabRatePercent <= 100 else {
            throw FinanceError.invalidInput("redemption parameters")
        }
        let soldOn = try date(saleDate, "saleDate")
        let matching = lots.filter { $0.instrument == instrument && $0.folio == folio }
        var dated: [(TaxLot, Date)] = []
        for lot in matching {
            try nonnegative(lot.units, "lot.units")
            try nonnegative(lot.unitCost, "lot.unitCost")
            try nonnegative(lot.exitLoadPercent, "lot.exitLoadPercent")
            if let rate = lot.sttPercent {
                try nonnegative(rate, "lot.sttPercent")
                guard rate <= 100 else { throw FinanceError.invalidInput("lot.sttPercent") }
            }
            guard lot.units > 0, lot.exitLoadPercent <= 100, lot.exitLoadDays >= 0,
                  lot.taxClass != .unverified else { throw FinanceError.invalidInput("tax lot") }
            if lot.taxClass == .equityOriented, lot.sttPercent == nil {
                throw FinanceError.invalidInput("lot.sttPercent")
            }
            let acquired = try date(lot.acquiredOn, "lot.acquiredOn")
            guard acquired <= soldOn else { throw FinanceError.invalidInput("future acquisition") }
            dated.append((lot, acquired))
        }
        dated.sort { $0.1 == $1.1 ? $0.0.id < $1.0.id : $0.1 < $1.1 }
        guard dated.reduce(0, { $0 + $1.0.units }) + 1e-9 >= unitsToSell else { throw FinanceError.insufficientUnits }

        var remaining = unitsToSell
        var cost = 0.0
        var short = 0.0
        var long = 0.0
        var exitLoad = 0.0
        var stt = 0.0
        var equityShortTaxable = 0.0
        var equityLongTaxable = 0.0
        var slabGain = 0.0
        var used: [String] = []
        var hasEquity = false
        var hasSlab = false
        var hasLoss = false
        var hasExitLoadWindow = false
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        for (lot, acquired) in dated where remaining > 1e-9 {
            let units = min(remaining, lot.units)
            let gross = units * saleNAV
            let basis = units * lot.unitCost
            let elapsedDays = calendar.dateComponents([.day], from: acquired, to: soldOn).day!
            let load = lot.exitLoadDays > 0 && elapsedDays <= lot.exitLoadDays
                ? gross * lot.exitLoadPercent / 100 : 0
            if lot.exitLoadDays > 0 { hasExitLoadWindow = true }
            let gain = gross - basis - load
            if gain < 0 { hasLoss = true }
            let anniversary = calendar.date(byAdding: .month, value: 12, to: acquired)!
            if soldOn > anniversary { long += gain } else { short += gain }
            if lot.taxClass == .equityOriented {
                hasEquity = true
                stt += gross * lot.sttPercent! / 100
                if soldOn > anniversary { equityLongTaxable += max(0, gain) }
                else { equityShortTaxable += max(0, gain) }
            } else {
                hasSlab = true
                slabGain += max(0, gain)
            }
            used.append(lot.id)
            cost += basis
            exitLoad += load
            remaining -= units
        }
        let gross = unitsToSell * saleNAV
        let equityTax = equityShortTaxable * rules.shortTermEquityRate
            + max(0, equityLongTaxable - remainingLTCGAllowance) * rules.longTermEquityRate
        let slabTax = slabGain * slabRatePercent / 100
        let beforeCess = equityTax * (1 + min(surchargePercent / 100, rules.gainsAndDividendSurchargeCap))
            + slabTax * (1 + surchargePercent / 100)
        let cess = beforeCess * rules.cessRate
        let tax = beforeCess + cess
        let net = gross - exitLoad - stt - tax
        guard [gross, cost, short, long, exitLoad, stt, beforeCess, cess, tax, net].allSatisfy(\.isFinite) else {
            throw FinanceError.invalidInput("redemption result")
        }
        var warnings = ["Tax estimate excludes annual income reconciliation, marginal relief, and loss set-offs; actual redemption NAV may differ."]
        if hasEquity {
            warnings.append("Equity special tax rates assume an eligible transaction and verified STT; grandfathering and exemptions are not modeled.")
            warnings.append("STT is estimated on gross proceeds before exit load; the actual charge may differ.")
        }
        if hasExitLoadWindow {
            warnings.append("Exit load uses elapsed calendar days from allotment; convert any AMC calendar-month window for each allotment and verify current scheme terms.")
        }
        if hasLoss { warnings.append("Tax applies to each positive lot gain; losses are not automatically netted even within the same tax class.") }
        if hasEquity && hasSlab { warnings.append("Mixed tax classes are estimated separately; confirm classification before redemption.") }
        return RedemptionResult(grossProceeds: gross, costBasis: cost, shortTermGain: short,
                                longTermGain: long, exitLoad: exitLoad, stt: stt,
                                taxBeforeCess: beforeCess, cess: cess, taxEstimate: tax,
                                netProceeds: net, consumedLots: used, warnings: warnings)
    }
}

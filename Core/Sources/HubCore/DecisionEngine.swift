import Foundation

public enum DecisionEngine {
    public static func tokenComparison(plan: PlanData, workspace: DecisionWorkspace) throws -> [TokenDecisionResult] {
        try validate(workspace, banks: plan.banks)
        let inputs = plan.purchaseInputs
        _ = try FinanceEngine.purchase(inputs)
        let protected = Set(workspace.protections.filter {
            $0.confirmed && !$0.evidence.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }.map(\.kind))
        let missing = ProtectionKind.allCases.filter { !protected.contains($0) }
        let cash = currentCash(inputs)
        if let cash, !cash.isFinite { throw FinanceError.invalidInput("currentCash") }
        let cap = inputs.isPromoterSale == true && !inputs.registeredAgreement ? inputs.price * 0.1 : nil
        return try workspace.tokenOptions.map { option in
            var warnings: [String] = []
            if cash == nil { warnings.append("Current reserve-adjusted cash is unknown until reserves are entered.") }
            if inputs.otherCommitted == nil { warnings.append("Other committed payments are unknown; cash is provisional.") }
            if inputs.isPromoterSale == nil { warnings.append("Promoter-sale status is unconfirmed; the advance cap cannot be determined.") }
            if inputs.alreadyPaid == nil { warnings.append("Prior payments are unknown; cumulative advance cannot be checked.") }
            if option.amount == nil { warnings.append("Token amount is unconfirmed.") }
            if option.refundable == false { warnings.append("The token is marked nonrefundable and may be fully exposed.") }
            if option.refundable == nil { warnings.append("Refundability and written refund terms are unconfirmed.") }
            if option.refundable == true && option.refundTerms.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                warnings.append("Refundability is marked yes, but written refund terms are missing.")
            }
            if !missing.isEmpty { warnings.append("Written protections remain unconfirmed, regardless of apparent affordability.") }
            if option.status != .documentVerified { warnings.append("Token terms are not document verified.") }
            let after = option.amount.flatMap { amount in cash.map { $0 - amount } }
            if let after, after < 0 { warnings.append("This token exceeds current reserve-adjusted cash.") }
            let cumulative = inputs.alreadyPaid.flatMap { paid in option.amount.map { paid + $0 } }
            if let after, !after.isFinite { throw FinanceError.invalidInput("token.cashAfter") }
            if let cumulative, !cumulative.isFinite { throw FinanceError.invalidInput("token.cumulativeAdvance") }
            let excess = cap.flatMap { limit in cumulative.map { max(0, $0 - limit) } }
            if let excess, excess > 0 { warnings.append("Cumulative advance exceeds the applicable pre-agreement cap.") }
            if cap == nil && inputs.isPromoterSale == false {
                warnings.append("Promoter pre-agreement cap does not apply to the recorded sale type; verify the transaction terms separately.")
            }
            return TokenDecisionResult(id: option.id, title: option.title, amount: option.amount,
                currentCash: cash, cashAfterToken: after, cumulativeAdvance: cumulative,
                advanceCap: cap, capExcess: excess, refundable: option.refundable,
                unconfirmedProtections: missing, warnings: warnings)
        }
    }

    public static func evaluate(scenario: PurchaseScenario) throws -> ScenarioDecisionResult {
        try validate(DecisionWorkspace(scenarios: [scenario]), banks: [])
        var available = 0.0, expected = 0.0, conditional = 0.0, market = 0.0, excluded = 0.0
        var warnings = ["This saved case is hypothetical until source amounts and transaction terms are confirmed."]
        let cutoff: String? = scenario.asOf.isEmpty ? nil :
            (scenario.inputs.closingDate.isEmpty ? scenario.asOf : min(scenario.asOf, scenario.inputs.closingDate))
        if scenario.asOf.isEmpty { warnings.append("Scenario as-of date is unknown; dated funding cannot be counted as available.") }
        if scenario.inputs.closingDate.isEmpty { warnings.append("Closing date is unknown; settlement timing remains unconfirmed.") }
        if scenario.inputs.confirmedAdditionalCash > 0 || scenario.inputs.confirmedNetRedemptions > 0 {
            warnings.append("Snapshot additional cash and redemption totals are replaced by the funding rows to avoid double counting.")
        }
        for row in scenario.funding {
            guard let amount = row.amount else {
                warnings.append("\(row.title): net amount is unknown and is excluded from available cash.")
                continue
            }
            switch row.availability {
            case .expected: expected += amount
            case .conditional: conditional += amount
            case .marketValue:
                if row.purchaseUsable { market += amount }
                else { excluded += amount; warnings.append("\(row.title): market holding is excluded from purchase use.") }
            case .available:
                if !row.purchaseUsable {
                    excluded += amount
                    warnings.append("\(row.title): restricted funding cannot pay purchase or registration costs.")
                } else if row.availableOn.isEmpty || cutoff == nil {
                    excluded += amount
                    warnings.append("\(row.title): availability date is unconfirmed.")
                } else if row.availableOn > cutoff! {
                    excluded += amount
                    warnings.append("\(row.title): funds arrive after the scenario date or closing date.")
                } else {
                    available += amount
                    if row.status != .documentVerified {
                        warnings.append("\(row.title): availability is not document verified.")
                    }
                }
            }
        }
        guard [available, expected, conditional, market, excluded].allSatisfy(\.isFinite) else {
            throw FinanceError.invalidInput("funding.total")
        }
        var inputs = scenario.inputs
        inputs.confirmedAdditionalCash = available
        inputs.confirmedNetRedemptions = 0
        let purchase = try FinanceEngine.purchase(inputs)
        warnings += purchase.warnings
        let rawGap = currentCash(scenario.inputs).map { purchase.remainingCashRequired - ($0 + available) }
        if let rawGap, !rawGap.isFinite { throw FinanceError.invalidInput("scenario.provisionalFundingGap") }
        let indicative = rawGap.map { $0 - market }
        if let indicative, !indicative.isFinite { throw FinanceError.invalidInput("scenario.indicativeGapAfterMarketSales") }
        if scenario.inputs.otherCommitted == nil {
            warnings.append("Provisional funding gap excludes unknown other committed payments; it is a known minimum from entered amounts.")
        }
        if market > 0 {
            warnings.append("Indicative gap after market sales uses gross value before tax, exit load, price changes, and settlement; it is not available cash.")
        }
        let surplus = monthlySurpluses(inputs: inputs, purchase: purchase)
        if surplus == nil {
            warnings.append("Monthly surplus requires income, all regular outflows, and any renovation loan payment to be known.")
        }
        let completeCosts = !purchase.missingInputs.contains { ["stampDuty", "registrationFee", "gst", "otherFees", "mortgageCharges", "renovationBudget"].contains($0) }
        let datedFundingConfirmed = scenario.funding.filter { $0.availability == .available && $0.purchaseUsable && $0.amount != nil && !$0.availableOn.isEmpty && cutoff != nil && $0.availableOn <= cutoff! }
            .allSatisfy { $0.status == .documentVerified }
        let fullyFunded = purchase.fundingGap == 0 && completeCosts && inputs.sanctionedLoan != nil &&
            inputs.bankValuation != nil && inputs.bankAcceptedCost != nil && !inputs.closingDate.isEmpty &&
            !scenario.asOf.isEmpty && datedFundingConfirmed && inputs.alreadyPaid != nil &&
            inputs.otherCommitted != nil
        return ScenarioDecisionResult(id: scenario.id, title: scenario.title, purchase: purchase,
            currentCash: currentCash(scenario.inputs), availableFunding: available,
            expectedFunding: expected, conditionalFunding: conditional,
            marketValueFunding: market, excludedFunding: excluded,
            spendableCash: purchase.spendableCash, fundingGap: purchase.fundingGap,
            provisionalFundingGap: rawGap.map { max(0, $0) },
            indicativeGapAfterMarketSales: indicative,
            monthlySurplus: surplus?.base, stressMonthlySurplus: surplus?.stress,
            fullyFunded: fullyFunded, warnings: warnings)
    }

    public static func compareBanks(plan: PlanData, workspace: DecisionWorkspace) throws -> [BankDecisionResult] {
        try validate(workspace, banks: plan.banks)
        let purchase = try FinanceEngine.purchase(plan.purchaseInputs)
        let principal = purchase.purchaseLoan
        return try plan.banks.map { bank in
            let terms = workspace.bankTerms.first { $0.bankID == bank.id }
            let rate = bank.rate
            let offsetRate = terms?.confirmedOffsetRate ?? bank.offsetRate
            let emi = try rate.map { try FinanceEngine.emi(principal: principal, annualRate: $0, years: plan.inputs.years) }
            let offsetEMI = try offsetRate.map { try FinanceEngine.emi(principal: principal, annualRate: $0, years: plan.inputs.years) }
            let upfront = terms.flatMap { item in
                item.processingFee.flatMap { fee in item.otherUpfrontFees.map { fee + $0 } }
            }
            if let upfront, !upfront.isFinite { throw FinanceError.invalidInput("bankTerms.upfrontFees") }
            let annual = terms?.annualFees
            var warnings: [String] = []
            if rate == nil { warnings.append("Interest rate is missing; EMI cannot be estimated.") }
            if upfront == nil { warnings.append("Upfront fees are incomplete; no all-in ranking is available.") }
            if annual == nil { warnings.append("Annual fees are unknown; no all-in ranking is available.") }
            if plan.inputs.sanctionedLoan == nil { warnings.append("Principal uses a scenario loan because sanction is unconfirmed.") }
            if let terms, terms.offsetAvailable == false, offsetRate != nil {
                warnings.append("Offset rate is listed but offset availability is marked false; confirm product terms.")
            }
            var benefit: Double?
            if let standard = rate, let offset = offsetRate, let annual,
               let balance = terms?.expectedAverageOffset, terms?.offsetAvailable == true {
                let result = try FinanceEngine.offset(principal: principal, standardRate: standard,
                    offsetRate: offset, parkedBalance: balance,
                    alternativeAfterTaxYield: plan.inputs.alternativeAfterTaxYield, annualFees: annual)
                benefit = result.annualNetBenefit
                warnings += result.warnings
                warnings.append("Annual offset comparison is illustrative, not a lifetime saving or APR.")
            } else if offsetRate != nil {
                warnings.append("Offset benefit requires confirmed availability, average balance, rates, and annual fees.")
            }
            return BankDecisionResult(id: bank.id, bankName: bank.name, product: bank.product,
                rate: rate, emi: emi, offsetRate: offsetRate, offsetEMI: offsetEMI,
                upfrontFees: upfront, annualFees: annual, offsetAnnualNetBenefit: benefit,
                reportedStatus: bank.status, quoteStatus: terms?.quoteStatus ?? .pending,
                quotedOn: terms?.quotedOn.isEmpty == false ? terms!.quotedOn : bank.quotedOn,
                conditions: terms?.conditions ?? "", warnings: warnings)
        }
    }

    /// Retired checks are left out: they no longer count as done or as open.
    public static func progress(plan: PlanData) -> [StageProgress] {
        PurchaseStage.allCases.map { stage in
            let tasks = plan.tasks.filter { $0.stage == stage && !$0.isRetired }
            return StageProgress(stage: stage, completed: tasks.filter(\.complete).count,
                total: tasks.count, requiredRemaining: tasks.filter { $0.required && !$0.complete }.count)
        }
    }

    /// The check to do next: the open required check with the earliest target date, else the first
    /// open required check in plan order, else the first open optional one. Once a plan carries
    /// dated checks, an undated check that is waiting on something no longer heads the list.
    public static func nextTask(plan: PlanData) -> JourneyTask? {
        let open = plan.tasks.filter(\.isOpen)
        // min(by:) keeps the first of equal dates, so plan order breaks ties.
        return open.filter { $0.required && !$0.dueDate.isEmpty }.min { $0.dueDate < $1.dueDate }
            ?? open.first { $0.required } ?? open.first
    }

    public static func meetingSummary(plan: PlanData) throws -> String {
        let workspace = plan.decisionWorkspace ?? .empty
        let tokens = try tokenComparison(plan: plan, workspace: workspace)
        let banks = try compareBanks(plan: plan, workspace: workspace)
        let stages = progress(plan: plan)
        let currency = NumberFormatter()
        currency.locale = Locale(identifier: "en_IN")
        currency.numberStyle = .currency
        currency.currencyCode = "INR"
        currency.maximumFractionDigits = 2
        func money(_ amount: Double?) -> String {
            guard let amount else { return "unconfirmed" }
            return currency.string(from: NSNumber(value: amount)) ?? "unconfirmed"
        }
        let meetingDate = plan.meetingDate.isEmpty ? "date unconfirmed" : plan.meetingDate
        var lines = ["Meeting: \(meetingDate)",
                     "Discussed price: \(money(plan.inputs.price > 0 ? plan.inputs.price : nil)); negotiation target: \(money(plan.negotiationTarget))."]
        if tokens.isEmpty { lines.append("Token options: none recorded.") }
        for token in tokens {
            let option = workspace.tokenOptions.first { $0.id == token.id }
            let refundability: String
            switch token.refundable {
            case .some(true): refundability = "marked refundable"
            case .some(false): refundability = "marked nonrefundable"
            case .none: refundability = "refundability unconfirmed"
            }
            lines.append("Token \(token.title): \(money(token.amount)); current cash \(money(token.currentCash)); cash after token \(money(token.cashAfterToken)); \(refundability).")
            lines.append("Refund terms: \(option?.refundTerms.isEmpty == false ? option!.refundTerms : "unconfirmed").")
            lines.append("Cumulative advance: \(money(token.cumulativeAdvance)); applicable pre-agreement cap: \(money(token.advanceCap)); excess: \(money(token.capExcess)).")
            if !token.unconfirmedProtections.isEmpty {
                lines.append("Unconfirmed protections: \(token.unconfirmedProtections.map(\.displayTitle).joined(separator: ", ")).")
            }
            lines += token.warnings.map { "Token warning: \($0)" }
        }
        for scenario in workspace.scenarios {
            let result = try evaluate(scenario: scenario)
            lines.append("Scenario \(scenario.title): authoritative funding gap \(money(result.fundingGap)); known-minimum provisional gap \(money(result.provisionalFundingGap)); gross market-sale illustration \(money(result.indicativeGapAfterMarketSales)).")
            lines.append("Available funding \(money(result.availableFunding)); expected \(money(result.expectedFunding)); conditional \(money(result.conditionalFunding)); gross market value \(money(result.marketValueFunding)); excluded \(money(result.excludedFunding)).")
            if !result.purchase.missingInputs.isEmpty {
                lines.append("Scenario missing inputs: \(result.purchase.missingInputs.joined(separator: ", ")).")
            }
            lines += result.warnings.map { "Scenario warning: \($0)" }
        }
        for bank in banks {
            let rate = bank.rate.map { "\($0)%" } ?? "unconfirmed"
            lines.append("Bank \(bank.bankName): \(bank.reportedStatus.rawValue) offer, \(bank.quoteStatus.rawValue) terms as of \(bank.quotedOn.isEmpty ? "unconfirmed date" : bank.quotedOn); rate \(rate); EMI \(money(bank.emi)).")
            lines.append("Bank fees: upfront \(money(bank.upfrontFees)); annual \(money(bank.annualFees)); illustrative annual offset benefit \(money(bank.offsetAnnualNetBenefit)).")
            if !bank.conditions.isEmpty { lines.append("Bank conditions: \(bank.conditions)") }
            lines += bank.warnings.map { "Bank warning: \($0)" }
        }
        if let next = stages.first(where: { $0.requiredRemaining > 0 }) { lines.append("Next required stage: \(next.stage.title) (\(next.requiredRemaining) tasks open).") }
        if !workspace.meetingOutcome.isEmpty { lines.append("Meeting outcome: \(workspace.meetingOutcome)") }
        if !workspace.nextAction.isEmpty { lines.append("Next action: \(workspace.nextAction)") }
        return lines.joined(separator: "\n")
    }

    public static func validate(_ workspace: DecisionWorkspace, banks: [BankOffer]) throws {
        var ids = Set<String>()
        func unique(_ id: String, _ field: String) throws {
            guard !id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  ids.insert(id).inserted else { throw FinanceError.invalidInput(field) }
        }
        func amount(_ value: Double?, _ field: String) throws {
            if let value, (!AmountLimit.holds(value) || value < 0) { throw FinanceError.invalidInput(field) }
        }
        var kinds = Set<ProtectionKind>()
        for option in workspace.tokenOptions {
            try unique(option.id, "token.id"); try amount(option.amount, "token.amount")
        }
        for protection in workspace.protections {
            try unique(protection.id, "protection.id")
            guard kinds.insert(protection.kind).inserted else { throw FinanceError.invalidInput("protection.kind") }
            if protection.confirmed && protection.evidence.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                throw FinanceError.invalidInput("protection.evidence")
            }
        }
        for scenario in workspace.scenarios {
            try unique(scenario.id, "scenario.id")
            try date(scenario.asOf, "scenario.asOf")
            var check = PlanData(); check.inputs = scenario.inputs
            try PlanValidation.validate(check)
            for row in scenario.funding {
                try unique(row.id, "funding.id"); try amount(row.amount, "funding.amount")
                try date(row.availableOn, "funding.availableOn")
            }
        }
        let bankIDs = Set(banks.map(\.id))
        var linkedBanks = Set<String>()
        for terms in workspace.bankTerms {
            try unique(terms.id, "bankTerms.id")
            guard bankIDs.contains(terms.bankID), linkedBanks.insert(terms.bankID).inserted else {
                throw FinanceError.invalidInput("bankTerms.bankID")
            }
            try amount(terms.processingFee, "bankTerms.processingFee")
            try amount(terms.otherUpfrontFees, "bankTerms.otherUpfrontFees")
            try amount(terms.annualFees, "bankTerms.annualFees")
            try amount(terms.expectedAverageOffset, "bankTerms.expectedAverageOffset")
            try amount(terms.confirmedOffsetRate, "bankTerms.confirmedOffsetRate")
            if let rate = terms.confirmedOffsetRate, rate > 100 { throw FinanceError.invalidInput("bankTerms.confirmedOffsetRate") }
            try date(terms.quotedOn, "bankTerms.quotedOn")
        }
    }

    private static func currentCash(_ inputs: PurchaseInputs) -> Double? {
        guard let emergency = inputs.emergencyReserve, let operating = inputs.operatingReserve,
              let tax = inputs.taxReserve else { return nil }
        return inputs.bankCash - emergency - operating - inputs.cardDues - tax - (inputs.otherCommitted ?? 0)
    }

    private static func monthlySurpluses(inputs: PurchaseInputs, purchase: PurchaseResult) -> (base: Double, stress: Double)? {
        guard let spending = inputs.monthlySpending, let otherEMIs = inputs.otherMonthlyEMIs,
              let sips = inputs.monthlySIPs else { return nil }
        let renovation: Double
        if inputs.renovationLoan == 0 || inputs.renovationBudget == 0 {
            renovation = 0
        } else if let loan = inputs.renovationLoan, loan > 0 {
            guard let emi = purchase.renovationEMI else { return nil }
            renovation = emi
        } else {
            return nil
        }
        let beforeHomeEMI = inputs.monthlyNetIncome - spending - otherEMIs - sips - renovation
        let base = beforeHomeEMI - purchase.emi
        let stress = beforeHomeEMI - purchase.stressEMI
        guard base.isFinite, stress.isFinite else { return nil }
        return (base, stress)
    }

    private static func date(_ value: String, _ field: String) throws {
        if value.isEmpty { return }
        guard value.count == 10, value[value.index(value.startIndex, offsetBy: 4)] == "-",
              value[value.index(value.startIndex, offsetBy: 7)] == "-" else {
            throw FinanceError.invalidInput(field)
        }
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)!
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.isLenient = false
        guard let parsed = formatter.date(from: value), formatter.string(from: parsed) == value,
              let year = formatter.calendar.dateComponents([.year], from: parsed).year,
              (1900...2100).contains(year) else { throw FinanceError.invalidInput(field) }
    }
}

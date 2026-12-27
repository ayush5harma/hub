import Foundation

/// The words "Tax this year" uses, in Core so they are tested once. Amounts show to the rupee.
public enum TaxText {
    public static func nextAction(_ action: TaxNextAction?) -> String {
        guard let action else { return "No tax payment is due." }
        let amount = rupees(action.amount)
        return switch action.timing {
        case .overdue(let since): "Pay \(amount) now. It was due by \(date(since))."
        case .dueBy(let day): "Pay \(amount) by \(date(day))."
        case .withReturn: "Pay \(amount) with the tax return. No advance tax instalment is due on an amount this small."
        }
    }

    /// What a line of this kind is called.
    public static func kind(_ kind: TaxLineKind) -> String {
        switch kind {
        case .savingsInterest: "Savings interest"
        case .depositInterest: "Deposit interest"
        case .otherInterest: "Other interest"
        case .dividend: "Dividends"
        case .foreignDividend: "Foreign dividends"
        case .equityShortTerm: "Short-term equity gains"
        case .equityLongTerm: "Long-term equity gains"
        case .otherGains: "Other gains at slab rates"
        case .otherLongTerm: "Other long-term gains"
        case .other: "Other income"
        }
    }

    public static func warning(_ warning: TaxWarning) -> String {
        switch warning {
        case .noSalaryFigure:
            "There is no salary figure. Add the payroll tax statement or enter it by hand."
        case .salaryStale(let month, _):
            "The salary figures are as of \(HeldMoneyText.month(month)). Add a newer payroll statement."
        case .lineStale(_, let label, let through, _):
            "\(label) runs only to \(date(through)). Add a newer file."
        case .oldRegime:
            "The old regime is chosen. This estimate uses the new regime only."
        case .payrollDiffers(let payroll, let engine):
            "Payroll has \(rupees(payroll)) as the tax on salary, but these rules give \(rupees(engine)). Check the statement."
        case .nearSurchargeThreshold(let threshold, let above):
            "Income is \(rupees(above)) above \(rupees(threshold)). Here each rupee off income saves about a rupee of tax."
        }
    }

    public static func warning(_ warning: TaxMergeWarning) -> String {
        switch warning {
        case .handLineKept(let hand, let incoming):
            "\(hand.label) is entered by hand, so your figure is kept and the one in \(name(incoming.source.kind)) is left out."
        case .alsoEnteredByHand(let hand, let incoming):
            "\(hand.label) is entered by hand and also appears in \(name(incoming.source.kind)). Check that it is not counted twice."
        case .handSalaryKept:
            "The salary figures were entered by hand, so they are kept."
        case .handPayslipKept(let month):
            "The \(HeldMoneyText.month(month)) payslip was entered by hand, so it is kept."
        case .salaryOutsideYear(let month):
            "The salary figures as of \(HeldMoneyText.month(month)) are outside this tax year and are left out."
        case .payslipOutsideYear(let month):
            "The \(HeldMoneyText.month(month)) payslip is outside this tax year and is left out."
        case .paymentOutsideYear(let payment):
            "The payment of \(rupees(payment.amount)) on \(date(payment.date)) is outside this tax year and is left out."
        }
    }

    // MARK: The page

    public static func paymentKind(_ kind: TaxPaymentKind) -> String {
        switch kind {
        case .advanceTax: "Advance tax paid"
        case .selfAssessment: "Tax paid with the return"
        case .taxDeductedElsewhere: "Tax cut by someone else"
        case .foreignTax: "Tax paid abroad"
        }
    }

    /// A file's name as a row's source says it.
    public static func documentName(_ kind: TaxDocumentKind) -> String {
        switch kind {
        case .payrollStatement: "Payroll statement"
        case .payslip: "Payslip"
        case .annualInformationStatement: "AIS"
        case .bankStatement: "Bank statement"
        case .brokerGains: "Broker report"
        case .consolidatedTaxReport: "Tax report"
        }
    }

    /// The next action in the two or three words above its amount.
    public static func nextActionCaption(_ timing: TaxNextAction.Timing) -> String {
        switch timing {
        case .overdue(let since): "Overdue since \(date(since))"
        case .dueBy(let day): "Pay by \(date(day))"
        case .withReturn: "Pay with the return"
        }
    }

    /// An amount as VoiceOver should say it: "3,61,998 rupees".
    public static func spoken(_ value: Double) -> String {
        let whole = value.rounded(.toNearestOrAwayFromZero)
        let digits = abs(whole).formatted(.number.precision(.fractionLength(0)).locale(Locale(identifier: "en_IN")))
        return (whole < 0 ? "minus " : "") + digits + " rupees"
    }

    public static let estimateNote = "This is an estimate from the files and figures above. The rules for the year are built into Hub and can change with a Budget. Check with a tax professional before filing."

    private static func name(_ source: TaxSourceKind) -> String {
        switch source {
        case .manual: "a figure entered by hand"
        case .document(.payrollStatement): "the payroll statement"
        case .document(.payslip): "the payslip"
        case .document(.annualInformationStatement): "the AIS"
        case .document(.bankStatement): "the bank statement"
        case .document(.brokerGains): "the broker report"
        case .document(.consolidatedTaxReport): "the consolidated tax report"
        }
    }

    private static func rupees(_ value: Double) -> String { Rupees.text(value.rounded(.toNearestOrAwayFromZero)) }

    private static func date(_ day: String) -> String { HeldMoneyText.date(day) }
}

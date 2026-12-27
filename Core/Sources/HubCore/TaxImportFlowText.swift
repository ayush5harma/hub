import Foundation

/// The words of "Update from files". Amounts show to the rupee.
extension TaxText {
    public static let importNoText = "This PDF has no text that can be read. It may be a scan."
    public static let importNotOpened = "Not opened: the password was wrong three times."
    public static let importUnused = "Nothing from this file will be used."

    public static func importRefusal(_ error: DocumentIntakeError) -> String {
        if case .wrongTaxYear(let expected, let found) = error {
            return "This is for \(found). Hub is tracking \(expected), so nothing was changed."
        }
        // The card ends with `importUnused`, so the reader's own "Nothing was saved." would say it twice.
        let why = error.localizedDescription, saved = " Nothing was saved."
        return why.hasSuffix(saved) ? String(why.dropLast(saved.count)) : why
    }

    public static func importTries(_ left: Int) -> String {
        "That password does not open this file. \(left) \(left == 1 ? "try" : "tries") left."
    }

    public static func importRow(_ state: ImportPreviewRow.State) -> String {
        switch state {
        case .new: "New"
        case .unchanged: "No change"
        case .changed(let old, let new):
            new == 0 ? "Taken out. It was \(whole(old))." : "Changed from \(whole(old))"
        case .notCounted(let why): "Not counted. \(why)"
        }
    }

    public static func importUnchanged(_ count: Int) -> String {
        "\(count) \(count == 1 ? "figure" : "figures") unchanged"
    }

    /// Where a payment to the tax department stands with this answer.
    public static func importAnswer(_ answer: ImportAnswer?) -> String {
        switch answer {
        case nil: "Not counted until you say what it was"
        case .advanceTax: "Counted as advance tax"
        case .lastYearsReturn, .propertyPurchase, .somethingElse: "Not counted"
        }
    }

    /// A figure the file shows that is not counted, or was taken out. One to look at says so in words.
    public static func importCheck(_ check: ImportCrossCheck) -> String {
        let figure = check.amount.map { ": \(whole($0))" } ?? ""
        return "\(check.isWarning ? "Check this. " : "")\(check.label)\(figure). \(check.reason)"
    }

    public static func importBalance(_ update: BankAccountUpdate) -> String {
        "Update this account's balance to \(whole(update.balance)) as of \(HeldMoneyText.date(update.asOf))"
    }

    public static func importBankCash(_ total: BankCashTotal) -> String {
        "Set total bank cash to \(whole(total.bankCash)) (the oldest balance is from \(HeldMoneyText.date(total.asOf)))"
    }

    public static func importCovers(_ accounts: [String], typed: Double?) -> String {
        let now = typed.map { "Total bank cash now says \(whole($0))." } ?? "Total bank cash is not set now."
        return "This adds up \(accounts.formatted(.list(type: .and).locale(Locale(identifier: "en_IN")))). \(now)"
    }

    public static func importStatement(_ person: String) -> String { "Update the statement for \(person)" }

    public static func importStatementCovered(_ person: String) -> String {
        "The statement kept for \(person) already has this."
    }

    private static func whole(_ value: Double) -> String { Rupees.text(value.rounded(.toNearestOrAwayFromZero)) }
}

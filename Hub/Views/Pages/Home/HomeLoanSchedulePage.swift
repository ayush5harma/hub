import SwiftUI
import HubCore

extension HubFormat {
    /// A plan amount (Double) to the paisa, read as written once rounded to paise.
    static func paise(_ value: Double) -> String {
        let rounded = (value * 100).rounded() / 100
        return paise(Decimal(string: "\(rounded)", locale: Locale(identifier: "en_US_POSIX")) ?? Decimal(rounded))
    }

    /// Rupees to the paisa when there are paise ("₹56,910", "₹71,116.41"), as the bank prints them.
    static func paise(_ value: Decimal) -> String {
        let hasPaise = HomeLoanSchedule.paise(value) != value.rounded0
        return value.formatted(.currency(code: "INR").locale(Locale(identifier: "en_IN")).precision(.fractionLength(hasPaise ? 2 : 0)))
    }
}

private extension Decimal {
    var rounded0: Decimal {
        var input = self, output = Decimal()
        NSDecimalRound(&output, &input, 0, .plain)
        return output
    }
}

extension HomeLoanScheduleError {
    /// Why Hub shows no table, in the owner's words.
    var explanation: String {
        switch self {
        case .invalidAmount("rateChanges"): "A recorded rate change is not a valid rate."
        case .invalidDate("rateChanges"): "A recorded rate change does not have a valid date."
        case .invalidAmount(let field): "The sanction's \(Self.words(field)) is missing or not a valid amount."
        case .invalidDate(let field): "The sanction's \(Self.words(field)) is not a valid date."
        case .tenureNotAboveMoratorium: "The tenure must be longer than the moratorium it includes."
        case .emiNotAboveInterest: "The EMI would not cover a month's interest, so the loan would never be repaid."
        case .datesOutOfOrder: "The sanction date, first EMI date and tenure do not fit together."
        case .paidOffEarly(let month): "The EMI would clear the loan by month \(month), before the tenure ends, so these terms cannot be the bank's."
        }
    }

    private static func words(_ field: String) -> String {
        switch field {
        case "sanctionedAmount": "sanctioned amount"
        case "annualRate": "rate"
        case "emi": "EMI"
        case "moratoriumMonths": "moratorium"
        case "sanctionedOn": "sanction date"
        case "firstEMIDate": "first EMI date"
        default: field
        }
    }
}

/// The lender's illustrative repayment table (the key facts statement's schedule), rebuilt from the
/// sanction by HomeLoanSchedule: a summary, then every month grouped by year. Rows are two lines so
/// they stay readable at accessibility text sizes, where a six-column grid would not fit.
struct HomeLoanSchedulePage: View {
    let loan: HomeLoanStatus

    var body: some View {
        let made = HomeLoanSchedule.make(loan)
        let years = (try? made.get())?.rowsByYear ?? []
        // The summary card is about ten rows tall, so it counts as a group when the years are split
        // between the columns.
        let left = max(HubPageColumnsLayout.leftCount([10] + years.map { $0.rows.count + 1 }) - 1, 0)
        HubCategoryPage("Repayment schedule", area: .home, level: .inner) {
            switch made {
            case .success(let schedule):
                summary(schedule)
                    .padding(.top, HubTheme.Space.inner)
                if let note = Self.rateNote(schedule) {
                    Label(note, systemImage: "info.circle")
                        .font(HubType.supporting)
                        .labelStyle(HomeBulletLabelStyle())
                        .fixedSize(horizontal: false, vertical: true)
                        .hubCardSurface()
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("home.loan.schedule.rateNote")
                }
                ForEach(years.prefix(left), id: \.year) { year($0.year, $0.rows, schedule) }
            case .failure(let error):
                HubRowGroup { HomeEmptyRow(text: "Hub cannot rebuild the bank's table from these terms. \(error.explanation)") }
                    .padding(.top, HubTheme.Space.inner)
                    .accessibilityIdentifier("home.schedule.unavailable")
            }
        } secondary: {
            if case .success(let schedule) = made {
                ForEach(years.dropFirst(left), id: \.year) { year($0.year, $0.rows, schedule) }
                about(schedule)
            }
        }
        .columnsOnPadOnly()
        .accessibilityIdentifier("home.schedule")
    }

    private func year(_ year: String, _ rows: [HomeLoanScheduleRow], _ schedule: HomeLoanSchedule) -> some View {
        HubPageSection(year) {
            HubRowGroup {
                ForEach(rows) { row in HomeLoanScheduleRowView(row: row, moratoriumMonths: schedule.moratoriumMonths) }
            }
        }
    }

    private func summary(_ schedule: HomeLoanSchedule) -> some View {
        VStack(alignment: .leading, spacing: HubTheme.Space.inner) {
            HubCardHeader(title: "Bank's schedule", area: .home, symbol: "tablecells", status: "Illustrative", showsChevron: false)
            HubMetricValueView(value: HubMetricValue(caption: "Due when EMIs start, \(HubFormat.date(schedule.firstEMIDate))",
                                                     value: HubFormat.paise(schedule.dueAtEMIStart)))
            VStack(alignment: .leading, spacing: 6) {
                if let monthly = schedule.moratoriumMonthlyInterest {
                    if schedule.moratoriumInterestTotal == monthly * Decimal(schedule.moratoriumMonths) {
                        line("Moratorium", "\(HubFormat.paise(monthly)) a month for \(HubFormat.count(schedule.moratoriumMonths, "month")), \(HubFormat.paise(schedule.moratoriumInterestTotal)) added")
                    } else {
                        line("Moratorium", "\(HubFormat.paise(schedule.moratoriumInterestTotal)) added over \(HubFormat.count(schedule.moratoriumMonths, "month")), \(HubFormat.paise(monthly)) in the last")
                    }
                }
                line("EMI", "\(HubFormat.paise(schedule.emi)) × \(schedule.emiCount) of \(schedule.emiCount + 1) instalments")
                line("Last instalment", "\(HubFormat.paise(schedule.lastInstalment)) on \(HubFormat.date(schedule.lastDate))")
                line("Total interest", HubFormat.paise(schedule.totalInterest))
                line("Total payable", HubFormat.paise(schedule.totalPayable))
            }
        }
        .hubCardSurface()
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("home.schedule.summary")
    }

    private func line(_ label: String, _ value: String) -> some View {
        (Text(label + ": ").foregroundStyle(HubTheme.secondaryText) + Text(value).foregroundStyle(.primary))
            .font(HubType.supporting)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// Above the table once a rate change applies: the EMI kept, the end that moved, and the EMI that
    /// would keep the sanction's end with the day it would start. nil at the sanction's rate.
    static func rateNote(_ schedule: HomeLoanSchedule) -> String? {
        guard schedule.rateChangesApplied else { return nil }
        let end = HubFormat.monthYear(String(schedule.lastDate.prefix(7)))
        let shift = schedule.monthsBeyondTenure
        let moved = shift == 0 ? "in the sanction's last month"
            : "\(HubFormat.count(abs(shift), "month")) \(shift > 0 ? "later" : "earlier") than the sanction's tenure"
        var note = "The EMI stays \(HubFormat.paise(schedule.emi)) after the rate change, so the table now ends \(end), \(moved)."
        if shift != 0, let keep = schedule.emiToKeepTenure, let from = schedule.emiToKeepTenureFrom {
            let start = from == schedule.firstEMIDate ? "the first EMI" : HubFormat.date(from)
            note += " Keeping the original end date would need an EMI of about \(HubFormat.paise(keep)) from \(start)."
        }
        return note
    }

    private func about(_ schedule: HomeLoanSchedule) -> some View {
        HubAboutSection(howTo: ["Each row is one month of the bank's illustrative table: what is paid, how it splits into principal and interest, and what is still due after it.",
                                "The summary at the top gives the amount due when EMIs start, the EMI and how many, the last instalment and the totals."],
                        paragraphs: [
                            "The table assumes the whole \(HubFormat.compactRupees(loan.sanctionedAmount)) is outstanding from the sanction date. Each moratorium month's interest is worked out on that full amount and added to what is due, without interest on interest.",
                            "The bank charges interest only on what it has released, so while the loan is partly drawn the real interest is lower than this table's.",
                            "Paying the moratorium interest each month instead of letting it be added lowers the amount due when EMIs start, and with it every later row.",
                            "Interest is rounded to the paisa each month, as the bank prints it; the last instalment clears what is left, so it differs from the EMI.",
                        ] + (schedule.rateChangesApplied ? [
                            "Since the rate changed, each month's interest is at the rate in force on that row's date. The EMI stays as sanctioned, so the table runs until what is due is cleared: later after a rise, sooner after a cut. The EMI to keep the original end date starts at the first EMI on or after the latest change, at that rate, on what is due then, over the months left to the original end; ask the lender before changing the EMI.",
                        ] : []),
                        sources: ["\(loan.lender), sanction of \(HomeText.date(loan.sanctionedOn)) at \(HomeText.percent(loan.annualRate))"]
                            + loan.sortedRateChanges.map { "Rate \(HomeText.percent($0.annualRate)) from \(HomeText.date($0.effectiveFrom))" })
    }
}

private struct HomeLoanScheduleRowView: View {
    let row: HomeLoanScheduleRow
    let moratoriumMonths: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline) {
                    Text(heading).font(.body)
                    Spacer(minLength: 8)
                    Text(amount).font(.body.weight(.semibold)).monospacedDigit()
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(heading).font(.body)
                    Text(amount).font(.body.weight(.semibold)).monospacedDigit()
                }
            }
            ForEach(details, id: \.self) { line in
                Text(line)
                    .font(HubType.supporting)
                    .foregroundStyle(HubTheme.secondaryText)
                    .monospacedDigit()
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, HubTheme.Space.cardPadding)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("home.schedule.month.\(row.month)")
    }

    private var heading: String {
        "Month \(row.month) · \(HubFormat.shortDate(row.date))"
    }

    private var amount: String {
        switch row.kind {
        case .sanction: HubFormat.paise(row.amountDue)
        case .moratorium: "No EMI"
        case .emi, .last: HubFormat.paise(row.instalment)
        }
    }

    /// Two short lines rather than one long one, so a wrap never splits a label from its amount.
    private var details: [String] {
        switch row.kind {
        case .sanction:
            ["Sanctioned; the table counts it all as outstanding from this day"]
        case .moratorium:
            ["Interest \(HubFormat.paise(row.interest)) added", "Due after it \(HubFormat.paise(row.amountDue))"]
        case .emi:
            ["Principal \(HubFormat.paise(row.principal)) · interest \(HubFormat.paise(row.interest))",
             "Due after it \(HubFormat.paise(row.amountDue))"]
        case .last:
            ["Last instalment: principal \(HubFormat.paise(row.principal)) · interest \(HubFormat.paise(row.interest))",
             "Nothing due after it"]
        }
    }
}

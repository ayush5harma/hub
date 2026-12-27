import SwiftUI
import HubCore

struct MetricRow: View {
    let label: String
    let value: String
    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label).foregroundStyle(.secondary)
            Spacer(minLength: 12)
            Text(value).fontWeight(.semibold).multilineTextAlignment(.trailing)
        }
        .font(.subheadline)
        .accessibilityElement(children: .combine)
    }
}

struct NoteBox: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.footnote)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

// The amount, number and date fields live in Design/HubFields.swift.

func amount(_ value: Double?) -> String { value.map(HubFormat.fullRupees) ?? "Not set" }
func percent(_ value: Double?) -> String { value.map { "\($0.formatted())%" } ?? "Not set" }

func validPlanDate(_ text: String, optional: Bool = false) -> Bool {
    if text.isEmpty { return optional }
    guard text.count == 10 else { return false }
    let formatter = DateFormatter()
    formatter.calendar = Calendar(identifier: .gregorian)
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = TimeZone(secondsFromGMT: 0)
    formatter.dateFormat = "yyyy-MM-dd"
    formatter.isLenient = false
    guard let date = formatter.date(from: text) else { return false }
    return formatter.string(from: date) == text
}

/// A purchase input's plain name, for the list of what is still blank.
func decisionInputTitle(_ key: String) -> String {
    switch key {
    case "bankAcceptedCost": "Bank accepted cost"
    case "bankValuation": "Bank valuation"
    case "sanctionedLoan": "Sanctioned loan"
    case "stampValue": "Stamp value"
    case "stampDuty": "Stamp duty"
    case "registrationFee": "Registration fee"
    case "gst": "GST"
    case "otherFees": "Other fees"
    case "mortgageCharges": "Mortgage charges"
    case "renovationBudget": "Renovation budget"
    case "renovationLoan": "Renovation loan"
    case "renovationRate": "Renovation rate"
    case "renovationYears": "Renovation term"
    case "alreadyPaid": "Already paid"
    case "tokenRequested": "Token requested"
    case "emergencyReserve": "Emergency reserve"
    case "operatingReserve": "Operating reserve"
    case "taxReserve": "Tax reserve"
    case "otherCommitted": "Other committed payments"
    case "monthlySpending": "Household spending"
    case "otherMonthlyEMIs": "Other monthly EMIs"
    case "monthlySIPs": "Monthly SIPs"
    case "isPromoterSale": "Promoter sale status"
    case "sellerResident": "Seller residence status"
    default: key
    }
}

import Foundation

/// The one rupee voice for text Core writes for people to read (Which card reasons, cap reasons, reminder
/// titles, Ask Hub action cards and the Ask Hub digest): the rupee sign, Indian grouping, paise only when
/// there are some. "₹28,537", "₹12,345.50", "₹1,00,000".
///
/// The app's `HubFormat.exactRupees` (Shared, also compiled into the widget, which does not link Core) is
/// the same format; the app's unit tests compare the two so the voice cannot drift.
public enum Rupees {
    private static let locale = Locale(identifier: "en_IN")

    public static func text(_ value: Double) -> String {
        guard value.isFinite else { return "Unknown" }
        // Decide on the paise after rounding to them, so 4.999 reads "₹5", not "₹5.00".
        let paise = (value * 100).rounded()
        let digits = paise.truncatingRemainder(dividingBy: 100) == 0 ? 0 : 2
        // The system writes a hyphen; Hub writes every negative amount with the minus sign (U+2212).
        // A value that rounds to nothing carries no sign.
        let rounded = paise == 0 ? 0 : value
        return rounded.formatted(.currency(code: "INR").locale(locale).precision(.fractionLength(digits)))
            .replacingOccurrences(of: "-", with: "\u{2212}")
    }
}

import SwiftUI
#if !HUB_WIDGET
import HubCore
#endif

/// Visual tokens shared by the app and the widget so both surfaces read as one product.
/// Content surfaces use standard grouped backgrounds; Liquid Glass stays on the system
/// navigation layer (tab bar, toolbars), following the Materials guidance.
enum HubTheme {
    // The first design system's values, used by HubDesign.swift and the widget. They stay until
    // the redesign retires those components; new components use Space, Radius and Size below.
    static let cardRadius: CGFloat = 24
    static let innerRadius: CGFloat = 14
    static let cardPadding: CGFloat = 18
    static let gutter: CGFloat = 16
    static let stackSpacing: CGFloat = 14
    /// Content column on iPad and in landscape; iPhone widths stay edge to edge.
    static let readableWidth: CGFloat = 720

    /// Spacing of the redesign, close to Health's measured card layout.
    enum Space {
        static let margin: CGFloat = 16
        static let cardPadding: CGFloat = 16
        static let cardGap: CGFloat = 12
        /// Above a section header, so sections read as groups rather than a run of cards.
        static let section: CGFloat = 28
        /// Between a card's header row and its body, and between stacked values.
        static let inner: CGFloat = 8
    }

    enum Radius {
        /// The standalone value; cards ask for a concentric shape with this as the minimum.
        static let card: CGFloat = 24
        static let inner: CGFloat = 14
    }

    /// Base sizes for @ScaledMetric properties: every one grows with Dynamic Type.
    enum Size {
        static let miniChartWidth: CGFloat = 64
        static let miniChartHeight: CGFloat = 44
        static let detailChartHeight: CGFloat = 240
        /// A Browse tile's glyph, as Health's Browse draws its category glyphs.
        static let tileSymbol: CGFloat = 32
        /// A Browse tile's least height, so a one-line name still leaves room under the glyph.
        static let tileMinimumHeight: CGFloat = 96
        static let rowSymbol: CGFloat = 28
        /// The smallest tappable size on iOS.
        static let minimumTarget: CGFloat = 44
    }

    /// Secondary text (captions, statuses, supporting sentences) on cards and the page. The
    /// system's secondary label is 60% grey: about 3.4:1 on a white card and 3.1:1 on the grouped
    /// page in light mode, which the accessibility audit flags at subheadline size. These opaque
    /// greys keep the same look at 4.5:1 or more in every appearance and contrast setting.
    static var secondaryText: Color { Color(uiColor: secondaryTextUIColor) }

    static var secondaryTextUIColor: UIColor {
        UIColor { traits in
            let high = traits.accessibilityContrast == .high
            if traits.userInterfaceStyle == .dark {
                return high ? rgb(184, 184, 192) : rgb(152, 152, 159)
            }
            return high ? rgb(80, 80, 86) : rgb(106, 106, 112)
        }
    }

    /// Text-only actions ("Edit", "Show All", "Show More ... Data", info) in the accent's hue.
    /// System blue measures about 3.6:1 on the light grouped page and 3.8:1 on an elevated dark
    /// card, which the audit flags at body size; these shades of it reach 4.5:1. Filled buttons
    /// keep the system accent, whose white label needs the brighter fill.
    static var actionText: Color { Color(uiColor: actionTextUIColor) }

    static var actionTextUIColor: UIColor {
        UIColor { traits in
            let high = traits.accessibilityContrast == .high
            if traits.userInterfaceStyle == .dark {
                return high ? rgb(120, 184, 255) : rgb(64, 156, 255)
            }
            return high ? rgb(0, 78, 170) : rgb(0, 98, 204)
        }
    }

    /// Fill of the one filled button in a card (white label). System blue under white text is
    /// about 4.0:1 in light mode and 3.6:1 in dark, which the audit flags; this shade is 5.8:1.
    static var prominentFill: Color { Color(uiColor: prominentFillUIColor) }

    static var prominentFillUIColor: UIColor {
        UIColor { traits in
            traits.accessibilityContrast == .high ? rgb(0, 78, 170) : rgb(0, 98, 204)
        }
    }

    fileprivate static func rgb(_ red: CGFloat, _ green: CGFloat, _ blue: CGFloat) -> UIColor {
        UIColor(red: red / 255, green: green / 255, blue: blue / 255, alpha: 1)
    }

    /// Red is overdue and nothing else (the refresh's rules, 27 Dec 2026). Every late date takes this
    /// shade, never `.red`.
    static var overdueText: Color { Color(uiColor: overdueTextUIColor) }
    static var overdueTextUIColor: UIColor { textShade(of: .systemRed) }

    /// Orange is "wrong but not late" (below a floor, credited short, a value missing), always beside a
    /// symbol and words.
    static var cautionText: Color { Color(uiColor: cautionTextUIColor) }
    static var cautionTextUIColor: UIColor { textShade(of: .systemOrange) }

    /// A bordered button's fill is its tint at about this strength: read off the move-in item page
    /// (28 Dec 2026), and taken a little high so the shade on it errs towards contrast.
    static let borderedFillOpacity: CGFloat = 0.2

    /// Smallest contrast text in a hue may have against the card and the page: WCAG's 4.5:1 for
    /// small text, and 7:1 with Increase Contrast, where the area shades already go that far.
    static let minimumTextContrast = 4.5
    static let increasedTextContrast = 7.0

    /// The shade of `base` that text can use: in light mode `base` darkened toward black, in dark
    /// mode lightened toward white, by the least amount that reaches `minimumTextContrast`
    /// (`increasedTextContrast` with Increase Contrast) on both the card and the page fill of the
    /// same appearance and elevation. Scaling toward black keeps the hue, so a yellow category's
    /// title reads as a deep ochre rather than as a different colour. A hue that already passes is
    /// returned unchanged. `onTint` is the opacity of a fill of the same hue behind the text, as a pill
    /// has: plain orange on 14% orange was not readable.
    static func textShade(of base: UIColor, onTint: CGFloat = 0) -> UIColor {
        UIColor { traits in
            let colour = base.resolvedColor(with: traits)
            let fills = [UIColor.secondarySystemGroupedBackground, .systemGroupedBackground]
                .map { mix($0.resolvedColor(with: traits), colour, onTint) }
            let target = (traits.accessibilityContrast == .high ? increasedTextContrast : minimumTextContrast) + 0.05
            let toward: UIColor = traits.userInterfaceStyle == .dark ? .white : .black
            func passes(_ candidate: UIColor) -> Bool { fills.allSatisfy { contrast(candidate, $0) >= target } }
            guard !passes(colour) else { return colour }
            // Bisection on the mix amount: contrast against a fixed fill only grows as the mix
            // moves toward black (light) or white (dark), so the least passing amount is unique.
            var low: CGFloat = 0, high: CGFloat = 1
            for _ in 0..<16 {
                let middle = (low + high) / 2
                if passes(mix(colour, toward, middle)) { high = middle } else { low = middle }
            }
            return mix(colour, toward, high)
        }
    }

    /// WCAG 2 contrast ratio of two opaque sRGB colours.
    static func contrast(_ first: UIColor, _ second: UIColor) -> Double {
        let a = luminance(first), b = luminance(second)
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    private static func luminance(_ colour: UIColor) -> Double {
        let (red, green, blue) = components(colour)
        func linear(_ channel: CGFloat) -> Double {
            let value = Double(min(max(channel, 0), 1))
            return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }

    private static func mix(_ colour: UIColor, _ other: UIColor, _ amount: CGFloat) -> UIColor {
        let (r1, g1, b1) = components(colour), (r2, g2, b2) = components(other)
        return UIColor(red: r1 + (r2 - r1) * amount, green: g1 + (g2 - g1) * amount, blue: b1 + (b2 - b1) * amount, alpha: 1)
    }

    private static func components(_ colour: UIColor) -> (CGFloat, CGFloat, CGFloat) {
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        colour.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        return (red, green, blue)
    }

    /// The category palette of the colourful Browse (29 Nov 2026). System
    /// colours only, so dark and Increase Contrast variants come from iOS. Glyphs and washes use
    /// `color`; text in a hue uses `textColor`, a shade tested to 4.5:1. Which category takes
    /// which hue is HubCategoryStyle.swift's; the widget shares this file and uses none of it yet.
    enum Hue: String, CaseIterable, Sendable {
        case teal, blue, cyan, brown, red, yellow, green, gray, indigo, purple, orange, mint, pink

        var uiColor: UIColor {
            switch self {
            case .teal: .systemTeal
            case .blue: .systemBlue
            case .cyan: .systemCyan
            case .brown: .systemBrown
            case .red: .systemRed
            case .yellow: .systemYellow
            case .green: .systemGreen
            case .gray: .systemGray
            case .indigo: .systemIndigo
            case .purple: .systemPurple
            case .orange: .systemOrange
            case .mint: .systemMint
            case .pink: .systemPink
            }
        }

        var color: Color { Color(uiColor: uiColor) }

        /// The three area hues keep their areas' measured text shades, so a category page that
        /// keeps its area's hue titles its cards exactly as the area overview does.
        var textUIColor: UIColor {
            switch self {
            case .teal: Area.home.textUIColor
            case .indigo: Area.finance.textUIColor
            case .pink: Area.health.textUIColor
            default: HubTheme.textShade(of: uiColor)
            }
        }

        var textColor: Color { Color(uiColor: textUIColor) }

        /// The same wash as an area's, in this hue.
        var wash: LinearGradient {
            LinearGradient(colors: [color.opacity(0.32), color.opacity(0.12), color.opacity(0)],
                           startPoint: .top, endPoint: .bottom)
        }
    }

    enum Area: String, CaseIterable, Sendable {
        case home, finance, health

        var title: String {
            switch self {
            case .home: "Home"
            case .finance: "Finance"
            case .health: "Health"
            }
        }

        var symbol: String {
            switch self {
            case .home: "house"
            case .finance: "banknote"
            case .health: "heart"
            }
        }

        /// Each case names its own, so a symbol without a filled form is never assumed to have one.
        var filledSymbol: String {
            switch self {
            case .home: "house.fill"
            case .finance: "banknote.fill"
            case .health: "heart.fill"
            }
        }

        /// One hue per area; everything else on a card stays neutral so the hue carries meaning.
        /// For symbols and chart marks; text in the area's hue uses `textTint`.
        var tint: Color {
            switch self {
            case .home: .teal
            case .finance: .indigo
            case .health: .pink
            }
        }

        /// The area hue for text (card titles, tile labels). Measured against the card fill:
        /// system teal is 2.2:1 on a white card (the audit's sample), system pink 3.6:1 in light
        /// mode and 4.0:1 on an elevated dark card, system indigo 3.4:1 on a dark card, all under
        /// the 4.5:1 small text needs. Those cases use a shade of the same hue (about 5:1, 7:1 with
        /// Increase Contrast in light mode); system teal in dark mode passes and is kept. HubThemeContrastTests measures every area, appearance and contrast.
        var textTint: Color { Color(uiColor: textUIColor) }

        var textUIColor: UIColor {
            UIColor { traits in
                let dark = traits.userInterfaceStyle == .dark
                let high = traits.accessibilityContrast == .high
                switch (self, dark) {
                case (.home, false): return high ? HubTheme.rgb(0, 98, 105) : HubTheme.rgb(0, 122, 130)
                case (.health, false): return high ? HubTheme.rgb(176, 0, 62) : HubTheme.rgb(208, 16, 76)
                case (.health, true): return high ? HubTheme.rgb(255, 128, 155) : HubTheme.rgb(255, 100, 130)
                case (.finance, true): return high ? HubTheme.rgb(172, 170, 255) : HubTheme.rgb(140, 138, 255)
                default: return baseUIColor.resolvedColor(with: traits)
                }
            }
        }

        /// Words on a bordered button's fill of this hue, which is darker than a card or the page.
        var textOnFillUIColor: UIColor { HubTheme.textShade(of: baseUIColor, onTint: HubTheme.borderedFillOpacity) }

        var baseUIColor: UIColor {
            switch self {
            case .home: .systemTeal
            case .finance: .systemIndigo
            case .health: .systemPink
            }
        }

        /// The soft colour wash behind a category page's large title, strongest at the
        /// top and gone within about 200 pt. Low opacity keeps the primary-colour title readable.
        var wash: LinearGradient {
            LinearGradient(colors: [tint.opacity(0.32), tint.opacity(0.12), tint.opacity(0)],
                           startPoint: .top, endPoint: .bottom)
        }
    }
}

/// Text roles of the redesign. Dynamic Type text styles only, never fixed sizes, so
/// every role scales with the reader's setting.
enum HubType {
    /// A step below the page's own headline, so a page with seven sections does not shout seven times.
    static let sectionHeader = Font.title3.bold()
    /// The sentence that opens Today and the roadmap, aligned with the large title.
    static let pageHeadline = Font.title2.bold()
    /// A figure in a row. Not rounded: columns of rupees are read as a table.
    static let rowValue = Font.body.weight(.semibold).monospacedDigit()
    /// "Edit", "Show All" beside a section header, in the accent colour.
    static let sectionAction = Font.body.weight(.semibold)
    static let cardTitle = Font.headline
    /// The card's provenance slot: "As of 1 Nov", "Scenario", "Estimated".
    static let cardStatus = Font.subheadline
    static let valueCaption = Font.subheadline
    /// The one large number on a card or detail header; rounded, with digits that do not jiggle.
    static let value = Font.system(.largeTitle, design: .rounded, weight: .semibold).monospacedDigit()
    /// Smaller value for cards that show two or three numbers side by side.
    static let compactValue = Font.system(.title2, design: .rounded, weight: .semibold).monospacedDigit()
    static let unit = Font.title3.weight(.semibold)
    static let compactUnit = Font.subheadline.weight(.semibold)
    /// "LOWEST", "AVERAGE" above a detail chart's header value.
    static let headerCaption = Font.caption.weight(.semibold)
    static let highlight = Font.title3.weight(.semibold)
    /// Sentences never go below footnote; caption is for chart axes only.
    static let supporting = Font.subheadline
    static let footnote = Font.footnote
    static let axis = Font.caption
}

/// Display formatting only. Stored values keep their ISO dates and exact rupees.
enum HubFormat {
    private static let locale = Locale(identifier: "en_IN")
    private static var style: Date.FormatStyle {
        Date.FormatStyle(locale: locale, calendar: Calendar(identifier: .gregorian), timeZone: HubCalendar.timeZone)
    }

    static func parse(_ ymd: String) -> Date? { HubCalendar.date(ymd) }

    /// Tests set this so wording that depends on the year does not change on 1 January.
    @TaskLocal static var todayOverride: String?

    /// Today where the phone is, as the plan's dates are written.
    static var today: String { todayOverride ?? HubCalendar.dateString(Date()) }

    /// A day in another year than `today` carries its year, as Core's `DayWording.needsYear` says; the
    /// widget compiles this file without Core, so the rule is repeated here and the tests hold the two
    /// together.
    private static func isAnotherYear(_ ymd: String, than today: String) -> Bool { ymd.prefix(4) != today.prefix(4) }

    /// "2026-10-18" -> "18 Oct 2026". Anything unparsable is returned unchanged rather than hidden.
    static func date(_ ymd: String) -> String {
        guard let date = parse(ymd) else { return ymd }
        return date.formatted(style.day().month(.abbreviated).year())
    }

    /// "2026-10-18" -> "Sun, 18 Oct"; in another year, "18 Oct 2029" without the weekday.
    static func weekdayDate(_ ymd: String) -> String { weekdayDate(ymd, today: today) }

    static func weekdayDate(_ ymd: String, today: String) -> String {
        guard let parsed = parse(ymd) else { return ymd }
        if isAnotherYear(ymd, than: today) { return date(ymd) }
        return parsed.formatted(style.weekday(.abbreviated).day().month(.abbreviated))
    }

    /// "2026-11" -> "Nov 2026". Anything unparsable is returned unchanged.
    static func monthYear(_ yearMonth: String) -> String {
        guard let date = parse(yearMonth + "-01") else { return yearMonth }
        return date.formatted(style.month(.abbreviated).year())
    }

    /// "2026-10-18" -> "Sun".
    static func weekday(_ ymd: String) -> String {
        guard let date = parse(ymd) else { return "" }
        return date.formatted(style.weekday(.abbreviated))
    }

    /// "2026-10-18" -> "18 Oct"; in another year, "18 Oct 2029".
    static func shortDate(_ ymd: String) -> String { shortDate(ymd, today: today) }

    static func shortDate(_ ymd: String, today: String) -> String {
        guard let parsed = parse(ymd) else { return ymd }
        if isAnotherYear(ymd, than: today) { return date(ymd) }
        return parsed.formatted(style.day().month(.abbreviated))
    }

    /// An ISO 8601 instant such as the sync records -> "16 Oct 2026, 12:24 pm"; other strings pass through.
    static func timestamp(_ iso: String) -> String {
        guard let date = ISO8601DateFormatter().date(from: iso) else { return iso }
        return date.formatted(style.day().month(.abbreviated).year().hour().minute())
    }

    /// "07:30" -> "7:30 am"; other strings pass through.
    static func time(_ hhmm: String) -> String {
        let parts = hhmm.split(separator: ":")
        guard parts.count == 2, let hour = Int(parts[0]), let minute = Int(parts[1]), (0...23).contains(hour), (0...59).contains(minute) else { return hhmm }
        let suffix = hour < 12 ? "am" : "pm"
        let displayHour = hour % 12 == 0 ? 12 : hour % 12
        return String(format: "%d:%02d %@", displayHour, minute, suffix)
    }

    /// Minutes as a block length: 5 -> "5 min", 60 -> "1 h", 90 -> "1 h 30 min".
    static func duration(minutes: Int) -> String {
        let hours = minutes / 60, rest = minutes % 60
        if hours == 0 { return "\(minutes) min" }
        return rest == 0 ? "\(hours) h" : "\(hours) h \(rest) min"
    }

    /// Indian compact amounts for headlines: ₹1.34 Cr, ₹5.4 L, ₹61,250. Full precision stays
    /// in detail rows and accessibility labels.
    static func compactRupees(_ value: Double) -> String {
        guard value.isFinite else { return "Unknown" }
        let magnitude = abs(value)
        // Pick the unit after rounding so ₹99,99,999 reads ₹1 Cr, not ₹100 L; a rounded zero carries no sign.
        let crores = (magnitude / 10_000_000 * 100).rounded() / 100
        let lakhs = (magnitude / 100_000 * 100).rounded() / 100
        let rupees = magnitude.rounded()
        let sign = value < 0 && rupees > 0 ? "−" : ""
        if crores >= 1 {
            return sign + "₹" + crores.formatted(.number.precision(.fractionLength(0...2)).locale(locale)) + " Cr"
        }
        if lakhs >= 1 {
            return sign + "₹" + lakhs.formatted(.number.precision(.fractionLength(0...2)).locale(locale)) + " L"
        }
        return sign + fullRupees(rupees)
    }

    static func fullRupees(_ value: Double) -> String {
        signed((abs(value) < 0.5 ? 0 : value).formatted(.currency(code: "INR").locale(locale).precision(.fractionLength(0))))
    }

    /// The system writes a hyphen; every negative amount takes the minus sign (U+2212).
    private static func signed(_ amount: String) -> String { amount.replacingOccurrences(of: "-", with: "\u{2212}") }

    /// Exact rupees with paise only when there are some: statement rows ("₹2,300.50") and amounts a person
    /// typed. The same format as Core's `Rupees.text`, which the unit tests hold it to; the widget compiles
    /// this file without Core, so it cannot simply call it.
    static func exactRupees(_ value: Double) -> String {
        guard value.isFinite else { return "Unknown" }
        let paise = (value * 100).rounded()
        guard paise.truncatingRemainder(dividingBy: 100) != 0 else { return fullRupees(value) }
        return signed(value.formatted(.currency(code: "INR").locale(locale).precision(.fractionLength(2))))
    }

    static func count(_ value: Int, _ singular: String, _ plural: String? = nil) -> String {
        "\(value) " + (value == 1 ? singular : (plural ?? singular + "s"))
    }
}

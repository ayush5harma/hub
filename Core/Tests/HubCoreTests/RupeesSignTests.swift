import Testing
@testable import HubCore

/// Review finding A6, 27 Dec 2026: "-₹4,64,800" with a hyphen stood beside "−₹20,000" with a minus.
@Suite("Rupee minus sign")
struct RupeesSignTests {
    @Test("a negative amount is written with the minus sign, never a hyphen")
    func minus() {
        #expect(Rupees.text(-464_800) == "\u{2212}₹4,64,800")
        #expect(Rupees.text(-2_300.5) == "\u{2212}₹2,300.50")
        #expect(Rupees.text(20_000) == "₹20,000")
        #expect(Rupees.text(-0.001) == "₹0", "a rounded zero carries no sign")
    }
}

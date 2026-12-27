import Testing
@testable import HubCore

@Suite("One rupee voice")
struct RupeesTests {
    @Test("Rupee sign, Indian grouping, paise only when there are some",
          arguments: [(0.0, "₹0"), (499, "₹499"), (28_537, "₹28,537"), (1_00_000, "₹1,00,000"),
                      (75_00_000, "₹75,00,000"), (1_34_00_000, "₹1,34,00,000"), (12_345.5, "₹12,345.50"),
                      (3_293.5, "₹3,293.50"), (0.25, "₹0.25"), (1.875, "₹1.88"), (4.999, "₹5")])
    func formats(value: Double, expected: String) {
        #expect(Rupees.text(value) == expected)
    }

    @Test("A value that is not a number says so instead of printing a figure")
    func nonFinite() {
        #expect(Rupees.text(.nan) == "Unknown")
        #expect(Rupees.text(.infinity) == "Unknown")
    }

    @Test("Core's reader-facing strings no longer print Rs")
    func noRsInCoreText() {
        #expect(HubAssistantDigest.rupees(40_28_536.99) == "₹40,28,536.99")
        #expect(!Rupees.text(1_500).contains("Rs"))
    }
}

import Foundation
import SwiftUI
import Testing
import HubCore
@testable import Hub

/// A value a test binding reads and writes, counting the writes.
@MainActor private final class Box<Value> {
    var value: Value
    var writes = 0
    init(_ value: Value) { self.value = value }
    var binding: Binding<Value> {
        Binding(get: { self.value }, set: { self.value = $0; self.writes += 1 })
    }
}

@MainActor
@Suite("Form field kit: amounts")
struct HubAmountFieldTests {
    @Test("Western and lakh grouping parse to the same number",
          arguments: [("75,00,000", 7_500_000.0), ("7,500,000", 7_500_000), ("1,00,000.25", 100_000.25),
                      ("12,34,56,789", 123_456_789), ("1,000", 1_000), ("7500000", 7_500_000), ("0", 0), ("0.5", 0.5)])
    func parsesGrouping(text: String, expected: Double) {
        #expect(NumericFieldText.parse(text, percentage: false) == expected)
    }

    @Test("Empty, malformed and negative text is not an amount",
          arguments: ["", "   ", "1,5", "12,3456", "1,00,0000", ",100", "1.2.3", "₹500", "-5", "abc", "nan", "inf"])
    func rejects(text: String) {
        #expect(NumericFieldText.parse(text, percentage: false) == nil)
    }

    @Test("Percentages stop at 100")
    func percentages() {
        #expect(NumericFieldText.parse("8.5", percentage: true) == 8.5)
        #expect(NumericFieldText.parse("100.01", percentage: true) == nil)
    }

    @Test("Resting text uses Indian grouping",
          arguments: [(7_500_000.0, "75,00,000"), (100_000.25, "1,00,000.25"), (999, "999"), (1_000, "1,000"),
                      (12_345, "12,345"), (1_34_00_000, "1,34,00,000"), (0.001, "0.001")])
    func groups(value: Double, expected: String) {
        #expect(NumericFieldText.grouped(value) == expected)
    }

    @Test("Unknown rests as empty text, so the field shows Not set")
    func unknownIsEmpty() {
        #expect(NumericFieldText.grouped(nil).isEmpty)
        #expect(NumericFieldText.spoken(nil, unit: "₹") == "Not set")
    }

    @Test("What the field shows at rest reads back as exactly the stored number",
          arguments: [0, 7, 999, 1_000, 12_345, 100_000, 7_500_000, 12_345_678.9, 1_234_567.891234, 0.001, 0.000001,
                      1e-7, 0.1 + 0.2, 9_007_199_254_740_992, 1e16, 123_456_789_012.5])
    func roundTrip(value: Double) {
        #expect(NumericFieldText.parse(NumericFieldText.grouped(value), percentage: false) == value)
        #expect(NumericFieldText.parse(NumericFieldText.display(value), percentage: false) == value)
    }

    @Test("A stored negative stays readable and is not reparsed into something else")
    func negativeShownRaw() {
        #expect(NumericFieldText.grouped(-500_000) == "-500000")
        #expect(NumericFieldText.parse("-500000", percentage: false) == nil)
    }

    @Test("VoiceOver hears rupees, or the number and its unit")
    func spoken() {
        #expect(NumericFieldText.spoken(7_500_000, unit: "₹") == "₹75,00,000")
        #expect(NumericFieldText.spoken(1_900.507, unit: "₹") == "₹1,900.51")
        #expect(NumericFieldText.spoken(8.5, unit: "%") == "8.5%")
        #expect(NumericFieldText.spoken(240, unit: "months") == "240 months")
        #expect(NumericFieldText.spoken(1_500, unit: "₹/sq ft") == "₹1,500 per sq ft")
    }

    @Test("The rupee sign leads; any other unit, or what follows the sign, trails")
    func affixes() {
        let rupees = NumericFieldText.affixes("₹"), perFoot = NumericFieldText.affixes("₹/sq ft")
        let percent = NumericFieldText.affixes("%"), units = NumericFieldText.affixes("units")
        #expect(rupees.leading == "₹" && rupees.trailing == nil)
        #expect(perFoot.leading == "₹" && perFoot.trailing == "/sq ft")
        #expect(percent.leading == nil && percent.trailing == "%")
        #expect(units.leading == nil && units.trailing == "units")
    }
}

@Suite("Form field kit: one rupee voice")
struct HubCurrencyVoiceTests {
    @Test("The app's exact rupees and Core's are the same text",
          arguments: [0.0, 499, 28_537, 1_00_000, 75_00_000, 12_345.5, 3_293.5, 0.25, 1.875, 4.999, -500, -12.5, 2_300.5])
    func sameVoice(value: Double) {
        #expect(HubFormat.exactRupees(value) == Rupees.text(value))
    }

    @Test("Whole rupees print as the full-rupee format, without paise")
    func wholeMatchesFull() {
        for value in [0.0, 1, 999, 1_00_000, 1_34_00_000] {
            #expect(HubFormat.exactRupees(value) == HubFormat.fullRupees(value))
        }
        #expect(HubFormat.exactRupees(2_300.5) == "₹2,300.50")
    }

    @Test("Unknown amounts read Not set, not a zero")
    func unknownAmount() {
        #expect(amount(nil) == "Not set")
        #expect(amount(75_00_000) == "₹75,00,000")
    }

    @Test("Rule labels from the catalog and the hub show the rupee sign; other words are left alone",
          arguments: [("2 RP per Rs 100", "2 RP per ₹100"), ("Rs. 1,500 voucher", "₹1,500 voucher"),
                      ("Rs 1.5 lakh in a quarter", "₹1.5 lakh in a quarter"), ("Mrs Rao", "Mrs Rao"),
                      ("Rs", "Rs"), ("Utilities 4 RP per Rs 200, capped", "Utilities 4 RP per ₹200, capped")])
    func rupeeSign(label: String, expected: String) {
        #expect(CardText.rupeeSign(label) == expected)
    }
}

@MainActor
@Suite("Form field kit: plan dates")
struct HubDateFieldTests {
    @Test("Empty and nil are Not set; a real day is a date; anything else is shown as written")
    func states() {
        #expect(HubDateValue("") == .notSet)
        #expect(HubDateValue(nil) == .notSet)
        #expect(HubDateValue("2026-11-28") == .date(HubISODate.date("2026-11-28")!))
        #expect(HubDateValue("2026-02-30") == .unreadable("2026-02-30"))
        #expect(HubDateValue("2026-2-3") == .unreadable("2026-2-3"))
        #expect(HubDateValue("end of Dec") == .unreadable("end of Dec"))
        #expect(HubDateValue("2026-11-28T10:00") == .unreadable("2026-11-28T10:00"))
    }

    @Test("A plan date survives the picker unchanged",
          arguments: ["2026-11-28", "2028-02-29", "2026-12-31", "2027-01-01", "2026-03-29", "2032-10-28"])
    func roundTrip(iso: String) throws {
        let date = try #require(HubISODate.date(iso))
        #expect(HubISODate.string(date) == iso)
    }

    @Test("Reading the picker never writes, and picking the stored day writes nothing")
    func readsDoNotWrite() throws {
        let box = Box("2026-11-28")
        let picker = HubISODate.picker(box.binding)
        #expect(HubISODate.string(picker.wrappedValue) == "2026-11-28")
        picker.wrappedValue = try #require(HubISODate.date("2026-11-28"))
        #expect(box.writes == 0)
        picker.wrappedValue = try #require(HubISODate.date("2026-12-05"))
        #expect(box.value == "2026-12-05")
        #expect(box.writes == 1)
    }

    @Test("A day picked late in the evening is stored as that day in India")
    func lateEvening() throws {
        let box = Box("2026-11-28")
        let picker = HubISODate.picker(box.binding)
        let evening = try #require(HealthEngine.calendar.date(from: DateComponents(year: 2026, month: 12, day: 1, hour: 23, minute: 30)))
        picker.wrappedValue = evening
        #expect(box.value == "2026-12-01")
    }

    @Test("Not set stays an empty string until a date is picked")
    func notSetSurvives() {
        let box = Box("")
        let picker = HubISODate.picker(box.binding)
        _ = picker.wrappedValue
        #expect(box.value.isEmpty)
        #expect(box.writes == 0)
    }

    @Test("An optional date: nil stays nil, a pick writes the day, a clear writes nil")
    func optionalDate() {
        let box = Box<String?>(nil)
        let text = HubISODate.text(box.binding)
        #expect(text.wrappedValue.isEmpty)
        text.wrappedValue = ""
        #expect(box.value == nil)
        #expect(box.writes == 0)
        text.wrappedValue = "2026-12-05"
        #expect(box.value == "2026-12-05")
        text.wrappedValue = ""
        #expect(box.value == nil)
        #expect(box.writes == 2)
    }

    @Test("An empty string an older plan stored in an optional date is left as it is")
    func storedEmptyStringUntouched() {
        let box = Box<String?>("")
        let text = HubISODate.text(box.binding)
        #expect(HubDateValue(text.wrappedValue) == .notSet)
        #expect(box.value == "")
        #expect(box.writes == 0)
    }
}

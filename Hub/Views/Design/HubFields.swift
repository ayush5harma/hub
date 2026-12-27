import SwiftUI
import HubCore

// The form field kit: every input keeps its label on screen, says "Not set" when empty, edits
// amounts with the rupee sign in front, and edits plan dates with a date picker while the plan keeps
// them as "YYYY-MM-DD" text. Nothing here writes to the plan unless the owner changes the field.

/// The one word an empty field shows (the audit found "Not set", "Unknown" and "Required" side by side).
enum HubFieldText {
    static let notSet = "Not set"
}

/// A field row whose label stays visible: label and control on one line at normal sizes, the control under
/// its label at accessibility sizes so neither is clipped. The visible label is hidden from VoiceOver
/// because the control carries the same title as its own label.
struct HubFieldRow<Field: View>: View {
    let title: String
    /// Text inputs line up on their baselines; a date picker capsule has none, so dates centre.
    var alignment: VerticalAlignment = .firstTextBaseline
    @ViewBuilder let field: Field
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let stacked = dynamicTypeSize.isAccessibilitySize
        let layout = stacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
            : AnyLayout(HStackLayout(alignment: alignment, spacing: 12))
        layout {
            Text(title)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityHidden(true)
            if !stacked { Spacer(minLength: 0) }
            field
        }
    }
}

// MARK: Text

/// A text field with a persistent label: the title beside a one-line field, above a multi-line one.
struct HubTextField: View {
    let title: String
    @Binding var text: String
    var axis: Axis = .horizontal
    var identifier: String? = nil
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        if axis == .vertical {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.subheadline).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityHidden(true)
                field
            }
        } else {
            HubFieldRow(title: title) {
                field.multilineTextAlignment(dynamicTypeSize.isAccessibilitySize ? .leading : .trailing)
            }
        }
    }

    private var field: some View {
        // The title passed to TextField reached VoiceOver as an empty label (measured on the rate
        // sheet's Note, Dec 2026), so it is set outright.
        TextField(title, text: $text, prompt: Text(HubFieldText.notSet), axis: axis)
            .accessibilityLabel(title)
            .modifier(HubOptionalIdentifier(identifier: identifier))
    }
}

struct HubOptionalIdentifier: ViewModifier {
    let identifier: String?
    func body(content: Content) -> some View {
        if let identifier { content.accessibilityIdentifier(identifier) } else { content }
    }
}

// MARK: Amounts

enum NumericFieldText {
    // Double.description is shortest-round-trip; display must never round and write back to the plan.
    // A whole number is shown without ".0" (exactly representable below 2^53), nothing else changes.
    static func display(_ value: Double) -> String {
        if value.isFinite, value == value.rounded(), abs(value) < 9_007_199_254_740_992 { return String(Int64(value)) }
        return String(value)
    }
    static func display(_ value: Double?) -> String { value.map(display) ?? "" }

    /// The resting text of an amount: Indian grouping ("75,00,000", "1,00,000.25") so a lakh is readable at a
    /// glance. Only plain digits are grouped; an exponent form or a negative stays as `display` gives it, so
    /// `parse(grouped(x)) == x` for every value the field can hold.
    static func grouped(_ value: Double?) -> String {
        guard let value else { return "" }
        let raw = display(value)
        let parts = raw.split(separator: ".", maxSplits: 1, omittingEmptySubsequences: false)
        guard let whole = parts.first, whole.count > 3, asciiDigits(whole),
              parts.count == 1 || asciiDigits(parts[1]) else { return raw }
        var groups = [String(whole.suffix(3))]
        var rest = whole.dropLast(3)
        while !rest.isEmpty {
            groups.insert(String(rest.suffix(2)), at: 0)
            rest = rest.dropLast(2)
        }
        return groups.joined(separator: ",") + (parts.count == 2 ? "." + parts[1] : "")
    }

    static func parse(_ text: String, percentage: Bool) -> Double? {
        let entered = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalized: String
        if entered.contains(",") {
            // Commas are grouping only. Reject decimal-comma and malformed grouping
            // rather than silently turning "1,000" into 1 or "1,5" into 1.5.
            let parts = entered.split(separator: ".", omittingEmptySubsequences: false)
            guard parts.count <= 2,
                  parts.count == 1 || (!parts[1].isEmpty && asciiDigits(parts[1])) else { return nil }
            let groups = parts[0].split(separator: ",", omittingEmptySubsequences: false)
            guard groups.count >= 2, (1...3).contains(groups[0].count), asciiDigits(groups[0]) else { return nil }
            let western = groups.dropFirst().allSatisfy { $0.count == 3 && asciiDigits($0) }
            let indian = groups.last.map { $0.count == 3 && asciiDigits($0) } == true
                && groups.dropFirst().dropLast().allSatisfy { $0.count == 2 && asciiDigits($0) }
            guard western || indian else { return nil }
            normalized = groups.joined() + (parts.count == 2 ? "." + parts[1] : "")
        } else {
            normalized = entered
        }
        guard let number = Double(normalized), number.isFinite, number >= 0,
              !percentage || number <= 100 else { return nil }
        return number
    }

    /// What VoiceOver hears for a resting amount: rupees for "₹" ("₹1,500 per sq ft" for "₹/sq ft"), the
    /// number and its unit otherwise.
    static func spoken(_ value: Double?, unit: String) -> String {
        guard let value else { return HubFieldText.notSet }
        if unit.hasPrefix("₹") {
            let rest = unit.dropFirst()
            return HubFormat.exactRupees(value) + (rest.hasPrefix("/") ? " per " + rest.dropFirst() : rest.isEmpty ? "" : " " + rest)
        }
        return grouped(value) + (unit == "%" ? "%" : " " + unit)
    }

    /// A rupee unit leads the number ("₹" before "1,500"); whatever follows the sign, or any other unit,
    /// trails it ("/sq ft", "%", "units").
    static func affixes(_ unit: String) -> (leading: String?, trailing: String?) {
        guard unit.hasPrefix("₹") else { return (nil, unit.isEmpty ? nil : unit) }
        let rest = String(unit.dropFirst())
        return ("₹", rest.isEmpty ? nil : rest)
    }

    private static func asciiDigits(_ text: Substring) -> Bool {
        !text.isEmpty && text.utf8.allSatisfy { (48...57).contains($0) }
    }
}

/// An amount that may be unknown. Empty means unknown (nil); "0" is a verified zero.
struct OptionalAmountField: View {
    let title: String
    @Binding var value: Double?
    var unit: String = "₹"
    /// Defaults to "field.<title>"; a form with its own test ids passes one.
    var identifier: String? = nil

    var body: some View {
        HubNumberEntry(title: title, value: $value, unit: unit, identifier: identifier ?? "field.\(title)")
    }
}

/// An amount the plan always has. Clearing the text leaves the stored amount as it was.
struct AmountField: View {
    let title: String
    @Binding var value: Double
    var unit: String = "₹"
    var identifier: String? = nil

    var body: some View {
        HubNumberEntry(title: title, value: Binding(get: { value }, set: { if let new = $0 { value = new } }),
                       unit: unit, identifier: identifier ?? "field.\(title)")
    }
}

/// The shared amount input. Grouped at rest, plain digits while focused (so typing never meets a comma),
/// and parsed as typed: the decimal pad has no Return, so Save right after typing must see the new amount.
/// It writes only while focused and only a value that differs, so opening a form never rewrites the plan.
private struct HubNumberEntry: View {
    let title: String
    @Binding var value: Double?
    let unit: String
    let identifier: String
    @State private var text = ""
    @FocusState private var focused: Bool
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let stacked = dynamicTypeSize.isAccessibilitySize
        HubFieldRow(title: title) {
            // The field hugs its text so the sign and unit sit against the number; the whole trailing
            // area still focuses it, so the target stays wide.
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                if !stacked { Spacer(minLength: 0) }
                if let leading = NumericFieldText.affixes(unit).leading {
                    Text(leading).foregroundStyle(.secondary).accessibilityHidden(true)
                }
                HubHuggingField(text: text) {
                    TextField(title, text: $text, prompt: Text(HubFieldText.notSet))
                        .keyboardType(.decimalPad)
                        .multilineTextAlignment(stacked ? .leading : .trailing)
                        .focused($focused)
                        .accessibilityLabel(title)  // empty otherwise, as HubTextField's
                        .accessibilityIdentifier(identifier)
                        .accessibilityValue(focused ? text : NumericFieldText.spoken(value, unit: unit))
                }
                if let trailing = NumericFieldText.affixes(unit).trailing {
                    Text(trailing).foregroundStyle(.secondary).accessibilityHidden(true)
                }
                if stacked { Spacer(minLength: 0) }
            }
            .frame(minWidth: 0, maxWidth: stacked ? .infinity : 190, minHeight: 32)
            .contentShape(Rectangle())
            .onTapGesture { focused = true }
        }
        .onAppear { text = NumericFieldText.grouped(value) }
        .onChange(of: text) { _, newValue in
            guard focused else { return }
            if newValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                if value != nil { value = nil }
            } else if let parsed = NumericFieldText.parse(newValue, percentage: unit == "%"), parsed != value {
                value = parsed
            }
        }
        .onChange(of: value) { _, newValue in
            if !focused { text = NumericFieldText.grouped(newValue) }
        }
        .onChange(of: focused) { _, isFocused in
            text = isFocused ? NumericFieldText.display(value) : NumericFieldText.grouped(value)
        }
    }
}

/// A whole number that may be unknown (months, years).
struct OptionalIntField: View {
    let title: String
    @Binding var value: Int?
    var unit: String? = nil
    var identifier: String? = nil
    @State private var text = ""
    @FocusState private var focused: Bool
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let stacked = dynamicTypeSize.isAccessibilitySize
        HubFieldRow(title: title) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                if !stacked { Spacer(minLength: 0) }
                HubHuggingField(text: text) {
                    TextField(title, text: $text, prompt: Text(HubFieldText.notSet))
                        .keyboardType(.numberPad)
                        .multilineTextAlignment(stacked ? .leading : .trailing)
                        .focused($focused)
                        .accessibilityIdentifier(identifier ?? "field.\(title)")
                        .accessibilityValue(focused ? text : (value.map { "\($0)" + (unit.map { " " + $0 } ?? "") } ?? HubFieldText.notSet))
                }
                if let unit { Text(unit).foregroundStyle(.secondary).accessibilityHidden(true) }
                if stacked { Spacer(minLength: 0) }
            }
            .frame(minWidth: 0, maxWidth: stacked ? .infinity : 160, minHeight: 32)
            .contentShape(Rectangle())
            .onTapGesture { focused = true }
        }
        .onAppear { text = value.map(String.init) ?? "" }
        .onChange(of: text) { _, newValue in
            // Only what the owner types is written: opening the form must not touch the plan.
            guard focused else { return }
            let entered = newValue.trimmingCharacters(in: .whitespaces)
            if entered.isEmpty { if value != nil { value = nil } }
            else if let parsed = Int(entered), parsed >= 0, parsed != value { value = parsed }
        }
        .onChange(of: value) { _, newValue in
            if !focused { text = newValue.map(String.init) ?? "" }
        }
        .onChange(of: focused) { _, isFocused in
            if !isFocused { text = value.map(String.init) ?? "" }
        }
    }
}

/// Sizes a one-line field to what it shows (its text, or "Not set" when empty) so a sign or unit beside it
/// sits against the number. `fixedSize` on the field itself also reserved the prompt's width, which left
/// a gap before short amounts ("₹   13,000"). Stacked at accessibility sizes it hugs too, so "8.5 %"
/// stays together instead of the unit drifting to the far edge.
private struct HubHuggingField<Field: View>: View {
    let text: String
    @ViewBuilder let field: Field

    var body: some View {
        Text(text.isEmpty ? HubFieldText.notSet : text)
            .lineLimit(1)
            .padding(.trailing, 2)
            .hidden()
            .overlay(alignment: .trailing) { field }
    }
}

// MARK: Dates

/// What a stored plan date holds. "" (or nil) is Not set; text that is not a real day, such as a note an
/// older plan kept in a date field, is shown as written and left alone until the owner picks a date.
enum HubDateValue: Equatable {
    case notSet
    case date(Date)
    case unreadable(String)

    init(_ iso: String?) {
        guard let iso, !iso.isEmpty else { self = .notSet; return }
        if let date = HubISODate.date(iso) { self = .date(date) } else { self = .unreadable(iso) }
    }
}

/// The bridge between a picker's `Date` and the plan's "YYYY-MM-DD" text, in the plan's calendar.
enum HubISODate {
    /// Strict: "2026-02-30", "2026-2-3" and "2026-11-28T10:00" are not plan dates.
    static func date(_ iso: String) -> Date? {
        guard iso.count == 10 else { return nil }
        return HealthEngine.date(iso)
    }

    static func string(_ date: Date) -> String { HealthEngine.dateString(date) }

    /// The picker's binding. Reading never writes; picking the day already stored writes nothing, so a field
    /// the owner only looks at keeps its exact text. `fallback` is what the picker shows while the text is
    /// not a date (the picker is only on screen once a date is set, so it is a guard, not a default).
    static func picker(_ iso: Binding<String>, fallback: Date = Date()) -> Binding<Date> {
        Binding(get: { date(iso.wrappedValue) ?? fallback },
                set: { picked in
                    let text = string(picked)
                    if text != iso.wrappedValue { iso.wrappedValue = text }
                })
    }

    /// An optional plan date as text: nil reads as "", and only an explicit clear ("") writes nil back.
    static func text(_ iso: Binding<String?>) -> Binding<String> {
        Binding(get: { iso.wrappedValue ?? "" },
                set: { new in
                    let stored: String? = new.isEmpty ? nil : new
                    if stored != iso.wrappedValue { iso.wrappedValue = stored }
                })
    }
}

/// A plan date edited with the system date picker. Not set shows a "Not set" button that sets today
/// (then adjusted in the picker); a set date can be cleared back to Not set when `clearable`.
struct HubDateField: View {
    let title: String
    @Binding var iso: String
    let identifier: String
    var clearable = true
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    init(_ title: String, iso: Binding<String>, identifier: String, clearable: Bool = true) {
        self.title = title; self._iso = iso; self.identifier = identifier; self.clearable = clearable
    }

    init(_ title: String, iso: Binding<String?>, identifier: String, clearable: Bool = true) {
        self.init(title, iso: HubISODate.text(iso), identifier: identifier, clearable: clearable)
    }

    var body: some View {
        HubFieldRow(title: title, alignment: .center) {
            // The picker's capsule fills the row by itself at accessibility sizes, so what sits beside it
            // goes under it there.
            let layout = dynamicTypeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                : AnyLayout(HStackLayout(alignment: .center, spacing: 4))
            layout {
                switch HubDateValue(iso) {
                case .date:
                    // The same zone as the saved YYYY-MM-DD, so the picked day is the day stored.
                    DatePicker(title, selection: HubISODate.picker($iso), displayedComponents: .date)
                        .labelsHidden()
                        .environment(\.timeZone, HealthEngine.calendar.timeZone)
                        .environment(\.calendar, HealthEngine.calendar)
                        .accessibilityIdentifier(identifier)
                    if clearable { clearButton }
                case .notSet:
                    Button(HubFieldText.notSet) { iso = HubISODate.string(Date()) }
                        .buttonStyle(.bordered)
                        .accessibilityLabel(title)
                        .accessibilityValue(HubFieldText.notSet)
                        .accessibilityHint("Sets today's date, which you can then change.")
                        .accessibilityIdentifier(identifier + ".set")
                case .unreadable(let raw):
                    Label(raw, systemImage: "exclamationmark.triangle.fill")
                        .labelStyle(HubCautionLabelStyle())
                        .accessibilityLabel("\(title), \(raw), not a date")
                    Button("Pick") { iso = HubISODate.string(Date()) }
                        .buttonStyle(.bordered)
                        .accessibilityLabel("Pick a date for \(title)")
                        .accessibilityIdentifier(identifier + ".set")
                }
            }
        }
    }

    private var clearButton: some View {
        Button { iso = "" } label: {
            Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
        }
        .buttonStyle(.plain)
        .frame(minWidth: 44, minHeight: 44)
        .contentShape(Rectangle())
        .accessibilityLabel("Clear \(title)")
        .accessibilityIdentifier(identifier + ".clear")
    }
}

/// An orange caution glyph beside primary text: orange text alone is 2.3:1.
private struct HubCautionLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            configuration.icon.foregroundStyle(.orange)
            configuration.title.fixedSize(horizontal: false, vertical: true)
        }
    }
}

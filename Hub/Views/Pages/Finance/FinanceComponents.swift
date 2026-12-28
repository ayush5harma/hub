import SwiftUI
import HubCore

/// Rows in one card with hairlines between them, for content that is read rather than opened:
/// statements, assumptions, holdings. (HubRowGroup is for navigable rows with a leading symbol.)
struct FinanceRowCard<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Group(subviews: content) { rows in
                ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                    if index > 0 { Divider().padding(.leading, HubTheme.Space.cardPadding) }
                    row
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: HubTheme.cardShape)
        .clipShape(HubTheme.cardShape)
    }
}

/// The row moved to Views/Design as HubValueRow; the pages keep this name until they move.
typealias FinanceInfoRow = HubValueRow

/// The destination of a tool row that wraps an existing Form screen.
struct FinanceToolPage<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    var body: some View {
        Form { content }.hubReadableList().navigationTitle(title)
    }
}

/// "Not set", "₹68K", "₹2.4 L": a trailing figure for rows, an unknown never shown as zero.
enum FinanceFigure {
    static func compact(_ value: Double?) -> String { value.map(HubFormat.compactRupees) ?? HubMetricValue.notSet }
    static func full(_ value: Double?) -> String { value.map(HubFormat.fullRupees) ?? HubMetricValue.notSet }
}

/// HubDetailPage's range picker, for a page that must lead with a record the range does not apply to: the
/// page passes no ranges and puts this under the record, next to its chart.
struct FinanceRangePicker: View {
    let ranges: [ChartRange]
    @Binding var range: ChartRange
    let identifier: String

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        // Segments cannot wrap, so at accessibility sizes the picker is a menu with the ranges spelled out.
        if dynamicTypeSize.isAccessibilitySize {
            Picker("Range", selection: $range) {
                ForEach(ranges, id: \.self) { Text($0.spokenLabel).tag($0) }
            }
            .pickerStyle(.menu)
            .accessibilityIdentifier(identifier)
        } else {
            Picker("Range", selection: $range) {
                ForEach(ranges, id: \.self) { item in
                    Text(item.label).accessibilityLabel(item.spokenLabel).tag(item)
                }
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier(identifier)
        }
    }
}

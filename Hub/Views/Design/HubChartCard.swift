import SwiftUI
import HubCore

extension EnvironmentValues {
    /// Inside a chart card a chart header's figure is drawn at the tile size.
    @Entry var hubInChartCard = false
}

/// Segmented, as Health's D W M 6M Y. Segments cannot wrap, so at accessibility sizes the picker
/// becomes a menu with the ranges spelled out.
struct HubRangePicker: View {
    let ranges: [ChartRange]
    @Binding var range: ChartRange
    var identifier: String? = nil

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        if dynamicTypeSize.isAccessibilitySize {
            Picker("Range", selection: $range) {
                ForEach(ranges, id: \.self) { Text($0.spokenLabel).tag($0) }
            }
            .pickerStyle(.menu)
            .frame(minHeight: HubTheme.Size.minimumTarget)
            .hubIdentifier(identifier)
        } else {
            Picker("Range", selection: $range) {
                ForEach(ranges, id: \.self) { item in
                    Text(item.label)
                        .accessibilityLabel(item.spokenLabel)
                        .tag(item)
                }
            }
            .pickerStyle(.segmented)
            .hubIdentifier(identifier)
        }
    }
}

/// The one card a chart sits in: the range picker (which changes only this chart), a header, the
/// chart. With `emptyText` the text stands where the chart would, and nothing is drawn.
struct HubChartCard<Header: View, ChartContent: View>: View {
    private let ranges: [ChartRange]
    @Binding private var range: ChartRange
    private let rangeIdentifier: String?
    private let emptyText: String?
    private let isLoading: Bool
    private let identifier: String?
    private let header: Header
    private let chart: ChartContent

    @ScaledMetric(relativeTo: .body) private var loadingHeight = HubTheme.Size.detailChartHeight

    init(ranges: [ChartRange] = [], range: Binding<ChartRange> = .constant(.month), rangeIdentifier: String? = nil,
         emptyText: String? = nil, isLoading: Bool = false, identifier: String? = nil,
         @ViewBuilder header: () -> Header, @ViewBuilder chart: () -> ChartContent) {
        self.ranges = ranges
        _range = range
        self.rangeIdentifier = rangeIdentifier
        self.emptyText = emptyText
        self.isLoading = isLoading
        self.identifier = identifier
        self.header = header()
        self.chart = chart()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if ranges.count > 1 {
                HubRangePicker(ranges: ranges, range: $range, identifier: rangeIdentifier)
            }
            header
            if isLoading {
                ProgressView("Reading")
                    .frame(maxWidth: .infinity, minHeight: loadingHeight)
            } else if let emptyText {
                Text(emptyText)
                    .font(HubType.supporting)
                    .foregroundStyle(HubTheme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, minHeight: HubTheme.Size.minimumTarget, alignment: .leading)
            } else {
                chart
            }
        }
        .environment(\.hubInChartCard, true)
        .hubCardSurface()
        .hubContainerIdentifier(identifier)
    }
}

extension HubChartCard where Header == EmptyView {
    init(ranges: [ChartRange] = [], range: Binding<ChartRange> = .constant(.month), rangeIdentifier: String? = nil,
         emptyText: String? = nil, isLoading: Bool = false, identifier: String? = nil,
         @ViewBuilder chart: () -> ChartContent) {
        self.init(ranges: ranges, range: range, rangeIdentifier: rangeIdentifier, emptyText: emptyText,
                  isLoading: isLoading, identifier: identifier, header: { EmptyView() }, chart: chart)
    }
}

import SwiftUI
import HubCore

/// A row in a HubRowGroup that is not a control: an empty state ("Nothing scheduled", "Not set"),
/// a note or a plain fact, with a symbol, a title and one sentence. Same metrics as HubListRow so
/// the hairlines line up.
struct HealthInfoRow: View {
    let title: String
    var subtitle: String? = nil
    var symbol = "circle.dashed"
    var trailing: String? = nil

    @ScaledMetric(relativeTo: .body) private var symbolWidth = HubTheme.Size.rowSymbol

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: symbol)
                .font(.body.weight(.semibold))
                .foregroundStyle(HubTheme.secondaryText)
                .frame(width: symbolWidth)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body).foregroundStyle(.primary)
                if let subtitle {
                    Text(subtitle).font(HubType.supporting).foregroundStyle(HubTheme.secondaryText)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            if let trailing {
                Text(trailing).font(HubType.supporting).foregroundStyle(HubTheme.secondaryText)
            }
        }
        .padding(.horizontal, HubTheme.Space.cardPadding)
        .padding(.vertical, 12)
        .frame(minHeight: HubTheme.Size.minimumTarget)
        .accessibilityElement(children: .combine)
    }
}

/// The line under every Health page: where the figures come from, so none is mistaken for live data.
struct HealthProvenanceFootnote: View {
    var body: some View {
        Text("From your sprint plan · measurements live in Apple's apps · \(HubCalendar.timeZoneName)")
            .font(HubType.footnote)
            .foregroundStyle(HubTheme.secondaryText)
            .padding(.horizontal, HubTheme.Space.cardPadding)
            .padding(.top, HubTheme.Space.inner)
    }
}

import SwiftUI

/// The one card that says something needs the owner now (below the reserve floor, a card
/// due soon, an overdue checkpoint). A yellow strip with black text and a warning symbol heads it
/// (orange or yellow text on white fails contrast, black on yellow does not), so the
/// alert reads by symbol and words, not by colour. The text is one VoiceOver element; the action
/// and Dismiss are separate buttons. Without `actionTitle`, the text block itself is the button.
struct HubAlertCard: View {
    private let title: String
    private let message: String
    private let heading: String
    private let actionTitle: String?
    private let tap: HubTap?
    private let hint: String?
    private let identifier: String?
    private let onDismiss: (@MainActor () -> Void)?

    init(_ title: String, message: String, heading: String = "Needs attention", actionTitle: String? = nil,
         hint: String? = nil, identifier: String? = nil, tap: HubTap? = nil,
         onDismiss: (@MainActor () -> Void)? = nil) {
        self.title = title
        self.message = message
        self.heading = heading
        self.actionTitle = actionTitle
        self.tap = tap
        self.hint = hint
        self.identifier = identifier
        self.onDismiss = onDismiss
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let tap, actionTitle == nil {
                tap.control { text }
                    .buttonStyle(HubCardPressStyle())
                    .hubHint(hint)
                    .hubIdentifier(identifier)
            } else {
                text.hubIdentifier(identifier)
            }
            if let actionTitle, let tap {
                tap.control { Text(actionTitle).font(HubType.sectionAction) }
                    .buttonStyle(.borderedProminent)
                    .buttonBorderShape(.capsule)
                    .tint(HubTheme.prominentFill)
                    .controlSize(.large)
                    .hubHint(hint)
                    .padding([.horizontal, .bottom], HubTheme.Space.cardPadding)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(uiColor: .secondarySystemGroupedBackground))
        .clipShape(HubTheme.cardShape)
        .overlay(alignment: .topTrailing) {
            if let onDismiss {
                HubDismissButton(subject: title, onDismiss: onDismiss)
                    .foregroundStyle(.black)
            }
        }
    }

    private var text: some View {
        VStack(alignment: .leading, spacing: 0) {
            Label(heading, systemImage: "exclamationmark.triangle.fill")
                .font(HubType.cardStatus.weight(.semibold))
                .foregroundStyle(.black)
                .padding(.horizontal, HubTheme.Space.cardPadding)
                .padding(.trailing, onDismiss == nil ? 0 : HubTheme.Size.minimumTarget)
                .frame(maxWidth: .infinity, minHeight: HubTheme.Size.minimumTarget, alignment: .leading)
                .background(Color.yellow)
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(HubType.cardTitle)
                    .foregroundStyle(.primary)
                Text(message)
                    .font(HubType.supporting)
                    .foregroundStyle(HubTheme.secondaryText)
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(HubTheme.Space.cardPadding)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// Pages that still use it move to HubInsightCard (or a HubHeroCard's add button).
///
/// A missing input offered as a next step (import your own plan, add the
/// loan principal): symbol, title, one sentence, one filled capsule button, and Dismiss.
struct HubSuggestionCard: View {
    private let title: String
    private let message: String
    private let symbol: String
    private let area: HubTheme.Area
    private let actionTitle: String
    private let hint: String?
    private let identifier: String?
    private let tap: HubTap
    private let onDismiss: (@MainActor () -> Void)?

    @ScaledMetric(relativeTo: .title2) private var symbolWidth: CGFloat = 32

    init(_ title: String, message: String, symbol: String, area: HubTheme.Area, actionTitle: String,
         hint: String? = nil, identifier: String? = nil, tap: HubTap, onDismiss: (@MainActor () -> Void)? = nil) {
        self.title = title
        self.message = message
        self.symbol = symbol
        self.area = area
        self.actionTitle = actionTitle
        self.hint = hint
        self.identifier = identifier
        self.tap = tap
        self.onDismiss = onDismiss
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol)
                .font(.title2.weight(.semibold))
                .foregroundStyle(area.tint)
                .frame(width: symbolWidth)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(HubType.cardTitle)
                    Text(message)
                        .font(HubType.supporting)
                        .foregroundStyle(HubTheme.secondaryText)
                }
                .fixedSize(horizontal: false, vertical: true)
                .padding(.trailing, onDismiss == nil ? 0 : HubTheme.Size.minimumTarget - HubTheme.Space.cardPadding)
                .accessibilityElement(children: .combine)
                tap.control { Text(actionTitle).font(HubType.sectionAction) }
                    .buttonStyle(.borderedProminent)
                    .buttonBorderShape(.capsule)
                    .tint(HubTheme.prominentFill)
                    .controlSize(.large)
                    .hubHint(hint)
                    .hubIdentifier(identifier)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .hubCardSurface()
        .overlay(alignment: .topTrailing) {
            if let onDismiss {
                HubDismissButton(subject: title, onDismiss: onDismiss)
                    .foregroundStyle(HubTheme.secondaryText)
            }
        }
    }
}

/// The 44 pt close control shared by alert and suggestion cards.
struct HubDismissButton: View {
    let subject: String
    let onDismiss: @MainActor () -> Void

    var body: some View {
        Button(action: onDismiss) {
            Image(systemName: "xmark")
                .font(HubType.cardStatus.weight(.semibold))
                .frame(width: HubTheme.Size.minimumTarget, height: HubTheme.Size.minimumTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Dismiss")
        .accessibilityHint(subject)
    }
}

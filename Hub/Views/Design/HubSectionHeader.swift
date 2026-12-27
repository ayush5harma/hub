import SwiftUI

/// A section title between card groups ("Pinned", "Highlights") with an optional trailing action
/// ("Edit", "Show All") in the accent colour. The title carries the header trait so VoiceOver's
/// headings rotor can jump between sections. When title and action do not fit on one line (long
/// titles, accessibility text sizes) the action moves under the title instead of truncating
/// (HubHeaderLayout).
struct HubSectionHeader: View {
    private let title: String
    private let actionTitle: String?
    private let actionHint: String?
    private let actionIdentifier: String?
    private let tap: HubTap?

    init(_ title: String, action actionTitle: String? = nil, hint actionHint: String? = nil,
         identifier actionIdentifier: String? = nil, tap: HubTap? = nil) {
        self.title = title
        self.actionTitle = actionTitle
        self.actionHint = actionHint
        self.actionIdentifier = actionIdentifier
        self.tap = tap
    }

    /// The one wording of the header's action. Pass nil when nothing more is behind it.
    static let showAllTitle = "Show all"

    init(_ title: String, showAll: HubTap?, identifier: String? = nil) {
        self.init(title, action: Self.showAllTitle, hint: "Opens everything in \(title)", identifier: identifier, tap: showAll)
    }

    var body: some View {
        HubHeaderLayout(spacing: 12) {
            heading
            if actionTitle != nil, tap != nil {
                action
            } else {
                Color.clear.frame(width: 0, height: 0)
            }
        }
        .padding(.horizontal, HubTheme.Space.cardPadding)
    }

    private var heading: some View {
        Text(title)
            .font(HubType.sectionHeader)
            .foregroundStyle(.primary)
            .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder private var action: some View {
        if let actionTitle, let tap {
            tap.control {
                Text(actionTitle)
                    .font(HubType.sectionAction)
                    .foregroundStyle(HubTheme.actionText)
                    .frame(minHeight: HubTheme.Size.minimumTarget)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .hubHint(actionHint)
            .hubIdentifier(actionIdentifier)
        }
    }
}

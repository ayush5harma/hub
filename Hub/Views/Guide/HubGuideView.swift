import SwiftUI
import HubCore

/// "How to use Hub": one row per chapter, then What's new. Reached from Search, Settings > Help,
/// search and What's new's own button.
struct HubGuideView: View {
    var body: some View {
        HubGuidePage(HubGuide.title, area: nil) {
            Text("Hub keeps your house, money and health plan on this \(HubDevice.phone). Each part below explains one area in a few short steps. The speech bubbles at the top of Today and each area open Ask Hub, and every page ends with About, which starts with how to use that page.")
                .font(.body)
                .fixedSize(horizontal: false, vertical: true)
                .hubCardSurface()
                .padding(.top, HubTheme.Space.inner)
            HubPageSection("Parts of the Guide") {
                HubRowGroup {
                    ForEach(HubGuideChapter.allCases) { chapter in
                        HubListRow(chapter.title, subtitle: chapter.subtitle, symbol: chapter.symbol, area: chapter.area,
                                   hint: "Opens this part of the guide", identifier: "guide.chapter.\(chapter.rawValue)",
                                   tap: .value(HubRoute.guideChapter(chapter)))
                    }
                }
            }
            HubPageSection("What's New") {
                HubRowGroup {
                    HubListRow("What's new in \(HubWhatsNew.shown)", subtitle: "The main changes in this version",
                               symbol: "sparkles", hint: "Opens the list of changes", identifier: "guide.whatsNew",
                               tap: .value(HubRoute.whatsNew))
                }
            }
        }
        .accessibilityIdentifier("hub.guide")
    }
}

/// One chapter: a section per topic, each with a link to the page it describes. A search result
/// opens the chapter scrolled to its topic.
struct HubGuideChapterView: View {
    let chapter: HubGuideChapter
    let topic: String?

    var body: some View {
        ScrollViewReader { proxy in
            HubGuidePage(chapter.title, area: chapter.area) {
                // The tour and the Guide share their words; each chapter offers its part first.
                if let part = HubTourPart(chapter: chapter), HubTourPart.applies(to: PlanStore.shared.policy), !part.steps.isEmpty {
                    HubRowGroup {
                        HubListRow("Take the tour", subtitle: part.subtitle, symbol: "play.circle.fill", area: chapter.area,
                                   hint: "Walks through these pages on your own plan", identifier: "guide.tour.\(part.rawValue)",
                                   tap: .action { HubTour.shared.start([part]) })
                    }
                    .padding(.top, HubTheme.Space.inner)
                }
                ForEach(chapter.topics) { topic in
                    HubGuideTopicSection(topic: topic).id(topic.id)
                }
            }
            .task {
                guard let topic else { return }
                // After the push settles, so the large title has collapsed before the scroll.
                try? await Task.sleep(for: .milliseconds(350))
                proxy.scrollTo(topic, anchor: .top)
            }
        }
        .accessibilityIdentifier("guide.page.\(chapter.rawValue)")
    }
}

private struct HubGuideTopicSection: View {
    let topic: HubGuideTopic

    var body: some View {
        HubPageSection(topic.title) {
            HubRowGroup {
                VStack(alignment: .leading, spacing: HubTheme.Space.inner) {
                    ForEach(topic.lines, id: \.self) { line in
                        Text(line).font(.body)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(HubTheme.Space.cardPadding)
                if let route = topic.opens {
                    HubListRow("Open \(route.pageTitle)", symbol: topic.symbol, area: topic.chapter.area,
                               hint: "Leaves the guide for that page", identifier: "guide.open.\(topic.id)",
                               tap: .value(route))
                }
            }
        }
    }
}

/// The Guide's scrolling page: grouped background, large title, and the area's wash for the
/// Home, Finance and Health chapters as their own pages have.
private struct HubGuidePage<Content: View>: View {
    private let title: String
    private let area: HubTheme.Area?
    private let content: Content
    @Environment(\.horizontalSizeClass) private var sizeClass
    private var titleInColumn: Bool { HubIPad.isWide(sizeClass) }

    init(_ title: String, area: HubTheme.Area?, @ViewBuilder content: () -> Content) {
        self.title = title
        self.area = area
        self.content = content()
    }

    var body: some View {
        ScrollView {
            // Read down one column at every width: a wider line of prose is harder to follow.
            HubPageColumn {
                if titleInColumn { HubColumnTitle(title) }
                content
            }
                .background(alignment: .top) {
                    if let area {
                        area.wash
                            .frame(height: 480)
                            .padding(.horizontal, -HubTheme.Space.margin)
                            .offset(y: -240)
                            .accessibilityHidden(true)
                    }
                }
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .hubColumnTitle(title, inColumn: titleInColumn, otherwise: .large)
    }
}

/// The What's new items, shared by the one-time sheet and the Guide's page.
private struct HubWhatsNewList: View {
    @ScaledMetric(relativeTo: .title2) private var symbolWidth: CGFloat = 40

    var body: some View {
        VStack(alignment: .leading, spacing: HubTheme.Space.section - HubTheme.Space.cardGap) {
            ForEach(HubWhatsNew.items) { item in
                HStack(alignment: .top, spacing: 16) {
                    Image(systemName: item.symbol)
                        .font(.title2)
                        .foregroundStyle(.tint)
                        .frame(width: symbolWidth)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.title).font(.headline)
                        Text(item.detail)
                            .font(.subheadline)
                            .foregroundStyle(HubTheme.secondaryText)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }
}

/// What's new as a page in the Guide (and Settings > Help).
struct HubWhatsNewPage: View {
    var body: some View {
        HubGuidePage("What's new in \(HubWhatsNew.shown)", area: nil) {
            HubWhatsNewList()
                .hubCardSurface()
                .padding(.top, HubTheme.Space.inner)
            HubRowGroup {
                HubListRow(HubGuide.title, subtitle: "Every part of Hub, step by step", symbol: "questionmark.circle.fill",
                           hint: "Opens the guide", identifier: "whatsNew.page.guide", tap: .value(HubRoute.guide))
            }
            .padding(.top, HubTheme.Space.inner)
        }
        .accessibilityIdentifier("hub.whatsNew.page")
    }
}

/// Shown once after an update that moves HubWhatsNew.version (RootView), like the system apps' welcome sheets: title,
/// the changes, Continue, and a way into the Guide.
struct HubWhatsNewSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: HubTheme.Space.section) {
                Text("What's New in Hub \(HubWhatsNew.shown)")
                    .font(.largeTitle.bold())
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                    // On the title, not the sheet: an identifier on the container would replace
                    // the buttons' own in the safe-area inset (measured: whatsNew.continue went missing).
                    .accessibilityIdentifier("whatsNew.sheet")
                    .padding(.top, HubTheme.Space.section)
                HubWhatsNewList()
            }
            .frame(maxWidth: HubTheme.readableWidth, alignment: .leading)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, HubTheme.Space.margin + 8)
            .padding(.bottom, HubTheme.Space.section)
        }
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 4) {
                if HubOnboarding.offersTour {
                    // For 3.2 this sheet is the tour's welcome card: one sheet, never two on a launch.
                    Button { HubTour.shared.start() } label: {
                        Text("Take the Tour").font(.headline).frame(maxWidth: .infinity, minHeight: 34)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .accessibilityHint("Walks through Hub on your own plan, without changing it")
                    .accessibilityIdentifier("whatsNew.takeTour")
                    closeButton("Not Now").buttonStyle(.bordered)
                } else {
                    closeButton("Continue").buttonStyle(.borderedProminent)
                }
                Button { HubRouter.shared.openGuide() } label: {
                    Text("Open the Guide").frame(maxWidth: .infinity, minHeight: HubTheme.Size.minimumTarget)
                }
                .buttonStyle(.borderless)
                .accessibilityHint("Closes this and opens How to use Hub")
                .accessibilityIdentifier("whatsNew.openGuide")
            }
            .frame(maxWidth: HubTheme.readableWidth)
            .padding(.horizontal, HubTheme.Space.margin + 8)
            .padding(.top, 8)
            .background(.bar)
        }
    }

    private func closeButton(_ title: String) -> some View {
        Button { dismiss() } label: {
            Text(title).font(.headline).frame(maxWidth: .infinity, minHeight: 34)
        }
        .controlSize(.large)
        .accessibilityIdentifier("whatsNew.continue")
    }
}


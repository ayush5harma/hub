import SwiftUI
import HubCore

/// One block of the day: a routine from the week plan, as Calendar shows it. Read only: since 3.1
/// Hub records no check-offs (owner, 26 Nov 2026); the Watch and Fitness record what was done.
struct HealthDayBlock: Identifiable, Equatable {
    let id: String
    let title: String
    /// "7:30 am · 30 min · Movement"
    let caption: String
    let detail: String
    /// A routine the plan says to confirm with a clinician; flagged by words, not colour.
    let clinical: Bool
}

/// One part of the day: a title, the symbol of that part of the day, and its blocks.
struct HealthDayBlockSlot: Identifiable, Equatable {
    let id: String
    let title: String
    let symbol: String
    let blocks: [HealthDayBlock]
}

extension HealthOverview {
    /// The slots as day cards. `includeDetail` adds each routine's own note line (Today page).
    func blockSlots(_ slots: [Slot], includeDetail: Bool) -> [HealthDayBlockSlot] {
        slots.map { slot in
            HealthDayBlockSlot(id: slot.id, title: slot.title, symbol: slot.symbol, blocks: slot.habits.map { habit in
                let length = habit.durationMinutes.map { HubFormat.duration(minutes: $0) } ?? ""
                // "Morning" under a Morning card says nothing twice.
                let category = habit.category == slot.title ? "" : habit.category
                return HealthDayBlock(id: habit.id, title: habit.title,
                                      caption: [HubFormat.time(habit.time), length, category].filter { !$0.isEmpty }.joined(separator: " · "),
                                      detail: includeDetail ? habit.detail : "",
                                      clinical: habit.requiresClinicalConfirmation)
            })
        }
    }
}

/// The day's blocks, one card per part of the day, with the empty and preview states. Shared by
/// the area page and the Today page.
struct HealthDayBlocks: View {
    let overview: HealthOverview
    let slots: [HealthOverview.Slot]
    var includeDetail = false

    var body: some View {
        if overview.habits.isEmpty {
            HubRowGroup {
                HealthInfoRow(title: "Nothing scheduled",
                              subtitle: overview.workspace.habits.isEmpty ? "Add blocks under Health, Edit sprint." : "No block is planned for this day.",
                              symbol: "moon.zzz.fill")
            }
        } else {
            ForEach(overview.blockSlots(slots, includeDetail: includeDetail)) { slot in
                HealthDayBlockCard(slot: slot)
            }
            if overview.isBeforeStart {
                Text("This is Day 1's plan. The sprint starts then.")
                    .font(HubType.footnote)
                    .foregroundStyle(HubTheme.secondaryText)
                    .padding(.horizontal, HubTheme.Space.cardPadding)
            }
        }
    }
}

private struct HealthDayBlockCard: View {
    let slot: HealthDayBlockSlot
    private let area = HubTheme.Area.health

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HubCardHeader(title: slot.title, area: area, symbol: slot.symbol,
                          status: HubFormat.count(slot.blocks.count, "block"), showsChevron: false)
                .padding(.horizontal, HubTheme.Space.cardPadding)
                .padding(.top, HubTheme.Space.cardPadding)
                .padding(.bottom, 4)
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isHeader)
            ForEach(slot.blocks) { block in
                HealthDayBlockRow(block: block)
            }
            Spacer(minLength: 0).frame(height: 4)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: HubTheme.cardShape)
    }
}

private struct HealthDayBlockRow: View {
    let block: HealthDayBlock
    @ScaledMetric(relativeTo: .body) private var symbolWidth = HubTheme.Size.rowSymbol

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "calendar")
                .font(.body.weight(.semibold))
                .foregroundStyle(HubTheme.Area.health.tint)
                .frame(width: symbolWidth)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(block.title).font(.body).foregroundStyle(.primary)
                if !block.caption.isEmpty {
                    Text(block.caption).font(HubType.supporting).foregroundStyle(HubTheme.secondaryText)
                }
                if !block.detail.isEmpty {
                    Text(block.detail).font(HubType.footnote).foregroundStyle(HubTheme.secondaryText)
                }
                if block.clinical {
                    Label("Confirm with your clinician", systemImage: "stethoscope")
                        .font(HubType.footnote.weight(.semibold))
                        .foregroundStyle(.primary)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, HubTheme.Space.cardPadding)
        .padding(.vertical, 10)
        .frame(minHeight: HubTheme.Size.minimumTarget)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text([block.title, block.caption, block.detail, block.clinical ? "Confirm with your clinician" : ""]
            .filter { !$0.isEmpty }.joined(separator: ", ")))
        .accessibilityIdentifier("health.block.\(block.id)")
    }
}

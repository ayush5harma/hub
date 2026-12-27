import SwiftUI
import HubCore

extension HubAreas {
    /// The saved choice. Views that must redraw when it changes read `@AppStorage(HubAreas.defaultsKey)`.
    static var current: HubAreas { HubAreas(stored: UserDefaults.standard.string(forKey: defaultsKey) ?? "") }
}

extension HubArea {
    var tint: HubTheme.Area {
        switch self {
        case .home: .home
        case .health: .health
        default: .finance
        }
    }

    var detail: String {
        switch self {
        case .home: "A house: its status, papers, payments and move-in shopping"
        case .money: "Balances, the money plan and what falls due"
        case .health: "A sprint with a week plan and checkpoints"
        case .homeLoan: "EMI, payoff and prepayment"
        case .cards: "Statements, due dates and rewards"
        case .investments: "Holdings and when each can be used"
        case .tax: "This year's tax and advance tax"
        case .heldMoney: "Money you keep for someone else"
        case .jobSwitch: "Offers, leads and what a change pays"
        }
    }
}

/// Settings > Areas: which parts of Hub are shown. Switching one off hides it and deletes nothing.
struct HubAreaSettings: View {
    @AppStorage(HubAreas.defaultsKey) private var stored = ""
    @Environment(PlanStore.self) private var store

    var body: some View {
        let areas = HubAreas(stored: stored)
        Form {
            Section {
                ForEach(HubArea.tabs) { toggle($0) }
            } footer: {
                Text("A part you switch off leaves the tabs, Today, Search and the widget. Nothing in it is deleted.")
            }
            if areas.shows(.money) {
                Section("In Finance") {
                    ForEach(HubArea.moneyParts) { toggle($0) }
                }
            }
        }
        .navigationTitle("Areas")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: stored) { _, _ in store.publishWidget() }
    }

    private func toggle(_ area: HubArea) -> some View {
        HubAreaToggle(area: area, stored: $stored).accessibilityIdentifier("areas.\(area.rawValue)")
    }
}

/// One area's switch, for Settings and the first run. No icon: at the largest text size the words
/// wrapped around it and split ("Bal-ances", 27 Dec 2026).
struct HubAreaToggle: View {
    let area: HubArea
    @Binding var stored: String

    var body: some View {
        let areas = HubAreas(stored: stored)
        Toggle(isOn: Binding(get: { !areas.hidden.contains(area) }, set: { shown in
            var next = areas
            next.set(area, shown: shown)
            stored = next.stored
        })) {
            VStack(alignment: .leading, spacing: 2) {
                Text(area.title)
                Text(area.detail).font(.subheadline).foregroundStyle(HubTheme.secondaryText)
            }
        }
        // The last tab cannot be switched off: there would be nothing to open.
        .disabled(!areas.hidden.contains(area) && !areas.canHide(area))
    }
}

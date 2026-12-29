import SwiftUI
import HubCore

/// Add or change one cover. Every field may be left empty; the page then says it is not known.
struct CoverSheet: View {
    @Environment(PlanStore.self) private var store
    @State private var draft: InsuranceCover
    /// Said under the date after a change of status has cleared it.
    @State private var clearedDate: String?
    private let kinds: [CoverKind]

    init(cover: InsuranceCover, kinds: [CoverKind]) {
        _draft = State(initialValue: cover)
        self.kinds = kinds
    }

    var body: some View {
        let exists = store.insurance.cover(draft.id) != nil
        HomeSetupSheet(title: exists ? "Cover" : "Add Cover", id: "insurance.cover",
                       save: { try store.editInsurance { $0.save(draft) } }) {
            Section {
                if kinds.count > 1 {
                    Picker("Kind", selection: $draft.kind) {
                        ForEach(kinds, id: \.self) { Text($0.title).tag($0) }
                    }
                    .accessibilityIdentifier("insurance.cover.kind")
                }
                HubTextField(title: "Whose", text: $draft.holder, identifier: "insurance.cover.holder")
                Picker("Status", selection: Binding(get: { draft.status },
                                                    set: { clearedDate = draft.changeStatus(to: $0) })) {
                    ForEach(CoverStatus.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .accessibilityIdentifier("insurance.cover.status")
                HubDateField(draft.status == .active ? "Renews on" : "Buy by", iso: $draft.dueDate,
                             identifier: "insurance.cover.due")
            } footer: {
                Text([clearedDate, "A cover to buy by a day, or a renewal within 30 days, shows with your to-dos."]
                    .compactMap { $0 }.joined(separator: " "))
            }
            Section {
                HubTextField(title: "Insurer", text: $draft.insurer, identifier: "insurance.cover.insurer")
                HubTextField(title: "Plan", text: $draft.planName, identifier: "insurance.cover.plan")
                OptionalAmountField(title: "Cover", value: $draft.coverAmount, identifier: "insurance.cover.amount")
                OptionalAmountField(title: "Premium a year", value: $draft.yearlyPremium,
                                    identifier: "insurance.cover.premium")
                HubTextField(title: "Note", text: $draft.policyNote, axis: .vertical, identifier: "insurance.cover.note")
            } footer: {
                Text("Leave out policy numbers and nominee details: Hub has no use for them.")
            }
            if draft.kind == .term {
                Section {
                    Picker("Lien", selection: $draft.assignmentStatus) {
                        Text("No lien").tag(AssignmentStatus.none)
                        Text("To do").tag(AssignmentStatus.planned)
                        Text("Assigned").tag(AssignmentStatus.done)
                    }
                    .accessibilityIdentifier("insurance.cover.lien")
                    if draft.assignmentStatus != .none {
                        HubTextField(title: "Lender", text: $draft.assignedTo, identifier: "insurance.cover.lender")
                    }
                } footer: {
                    Text("A lien assigns the policy to your lender, so a claim pays the loan first.")
                }
                .onChange(of: draft.assignmentStatus) { _, status in
                    // Shown in the field, so nothing is saved that was not seen.
                    draft = draft.namingLender(store.data.homeStatus?.loan?.lender)
                }
            }
            if exists {
                HomeSetupRemoveSection(title: "Delete Cover", message: "Its quotes are deleted with it.",
                                       identifier: "insurance.cover.delete") {
                    try store.editInsurance { $0.removeCover(draft.id) }
                }
            }
        }
    }
}

/// Add or change one quote; which facts it asks for follows the cover's kind.
struct QuoteSheet: View {
    @Environment(PlanStore.self) private var store
    @State private var draft: InsuranceQuote
    private let kind: CoverKind

    init(quote: InsuranceQuote, kind: CoverKind) {
        _draft = State(initialValue: quote)
        self.kind = kind
    }

    var body: some View {
        let exists = store.insurance.quotes.contains { $0.id == draft.id }
        HomeSetupSheet(title: exists ? "Quote" : "Add Quote", id: "insurance.quote",
                       save: { try store.editInsurance { $0.save(draft) } }) {
            Section {
                HubTextField(title: "Insurer", text: $draft.insurer, identifier: "insurance.quote.insurer")
                HubTextField(title: "Plan", text: $draft.planName, identifier: "insurance.quote.plan")
                OptionalAmountField(title: "Cover", value: $draft.coverAmount, identifier: "insurance.quote.amount")
                OptionalAmountField(title: "Premium a year", value: $draft.yearlyPremium,
                                    identifier: "insurance.quote.premium")
            } footer: {
                Text("Leave out whatever the offer does not say. It shows as not known.")
            }
            if kind == .health { healthFacts }
            if kind == .term { termFacts }
            Section {
                HubTextField(title: "Source", text: $draft.source, identifier: "insurance.quote.source")
                HubDateField("Figures as of", iso: $draft.asOf, identifier: "insurance.quote.asOf")
                HubTextField(title: "Note", text: $draft.note, axis: .vertical, identifier: "insurance.quote.note")
            } footer: {
                Text("Where the figures came from, such as a brochure or an advisor, and when.")
            }
            if exists {
                HomeSetupRemoveSection(title: "Delete Quote", message: "This removes the quote from the comparison.",
                                       identifier: "insurance.quote.delete") {
                    try store.editInsurance { $0.removeQuote(draft.id) }
                }
            }
        }
    }

    private var healthFacts: some View {
        Section("From the policy wording") {
            HubTextField(title: "Room rent limit", text: $draft.roomRentLimit, identifier: "insurance.quote.roomRent")
            OptionalAmountField(title: "Co-pay", value: $draft.copayPercent, unit: "%", identifier: "insurance.quote.copay")
            OptionalIntField(title: "Existing illness wait", value: $draft.existingIllnessWaitMonths, unit: "months",
                             identifier: "insurance.quote.wait")
            answer("Restores cover", $draft.restoration, "insurance.quote.restoration")
            HubTextField(title: "No-claim bonus", text: $draft.noClaimBonus, identifier: "insurance.quote.bonus")
            HubTextField(title: "Hospitals nearby", text: $draft.hospitalsNearby, identifier: "insurance.quote.hospitals")
            claimRatio
        }
    }

    private var termFacts: some View {
        Section("From the policy wording") {
            OptionalIntField(title: "Covers until age", value: $draft.coverUntilAge, identifier: "insurance.quote.age")
            claimRatio
            answer("Premium waived on disability", $draft.disabilityWaiver, "insurance.quote.waiver")
            answer("Critical illness rider", $draft.criticalIllnessRider, "insurance.quote.rider")
        }
    }

    @ViewBuilder private var claimRatio: some View {
        OptionalAmountField(title: "Claims settled", value: $draft.claimRatioPercent, unit: "%",
                            identifier: "insurance.quote.ratio")
        HubTextField(title: "Ratio's year", text: $draft.claimRatioYear, identifier: "insurance.quote.ratioYear")
    }

    private func answer(_ title: String, _ value: Binding<PolicyAnswer>, _ identifier: String) -> some View {
        Picker(title, selection: value) {
            ForEach(PolicyAnswer.allCases, id: \.self) { Text($0.title).tag($0) }
        }
        .accessibilityIdentifier(identifier)
    }
}

/// The one advisor call: who, when and what to ask.
struct AdvisorCallSheet: View {
    @Environment(PlanStore.self) private var store
    @State private var draft = AdvisorCall()
    @State private var loaded = false

    var body: some View {
        HomeSetupSheet(title: "Advisor Call", id: "insurance.call",
                       save: { try store.editInsurance { $0.advisorCall = draft } }) {
            Section {
                HubTextField(title: "Who with", text: $draft.who, identifier: "insurance.call.who")
                HubDateField("Day", iso: $draft.date, identifier: "insurance.call.date")
                HealthTimeField(time: $draft.time, identifier: "insurance.call.time")
                HubTextField(title: "Note", text: $draft.note, axis: .vertical, identifier: "insurance.call.note")
                Toggle("Done", isOn: $draft.done).accessibilityIdentifier("insurance.call.isDone")
            } footer: {
                Text("A call with a day shows with your to-dos until it is done.")
            }
            if store.insurance.advisorCall != nil {
                HomeSetupRemoveSection(title: "Remove Call", message: "This removes the call and its to-do.",
                                       identifier: "insurance.call.delete") {
                    try store.editInsurance { $0.advisorCall = nil }
                }
            }
        }
        .onAppear {
            guard !loaded else { return }
            loaded = true
            draft = store.insurance.advisorCall ?? AdvisorCall(date: HealthEngine.dateString(Date()))
        }
    }
}

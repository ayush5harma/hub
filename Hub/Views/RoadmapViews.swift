import SwiftUI
import HubCore

/// What the Money roadmap says today. Every figure is derived from the owner's own dated
/// entries; an unknown amount or balance stays unknown and is never counted as zero.
struct RoadmapOverview {
    let roadmap: FinanceRoadmap
    let today: String
    let months: [RoadmapMonth]
    let trough: RoadmapTrough?
    let next: RoadmapEvent?
    let overdue: [RoadmapEvent]
    let toConfirm: Int
    let reminderCount: Int

    init(roadmap: FinanceRoadmap, today: String = HealthEngine.dateString(Date())) {
        self.roadmap = roadmap
        self.today = today
        months = RoadmapEngine.months(roadmap)
        trough = RoadmapEngine.trough(roadmap)
        next = RoadmapEngine.next(roadmap, today: today)
        overdue = RoadmapEngine.overdue(roadmap, today: today)
        toConfirm = RoadmapEngine.toConfirmCount(roadmap)
        reminderCount = RoadmapEngine.reminders(roadmap, today: today).count
    }

    var currentMonth: RoadmapMonth? { months.first { $0.month == String(today.prefix(7)) } }

    var headline: String {
        guard let next else {
            return overdue.isEmpty ? "Nothing dated ahead on the roadmap" : "Nothing ahead; \(HubFormat.count(overdue.count, "earlier item")) still open"
        }
        let amount = next.amount.map { " " + HubFormat.compactRupees($0) } ?? ""
        return "\(next.title)\(amount) · \(HubFormat.weekdayDate(next.date))"
    }

    var troughValue: String { HubAmount.compact(trough?.balance, unknown: "Unknown") }

    /// Date of the low, then any floor breach, then the unknown-amount caveat: a figure is never
    /// shown without the caveat when an earlier amount is missing.
    var troughDetail: String {
        guard let trough else {
            return roadmap.openingBalance == nil ? "needs an opening balance" : "no month after the opening date"
        }
        var parts = ["lowest point · \(HubFormat.shortDate(trough.date))"]
        if trough.isBelowFloor, let floor = roadmap.reserveFloor { parts.append("below the \(HubFormat.compactRupees(floor)) floor") }
        if trough.unknownAmountCount > 0 { parts.append("\(HubFormat.count(trough.unknownAmountCount, "amount")) unknown") }
        return parts.joined(separator: " · ")
    }

    var monthNetValue: String { currentMonth.map { signed($0.net) } ?? "None" }

    var monthNetDetail: String? {
        guard let month = currentMonth else { return "nothing dated this month" }
        let unknown = month.unknownAmountCount > 0 ? " · \(HubFormat.count(month.unknownAmountCount, "amount")) unknown" : ""
        return "in \(HubFormat.compactRupees(month.inflow)), out \(HubFormat.compactRupees(month.outflow))" + unknown
    }

    var provenance: [String] {
        guard let balance = roadmap.openingBalance else { return ["No opening balance recorded", "balances are unknown"] }
        let source = balance.source.isEmpty ? "Opening balance" : balance.source
        return ["\(source) · \(HubFormat.date(balance.asOf))", "a plan from your entries, not a live balance",
                "items dated on or before that day count as already in it"]
    }

    private func signed(_ value: Double) -> String {
        (value > 0 ? "+" : "") + HubFormat.compactRupees(value)
    }
}

/// The money roadmap as the Tools list and deep links open it: the redesigned page.
struct RoadmapView: View {
    var body: some View { MoneyRoadmapPage() }
}

/// Preview, then Apply: the same contract as the Health reminders, for roadmap events only. The
/// two actions sit in a bottom bar so they stay in reach while the preview scrolls.
struct RoadmapRemindersSheet: View {
    @Environment(PlanStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var service = HubScheduleService.shared
    @State private var preview: HubSchedulePreview?
    @State private var busy = false
    @State private var feedback: String?
    @State private var error: String?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text("Hub adds a reminder for each roadmap item that asks for one, due at its date and time with an alert. Only reminders Hub created for the roadmap are ever changed. Completed reminders are kept.")
                        .font(.subheadline)
                }
                if let preview {
                    Section("Preview · \(preview.destination)") {
                        Text("\(preview.writableCount) proposed changes · \(preview.rows.count) items reviewed").font(.headline)
                        ForEach(preview.rows) { item in
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(alignment: .firstTextBaseline) {
                                    Text(item.title)
                                    Spacer()
                                    Text(item.action).font(.footnote.weight(.semibold)).foregroundStyle(HubTheme.secondaryText)
                                }
                                Text(item.detail).font(.footnote).foregroundStyle(HubTheme.secondaryText)
                                if item.action == "Removed" {
                                    Button("Add it again") {
                                        run {
                                            let id = String(item.id.dropFirst("roadmap-".count))
                                            try await service.addAgain(LinkedKey(.reminders, .roadmap, id), store: store)
                                            self.preview = try await service.previewRoadmapReminders(store: store)
                                        }
                                    }
                                    .buttonStyle(.bordered)
                                }
                            }
                            .accessibilityElement(children: .contain)
                        }
                        Text("A private local backup is saved before records are changed.").font(.footnote).foregroundStyle(HubTheme.secondaryText)
                    }
                }
                if busy { Section { ProgressView("Working…") } }
                if let error { Section("Could not complete") { Text(error).textSelection(.enabled) } }
                if let feedback { Section("Result") { Text(feedback).textSelection(.enabled) } }
            }
            .navigationTitle("Roadmap alerts")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } } }
            .safeAreaBar(edge: .bottom) { actions }
            .disabled(busy)
        }
    }

    /// One prominent action at a time: preview first, then apply what the preview showed.
    private var actions: some View {
        HStack(spacing: 12) {
            if let preview {
                Button("Preview again", systemImage: "arrow.clockwise") { loadPreview() }
                    .buttonStyle(.glass)
                    .accessibilityIdentifier("roadmap.preview")
                Button("Apply changes", systemImage: "checkmark.circle") {
                    run { feedback = try await service.syncRoadmapReminders(store: store, expectedPreviewID: preview.id); self.preview = nil }
                }
                .buttonStyle(.glassProminent)
                .disabled(preview.writableCount == 0)
                .accessibilityIdentifier("roadmap.apply")
            } else {
                Button("Allow access & preview", systemImage: "eye") { loadPreview() }
                    .buttonStyle(.glassProminent)
                    .accessibilityIdentifier("roadmap.preview")
            }
        }
        .controlSize(.large)
        .padding(.horizontal, HubTheme.Space.margin)
        .padding(.vertical, 8)
    }

    private func loadPreview() {
        run { try await service.loadReminderDestinations(store: store); preview = try await service.previewRoadmapReminders(store: store) }
    }

    private func run(_ action: @escaping @MainActor () async throws -> Void) {
        guard !busy else { return }
        busy = true; error = nil; feedback = nil
        Task { @MainActor in
            defer { busy = false }
            do { try await action() } catch { self.error = error.localizedDescription }
        }
    }
}

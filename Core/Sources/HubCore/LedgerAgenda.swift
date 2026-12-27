import Foundation

/// What the app tells assistants is coming up: the dated, still-open things Summary's Up Next draws on (the
/// money roadmap, card dues, the house's dates, to-dos and health checkpoints) plus the next steps of job leads.
public enum LedgerAgenda {
    public static let days = 60

    /// `plan.tasks` should carry what a linked reminder says, and `cards` the day bills are settled through,
    /// as Summary passes them.
    public static func items(plan: PlanData, cards: CardsWorkspace, today: String, includeAmounts: Bool) -> [LedgerAgendaItem] {
        guard let start = HealthEngine.date(today),
              let last = HealthEngine.calendar.date(byAdding: .day, value: days, to: start) else { return [] }
        let end = HealthEngine.dateString(last)
        var items: [LedgerAgendaItem] = []
        func add(_ date: String, _ time: String?, _ area: String, _ item: String, _ status: String, _ amount: Double? = nil) {
            guard date >= today, date <= end, HeldDay.number(date) != nil else { return }
            let detail = includeAmounts ? amount.map { "Rs " + $0.formatted(.number.locale(Locale(identifier: "en_IN")).precision(.fractionLength(0))) } : nil
            items.append(LedgerAgendaItem(date: date, time: time ?? "", area: area, item: item, status: status, detail: detail ?? ""))
        }
        for event in plan.financeWorkspace?.roadmap?.events ?? [] where event.status.isOpen {
            add(event.date, event.time, "Finance", event.title, event.status == .toConfirm ? "to confirm" : "planned", event.amount)
        }
        for due in CardSchedule.upcoming(cards, today: today) where due.kind == .due {
            add(due.date, nil, "Finance", "\(due.nickname) due", due.estimated ? "estimated" : "due", due.amountINR)
        }
        if let status = plan.homeStatus {
            for item in HomeStatusSummary(status: status, payments: plan.payments, today: today).upcoming(within: days) {
                add(item.date, nil, "Home", item.title, "open", item.amount)
            }
        }
        for task in plan.tasks where task.isOpen {
            add(task.dueDate, nil, "Home", task.title, "open")
        }
        if let health = plan.healthWorkspace {
            for milestone in health.milestones where !milestone.completed {
                if let date = HealthEngine.scheduledDate(for: milestone, in: health) {
                    add(date, milestone.time, "Health", milestone.title, "open")
                }
            }
        }
        for lead in plan.financeWorkspace?.jobSwitch?.leads ?? [] where lead.status != .rejected && lead.status != .skipped {
            if let date = lead.nextDate {
                add(date, nil, "Job search", "\(lead.company), \(lead.role)", lead.status.rawValue)
            }
        }
        return items.sorted { ($0.date, $0.time, $0.area, $0.item) < ($1.date, $1.time, $1.area, $1.item) }
    }
}

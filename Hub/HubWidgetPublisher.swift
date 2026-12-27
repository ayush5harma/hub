import Foundation
import WidgetKit
import HubCore

extension PlanStore {
    /// The card-due line for the shared snapshot: the card's nickname and the date only. No amount,
    /// last 4, limit or transaction goes into the widget's shared keychain item; an estimated date says so.
    nonisolated static func cardDueEvent(_ item: CardScheduleItem) -> HubSnapshot.NextEvent {
        HubSnapshot.NextEvent(title: String(item.nickname.prefix(100)), date: item.date, amount: nil, direction: "outflow",
                              estimated: item.estimated ? true : nil)
    }

    func publishWidget() {
        // The sample stays off the Home Screen, and a plan that could not be read is not summarised.
        guard recovery == nil, !isSample else { return }
        let snapshot = widgetSnapshot(areas: HubAreas.current, cards: CardsStore.shared.workspace)
        do {
            try HubSnapshotStore.write(snapshot)
            WidgetCenter.shared.reloadTimelines(ofKind: "HubDashboard")
            widgetMessage = nil
        } catch {
            widgetMessage = "Widget could not refresh: \(error.localizedDescription)"
        }
    }

    /// The summary the widget shows. A switched-off area says so and carries nothing of its own.
    func widgetSnapshot(areas: HubAreas, cards: CardsWorkspace) -> HubSnapshot {
        let finance = financeWorkspace
        let sanction = data.homeStatus?.loan
        let payoff = LoanPlan(loan: sanction, finance: finance, today: HealthEngine.dateString(Date()))
        let health = healthWorkspace
        let off = HubSnapshot.Section(headline: "Switched off", detail: "Turn it on in Settings, under Areas.", evidence: "Not shown")
        let day = HealthEngine.dayNumber(in: health, on: Date())
        let dayTitle: String
        if let day, day > health.durationDays { dayTitle = "Cycle complete" }
        else if let day, day > 0 { dayTitle = "Day \(day) of \(health.durationDays)" }
        else { dayTitle = health.startDate.isEmpty ? "Set up your sprint" : "Starts \(HubFormat.weekdayDate(health.startDate))" }
        // Since 3.1 Hub records no check-offs: the line names the day's blocks, not a tally.
        let todayHabits = HealthEngine.habits(in: health, on: Date())
        var livePlan = data
        livePlan.tasks = linkedTasks.map(\.task)
        let nextTask = DecisionEngine.nextTask(plan: livePlan)
        let nextEvent = finance.roadmap.flatMap { RoadmapEngine.next($0, today: HealthEngine.dateString(Date())) }
            .map { HubSnapshot.NextEvent(title: String($0.title.prefix(100)), date: $0.date, amount: $0.amount, direction: $0.direction.rawValue) }
        let cardDue = areas.shows(.cards) ? CardSchedule.upcoming(cards.settled(through: finance.cardsSettledThrough), today: HealthEngine.dateString(Date()))
            .first { $0.kind == .due }.map(Self.cardDueEvent) : nil
        let nothingOfTheHouse = data.homeStatus == nil && activeTaskCount == 0
        let home = HubSnapshot.Section(
            headline: data.propertyName,
            detail: nothingOfTheHouse ? "No house details yet" : nextTask?.title ?? "Review your purchase plan",
            progress: activeTaskCount == 0 ? nil : Double(completedCount) / Double(activeTaskCount),
            progressLabel: nothingOfTheHouse ? nil : "\(completedCount) of \(activeTaskCount) tasks",
            metrics: [], sourceDate: nothingOfTheHouse || data.asOf.isEmpty ? nil : data.asOf,
            evidence: nothingOfTheHouse ? "Nothing added" : requiredOpenCount > 0 ? "Checks pending" : "Review supporting evidence")
        let showsLoan = areas.shows(.homeLoan)
        // With no money details saved, `finance` is an empty stand-in dated today, which is not a fact.
        let noMoney = data.financeWorkspace == nil
        let money = HubSnapshot.Section(
            headline: showsLoan ? sanction.map { $0.statedEMI.map { Self.rupees($0) + " EMI" } ?? "EMI not set" } ?? "No home loan yet" : "Finance",
            detail: noMoney ? "No money details yet" : showsLoan ? sanction.map { "First EMI \(HubFormat.date($0.firstEMIDate))" } ?? "First EMI date not confirmed" : "Your money plan",
            metrics: showsLoan ? [("Paid off by", payoff.onPlan), ("EMI only", payoff.emiOnly)].compactMap { label, result in
                result?.closeMonth.map { .init(label: label, value: HubFormat.monthYear($0)) }
            } : [],
            sourceDate: noMoney || finance.asOf.isEmpty ? nil : finance.asOf, evidence: noMoney ? "Nothing added" : "Loan record and money roadmap",
            nextEvent: nextEvent, cardDue: cardDue)
        let sprint = HubSnapshot.Section(
            headline: dayTitle, detail: todayHabits.isEmpty ? "No blocks planned today" : HubFormat.count(todayHabits.count, "block") + " planned today",
            progress: day.map { Double(min(health.durationDays, max(0, $0 - 1))) / Double(max(1, health.durationDays)) },
            progressLabel: "Sprint progress",
            // An end day of a sprint that has not started is not a fact.
            metrics: health.startDate.isEmpty ? [] : [.init(label: "Day \(health.durationDays)", value: HealthEngine.endDate(in: health).map(HubFormat.date) ?? "Not set")],
            sourceDate: health.sourceDate.isEmpty ? nil : health.sourceDate,
            evidence: "Your sprint plan")
        return HubSnapshot(home: areas.shows(.home) ? home : off, finance: areas.shows(.money) ? money : off,
                           health: areas.shows(.health) ? sprint : off)
    }
}

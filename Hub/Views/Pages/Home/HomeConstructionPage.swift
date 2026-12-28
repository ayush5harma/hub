import SwiftUI
import HubCore

/// Construction & payments: paid against the contract, the five stages with
/// their conditions and an editable status, the payments (opening the existing
/// payment editor), the last progress report, and a caution while the agreement lacks a party's
/// signature. Payments can be added before there is an agreement.
struct HomeConstructionPage: View {
    @Environment(PlanStore.self) private var store
    @State private var editingPayment: PaymentMilestone?
    /// The "counts against the agreement" switch of the payment form that is open.
    @State private var counted = true
    @State private var addingPayment: PaymentMilestone?
    @State private var editingAgreement = false
    @State private var editingStage: HomeStageEdit?
    @State private var selection: Date?

    var body: some View {
        let model = HomeAreaModel(store: store)
        // A wide iPad: the site and its stages on the left; payments, the agreement and About on
        // the right.
        HubCategoryPage(HomeCategory.construction.pageTitle, area: .home) {
            if let construction = model.status?.construction {
                if !construction.signedByAllParties {
                    HomeCautionCard(title: "Agreement not signed by every party",
                                    message: "Keep payments to the stages and get the signed original before the bank asks for it.")
                        .padding(.top, HubTheme.Space.inner)
                        .accessibilityIdentifier("home.construction.unsigned")
                }
                chartCard(construction, model: model)
                    .padding(.top, construction.signedByAllParties ? HubTheme.Space.inner : 0)
                if let progress = construction.lastProgress, !progress.isEmpty {
                    HubPageSection("Latest progress") {
                        VStack(alignment: .leading, spacing: HubTheme.Space.inner) {
                            HubCardHeader(title: "Site", area: .home, symbol: "hammer.fill",
                                          status: construction.lastProgressDate.map { "Reported \(HubFormat.shortDate($0))" } ?? "Reported",
                                          showsChevron: false)
                            Text(progress)
                                .font(HubType.highlight)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .hubCardSurface()
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("home.construction.progress")
                    }
                }
                stages(construction)
            } else {
                HubHeroCard("Construction", value: HubMetricValue(value: nil),
                            verdict: "Say who builds, what it costs and the stages you pay by.",
                            addTitle: "Add agreement", add: .action { editingAgreement = true })
                    .addButtonIdentifier("construction.setup")
                    .padding(.top, HubTheme.Space.inner)
            }
        } secondary: {
            payments(model)
            if let construction = model.status?.construction {
                HubPageSection("Agreement", action: "Edit", hint: "Edits the builder, the dates and the price",
                               identifier: "home.construction.edit", tap: .action { editingAgreement = true }) {
                    HubRowGroup {
                        HomeInfoRow(label: "Builder", value: construction.builder)
                        HomeInfoRow(label: "Signed", value: HomeText.date(construction.agreementDate),
                                    detail: construction.signedByAllParties ? "By every party" : "Not by every party")
                        HomeInfoRow(label: "Contract",
                                    value: construction.statedContract.map(HubFormat.compactRupees) ?? HubMetricValue.notSet,
                                    detail: construction.statedContract.map(HubFormat.fullRupees))
                        HomeInfoRow(label: "Target", value: HomeText.date(construction.targetDate), detail: construction.durationNote)
                    }
                }
                HubAboutSection(howTo: HubPageHelp.lines(for: HubCategory.construction), paragraphs: ["Paid sums the payments linked to this agreement that are marked paid; planned ones are drawn lighter and not added. A stage's status is your own record of the site, not a certificate."],
                                sources: ["Construction agreement of \(HomeText.date(construction.agreementDate))", "Plan as of \(HomeText.date(model.status?.asOf))"])
            }
        }
        .accessibilityIdentifier("home.construction")
        .sheet(item: $editingPayment) { payment in
            NavigationStack {
                PaymentEditor(initial: payment, save: { edited in
                    if let index = store.data.payments.firstIndex(where: { $0.id == edited.id }) {
                        store.data.payments[index] = edited
                        if store.data.homeStatus?.construction != nil {
                            try store.applyHomeSetup {
                                try $0.countingPayment(id: edited.id, againstAgreement: counted, today: model.today)
                            }
                        }
                    }
                    editingPayment = nil
                }, remove: {
                    try store.applyHomeSetup { try $0.removingPayment(id: payment.id, today: model.today) }
                }, counted: model.status?.construction == nil ? nil : $counted)
            }
        }
        .sheet(item: $addingPayment) { payment in
            NavigationStack {
                PaymentEditor(initial: payment, save: { added in
                    try store.applyHomeSetup {
                        try $0.homeStatus?.construction == nil || !counted ? $0.savingPayment(added, today: model.today)
                            : $0.savingConstructionPayment(added, today: model.today)
                    }
                    addingPayment = nil
                }, counted: model.status?.construction == nil ? nil : $counted)
            }
        }
        .sheet(isPresented: $editingAgreement) { HomeConstructionForm(construction: store.data.homeStatus?.construction) }
        .sheet(item: $editingStage) { HomeStageForm(stage: $0.stage) }
    }

    private func chartCard(_ construction: HomeConstruction, model: HomeAreaModel) -> some View {
        let payments = model.constructionPayments
        let paid = HomeChartData.cumulative(payments.filter(\.paid).map { ($0.date, $0.grossAmount) }, from: construction.agreementDate)
        let all = HomeChartData.cumulative(payments.map { ($0.date, $0.grossAmount) }, from: construction.agreementDate, planned: true)
        let series = [
            HubChartSeries(id: "paid", name: "Paid", mark: .area, stepped: true, points: .latest, values: paid),
            HubChartSeries(id: "planned", name: "Paid and planned", mark: .line, stroke: .dashed, emphasized: false, stepped: true, values: all),
        ].filter { !$0.values.isEmpty }
        // With no price agreed there is nothing to be "of" and nothing left to name.
        let left = model.summary?.constructionRemaining.map { " · \(HomeText.rupees($0)) left" } ?? ""
        let of = construction.statedContract.map { "of \(HubFormat.compactRupees($0)) contract" + left }
            ?? "Contract amount not set"
        let summary = "\(HomeText.rupees(model.summary?.constructionPaid)) paid"
            + (construction.statedContract.map { " of a \(HubFormat.compactRupees($0)) contract" } ?? "")
            + "; \(HomeText.rupees(model.summary?.constructionPlannedUnpaid)) more planned."
        return HubHeroCard("Paid to the builder", value: .rupees(model.summary?.constructionPaid), freshness: model.asOfStatus,
                           verdict: of.prefix(1).uppercased() + String(of.dropFirst()) + ".", chart: {
            if series.isEmpty {
                Text("No construction payment is linked yet, so nothing paid is shown.")
                    .font(HubType.supporting)
                    .foregroundStyle(HubTheme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                HubChart(series: series, rules: construction.statedContract.map { [HubChartRule(label: "Contract", value: $0)] } ?? [],
                         area: .home,
                         unit: .month, format: .rupees, domain: HomeChartData.domain(series),
                         title: "Construction paid against the contract", summary: summary, selection: $selection)
            }
        })
        .chartAtOwnHeight()
        .hubContainerIdentifier("home.construction.chart")
    }

    private func stages(_ construction: HomeConstruction) -> some View {
        HubPageSection("Stages", action: "Add", hint: "Adds a stage the builder is paid by",
                       identifier: "home.stage.add", tap: .action { editingStage = HomeStageEdit(stage: nil) }) {
            HubRowGroup {
                if construction.stages.isEmpty { HomeEmptyRow(text: "No stages yet. Add the ones your agreement pays by.") }
                ForEach(Array(construction.stages.enumerated()), id: \.element.id) { index, stage in
                    HomeStageRow(number: index + 1, stage: stage) { editingStage = HomeStageEdit(stage: stage) }
                }
            }
        }
    }

    private func paymentDay(_ payment: PaymentMilestone, today: String) -> String {
        guard HealthEngine.date(payment.date) != nil else { return HomeText.date(payment.date) }
        return payment.paid ? HomeText.day(payment.date, today: today) : HomeText.due(payment.date, today: today)
    }

    /// With an agreement, its payments, then any made outside it (a token, the plot) so those can be
    /// changed or deleted too; without one, every payment.
    @ViewBuilder private func payments(_ model: HomeAreaModel) -> some View {
        let hasAgreement = model.status?.construction != nil
        let listed = hasAgreement ? model.constructionPayments : model.plan.payments
        let ids = Set(listed.map(\.id))
        let others = model.plan.payments.filter { !ids.contains($0.id) }
        HubPageSection("Payments", action: "Add", hint: hasAgreement ? "Adds a payment to the builder" : "Adds a payment",
                       identifier: "home.payment.add", tap: .action {
                           counted = true
                           addingPayment = PaymentMilestone()
                       }) {
            HubRowGroup {
                if listed.isEmpty { HomeEmptyRow(text: hasAgreement ? "No payments to the builder yet." : "No payments yet.") }
                ForEach(listed) { payment in paymentRow(payment, model: model) }
            }
        }
        if !others.isEmpty {
            HubPageSection("Outside the agreement") {
                HubRowGroup {
                    ForEach(others) { payment in paymentRow(payment, model: model) }
                }
            }
        }
    }

    private func paymentRow(_ payment: PaymentMilestone, model: HomeAreaModel) -> some View {
        HubListRow(payment.title.isEmpty ? "Untitled payment" : payment.title,
                   subtitle: "\(payment.paid ? "Paid" : "Planned") · \(paymentDay(payment, today: model.today))",
                   symbol: payment.paid ? "checkmark.circle.fill" : "circle.dashed", area: payment.paid ? .home : nil,
                   value: HubFormat.fullRupees(payment.grossAmount), hint: "Opens the payment to edit",
                   identifier: "home.payment.\(payment.id)", tap: .action {
                       counted = store.data.homeStatus?.construction?.paymentIDs.contains(payment.id) == true
                       editingPayment = payment
                   })
    }
}

/// Which stage the form opens on; nil is a new one.
struct HomeStageEdit: Identifiable {
    let stage: ConstructionStage?
    var id: String { stage?.id ?? "" }
}

/// A stage: number and title, amount, the condition that makes it due, its status as a menu the
/// owner can change, and Edit for the rest.
struct HomeStageRow: View {
    @Environment(PlanStore.self) private var store
    let number: Int
    let stage: ConstructionStage
    let edit: () -> Void

    @ScaledMetric(relativeTo: .body) private var symbolWidth = HubTheme.Size.rowSymbol
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        // At the largest text, Edit beside the status menu squeezed it to a letter a line.
        let controls = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
            : AnyLayout(HStackLayout(spacing: HubTheme.Space.section))
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: symbol)
                .font(.body.weight(.semibold))
                .foregroundStyle(stage.status == .notStarted ? AnyShapeStyle(HubTheme.secondaryText) : AnyShapeStyle(HubTheme.Area.home.tint))
                .frame(width: symbolWidth)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(number). \(stage.title) · \(stage.statedAmount.map(HubFormat.compactRupees) ?? "amount not set")")
                        .font(.body.weight(.semibold))
                    if !stage.condition.isEmpty {
                        Text(stage.condition).font(HubType.supporting).foregroundStyle(HubTheme.secondaryText)
                    }
                    if let note = stage.note, !note.isEmpty {
                        Text(note).font(HubType.supporting).foregroundStyle(HubTheme.secondaryText)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityElement(children: .combine)
                controls {
                    Menu {
                        Picker("Status", selection: Binding(get: { stage.status }, set: { store.setStageStatus(stage.id, $0) })) {
                            ForEach(ConstructionStageStatus.allCases, id: \.self) { Text(HomeText.stageStatus($0)).tag($0) }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text(HomeText.stageStatus(stage.status))
                            Image(systemName: "chevron.up.chevron.down").font(HubType.footnote.weight(.semibold))
                        }
                        .font(HubType.sectionAction)
                        .foregroundStyle(HubTheme.actionText)
                        .frame(minHeight: HubTheme.Size.minimumTarget)
                        .contentShape(Rectangle())
                    }
                    .accessibilityLabel("Status of \(stage.title)")
                    .accessibilityValue(HomeText.stageStatus(stage.status))
                    .accessibilityIdentifier("home.construction.stage.\(stage.id)")
                    Button(action: edit) {
                        Text("Edit")
                            .font(HubType.sectionAction)
                            .foregroundStyle(HubTheme.actionText)
                            .frame(minWidth: HubTheme.Size.minimumTarget, minHeight: HubTheme.Size.minimumTarget)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Edit \(stage.title)")
                    .accessibilityIdentifier("home.stage.\(stage.id).edit")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, HubTheme.Space.cardPadding)
        .padding(.top, 12)
        .padding(.bottom, 2)
    }

    private var symbol: String {
        switch stage.status {
        case .complete: "checkmark.circle.fill"
        case .inProgress: "circle.inset.filled"
        case .notStarted: "circle"
        }
    }
}

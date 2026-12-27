import SwiftUI
import HubCore

/// One file of the preview: what it is, what Apply would do to each figure, what was not counted and why,
/// and what only the owner can say.
struct TaxImportCardSection: View {
    let card: TaxImportCard
    let model: TaxImportModel
    @State private var showsUnchanged = false

    var body: some View {
        let unchanged = card.plan.rows.filter { $0.state == .unchanged }
        Section {
            VStack(alignment: .leading, spacing: 2) {
                Text(card.plan.taxImport.document.title).font(.headline)
                Text(card.plan.fileName)
                    .font(HubType.footnote)
                    .foregroundStyle(HubTheme.secondaryText)
            }
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("tax.import.card.\(card.id)")

            ForEach(card.plan.rows.filter { $0.state != .unchanged }) { row($0) }
            if !unchanged.isEmpty {
                DisclosureGroup(isExpanded: $showsUnchanged) {
                    ForEach(unchanged) { row($0) }
                } label: {
                    Text(TaxText.importUnchanged(unchanged.count))
                        .accessibilityIdentifier("tax.import.unchanged.\(card.id)")
                }
            }
            ForEach(card.plan.crossChecks) { check in
                Group {
                    if check.isWarning {
                        HubCaution(text: TaxText.importCheck(check), symbol: "exclamationmark.triangle")
                    } else {
                        note(TaxText.importCheck(check))
                    }
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("tax.import.check.\(check.id)")
            }
            ForEach(Array(card.problems.enumerated()), id: \.offset) { index, problem in
                HubCaution(text: problem, symbol: "exclamationmark.triangle")
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("tax.import.problem.\(card.id).\(index)")
            }
            ForEach(card.questions) { question($0) }
            if let balance = card.balance {
                toggle(TaxText.importBalance(balance.update), isOn: balance.isOn, key: balance.key, off: \.keptBalances)
                    .accessibilityIdentifier("tax.import.balance.\(card.id)")
            }
            ForEach(card.statements) { offer in
                toggle(TaxText.importStatement(offer.person), isOn: offer.isOn, key: offer.key, off: \.keptStatements)
                    .accessibilityIdentifier("tax.import.held.\(card.id).\(offer.entryID)")
            }
            ForEach(card.notes, id: \.self) { note($0) }
            if card.plan.rows.isEmpty, card.plan.crossChecks.isEmpty, card.questions.isEmpty, card.balance == nil,
               card.statements.isEmpty, card.notes.isEmpty, card.problems.isEmpty {
                note("Nothing new in this file.")
            }
        }
    }

    private func row(_ row: ImportPreviewRow) -> some View {
        FinanceInfoRow(title: row.label, subtitle: TaxText.importRow(row.state), trailing: TaxYearPage.rupees(row.amount),
                       trailingSpoken: TaxText.spoken(row.amount))
            .listRowInsets(EdgeInsets())
            .accessibilityIdentifier("tax.import.row.\(card.id).\(row.id)")
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(HubType.footnote)
            .foregroundStyle(HubTheme.secondaryText)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func question(_ item: TaxImportQuestion) -> some View {
        let question = item.question
        let answer = Binding(get: { question.answer }, set: { model.choices.answers[question.id] = $0 })
        return VStack(alignment: .leading, spacing: 4) {
            Text(question.text)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityHidden(true)
            // A menu with its own label: a picker's one-line value would cut a long answer off.
            Menu {
                Picker(question.text, selection: answer) {
                    if item.canBeUnanswered { Text("Not said yet").tag(ImportAnswer?.none) }
                    ForEach(ImportAnswer.allCases, id: \.self) { Text($0.title).tag(ImportAnswer?.some($0)) }
                }
            } label: {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(question.answer?.title ?? "Choose what it was")
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    Image(systemName: "chevron.up.chevron.down").accessibilityHidden(true)
                }
                .frame(minHeight: HubTheme.Size.minimumTarget, alignment: .leading)
                .contentShape(Rectangle())
            }
            .accessibilityLabel("\(question.text) \(question.answer?.title ?? "Not answered")")
            .accessibilityIdentifier("tax.import.question.\(question.id)")
            note(TaxText.importAnswer(question.answer))
                .accessibilityIdentifier("tax.import.answer.\(question.id)")
        }
    }

    /// A switch that is on until the owner turns it off: the choices keep what is off.
    private func toggle(_ title: String, isOn: Bool, key: String,
                        off: WritableKeyPath<TaxImportChoices, Set<String>>) -> some View {
        Toggle(isOn: Binding(get: { isOn }, set: { on in
            if on { model.choices[keyPath: off].remove(key) } else { model.choices[keyPath: off].insert(key) }
        })) {
            Text(title).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// The separate, off by default, switch for the one bank total the rest of the app reads.
struct TaxImportBankCashSection: View {
    let offer: TaxImportBankCash
    @Bindable var model: TaxImportModel

    var body: some View {
        Section {
            Toggle(isOn: $model.choices.setsBankCash) {
                Text(TaxText.importBankCash(offer.total)).fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityIdentifier("tax.import.bankCash")
        } header: {
            Text("Total bank cash")
        } footer: {
            Text(TaxText.importCovers(offer.accounts, typed: offer.typed))
                .accessibilityIdentifier("tax.import.bankCash.covers")
        }
    }
}

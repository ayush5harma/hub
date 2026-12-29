import Foundation

// Cards between a workspace and a profile folder's cards file. A launch merges a bundled seed with
// `seeded(with:)`, which never touches what is on the phone; a folder a person chooses to import goes
// through `importing`, which also brings their cards up to date.

public extension CardsWorkspace {
    /// Everything the workspace holds that a cards file can carry. The statement password stays in the
    /// Keychain, so no card says it has one.
    func profileSeed() -> CardsSeed {
        CardsSeed(profiles: profiles.map { card in var card = card; card.hasStoredPassword = false; return card },
                  maskTerms: maskTerms, transactions: transactions,
                  statements: statements.isEmpty ? nil : statements,
                  ruleOverrides: ruleOverrides.isEmpty ? nil : ruleOverrides,
                  quarantinedOverrides: quarantinedOverrides.isEmpty ? nil : quarantinedOverrides,
                  lastRulesRefresh: lastRulesRefresh)
    }

    /// An import the person asked for: cards the folder holds are added (also ones removed earlier) or
    /// updated, and statements and rows not here are added. A row here goes only where importing the
    /// statement would replace it. A field the folder leaves out keeps what is here, so a short
    /// hand-written card does not blank a full one.
    func importing(_ seed: CardsSeed) -> CardsWorkspace {
        var copy = self
        let held = Set(profiles.map(\.id))
        for card in seed.profiles {
            if let index = copy.profiles.firstIndex(where: { $0.id == card.id }) {
                copy.profiles[index] = copy.profiles[index].updated(from: card, unstated: seed.unstated[card.id] ?? [])
            } else {
                var card = card
                card.hasStoredPassword = false
                copy.profiles.append(card)
            }
        }
        let cards = Set(copy.profiles.map(\.id))
        let history = Set((seed.statements ?? []).map(\.id))
        // As importing the statement itself would: one read on two phones can carry two ids, so a period
        // already here is not added again.
        var known = Set<String>()
        var brought: [CardStatement] = []
        for statement in seed.statements ?? [] where cards.contains(statement.cardId) {
            if let same = CardImporter.earlier(id: statement.id, cardId: statement.cardId, kind: statement.kind,
                                             periodStart: statement.periodStart, periodEnd: statement.periodEnd,
                                             statementDate: statement.statementDate, dueDate: statement.dueDate,
                                             in: statements) {
                known.insert(same.id)
            } else {
                brought.append(statement)
            }
        }
        copy.statements += brought
        let arrived = Set(brought.map(\.id))
        // Monthly rows win over annual rows for the dates a monthly statement covers, as in
        // `importStatement`, and before anything is matched: a charge has the same id in both, so removing
        // the annual one afterwards would leave it in neither.
        let annual = Set(copy.statements.filter { $0.kind == .annual }.map(\.id))
        let arriving = CardsWorkspace(transactions: seed.transactions)
        var monthly: [String: [ClosedRange<String>]] = [:]
        var replacing: [String: [ClosedRange<String>]] = [:]
        for statement in copy.statements where statement.kind == .monthly {
            let new = arrived.contains(statement.id)
            guard let range = CardImporter.coverage(of: statement, in: new ? arriving : self) else { continue }
            monthly[statement.cardId, default: []].append(range)
            if new { replacing[statement.cardId, default: []].append(range) }
        }
        func covered(_ row: CardTransaction, by ranges: [String: [ClosedRange<String>]]) -> Bool {
            row.statementId.map(annual.contains) == true && (ranges[row.cardId] ?? []).contains { $0.contains(row.date) }
        }
        copy.transactions.removeAll { covered($0, by: replacing) }
        // A row removed here stays gone, but a card arriving again brings its rows with it.
        let removed = Set(removedRowIds ?? [])
        var rows = Set(copy.transactions.map(\.id))
        // A recorded row that is gone was superseded or removed; only a card arriving now gets it back.
        let recorded = Set(seededIds?.transactions ?? [])
        // Rows of statements this phone has and the folder does not know: a typed row in the folder that
        // one of them accounts for is the same charge.
        var unaccounted = copy.transactions.filter { row in row.statementId.map { !known.contains($0) } ?? false }
        for row in seed.transactions where cards.contains(row.cardId) && !rows.contains(row.id)
            && !(held.contains(row.cardId) && removed.contains(row.id)) && !covered(row, by: monthly) {
            if let statement = row.statementId, history.contains(statement) {
                guard arrived.contains(statement) else { continue }
                // What was typed here before this statement arrived is now accounted for.
                var row = row
                if let index = copy.transactions.firstIndex(where: { typed in
                    transactions.contains { $0.id == typed.id } && CardImporter.isSameCharge(manual: typed, statementRow: row)
                }) {
                    let typed = copy.transactions.remove(at: index)
                    row.note = row.note ?? typed.note
                    copy.forget([typed.id])
                }
                copy.transactions.append(row)
            } else if !held.contains(row.cardId) || !recorded.contains(row.id) {
                var row = row
                row.provenance = .manual
                row.statementId = nil
                if let index = unaccounted.firstIndex(where: { CardImporter.isSameCharge(manual: row, statementRow: $0) }) {
                    unaccounted.remove(at: index)
                    continue
                }
                copy.transactions.append(row)
            }
            rows.insert(row.id)
        }
        let present = Set(copy.transactions.map(\.id))
        copy.removedRowIds = copy.removedRowIds?.filter { !present.contains($0) }
        let terms = Set(maskTerms.map { $0.lowercased() })
        copy.maskTerms += seed.maskTerms.filter { !terms.contains($0.lowercased()) }
        for rule in seed.ruleOverrides ?? [] {
            if let index = copy.ruleOverrides.firstIndex(where: { $0.productKey == rule.productKey }) {
                // The folder may be older than the phone: the later approval stays.
                if rule.approvedOn >= copy.ruleOverrides[index].approvedOn { copy.ruleOverrides[index] = rule }
            } else {
                copy.ruleOverrides.append(rule)
            }
        }
        copy.quarantinedOverrides += (seed.quarantinedOverrides ?? []).filter { !copy.quarantinedOverrides.contains($0) }
        copy.lastRulesRefresh = [lastRulesRefresh, seed.lastRulesRefresh].compactMap { $0 }.max()
        copy.seededIds = seededIds.map { $0.adding(seed) }
        return copy
    }
}

extension CardProfile {
    /// This card as a folder's copy of it says, keeping what the folder leaves out.
    func updated(from folder: CardProfile, unstated: Set<String> = []) -> CardProfile {
        var next = folder
        // These three have no "not stated" value of their own.
        if unstated.contains("active") { next.active = active }
        if unstated.contains("isDebit") { next.isDebit = isDebit }
        if unstated.contains("datesEstimated") { next.datesEstimated = datesEstimated }
        // Only this phone knows whether its Keychain holds the password.
        next.hasStoredPassword = hasStoredPassword
        if folder.nickname == folder.id { next.nickname = nickname }
        if folder.issuer.isEmpty { next.issuer = issuer }
        if folder.network == .unknown { next.network = network }
        next.last4 = folder.last4 ?? last4
        next.creditLimitINR = folder.creditLimitINR ?? creditLimitINR
        next.sharedLimitGroup = folder.sharedLimitGroup ?? sharedLimitGroup
        next.cycleEndDay = folder.cycleEndDay ?? cycleEndDay
        next.statementDay = folder.statementDay ?? statementDay
        next.dueOffsetDays = folder.dueOffsetDays ?? dueOffsetDays
        next.anniversary = folder.anniversary ?? anniversary
        next.note = folder.note ?? note
        if folder.chasingMilestoneIds.isEmpty { next.chasingMilestoneIds = chasingMilestoneIds }
        if folder.plannedBills.isEmpty { next.plannedBills = plannedBills }
        if folder.acceptedSpendTypes.isEmpty { next.acceptedSpendTypes = acceptedSpendTypes }
        let theirs = folder.billPayments ?? []
        let ids = Set(theirs.map(\.id))
        let payments = (billPayments ?? []).filter { !ids.contains($0.id) } + theirs
        next.billPayments = billPayments == nil && folder.billPayments == nil ? nil : payments
        return next
    }
}

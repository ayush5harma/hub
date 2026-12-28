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
    /// updated, statements and rows not here are added, and nothing here is removed. A field the folder
    /// leaves out keeps what is here, so a short hand-written card does not blank a full one.
    func importing(_ seed: CardsSeed) -> CardsWorkspace {
        var copy = self
        let held = Set(profiles.map(\.id))
        for card in seed.profiles {
            if let index = copy.profiles.firstIndex(where: { $0.id == card.id }) {
                copy.profiles[index] = copy.profiles[index].updated(from: card)
            } else {
                var card = card
                card.hasStoredPassword = false
                copy.profiles.append(card)
            }
        }
        let cards = Set(copy.profiles.map(\.id))
        let history = Set((seed.statements ?? []).map(\.id))
        let statements = (seed.statements ?? []).filter { statement in
            cards.contains(statement.cardId) && !copy.statements.contains { $0.id == statement.id }
        }
        copy.statements += statements
        let brought = Set(statements.map(\.id))
        var rows = Set(transactions.map(\.id))
        // A recorded row that is gone was superseded or removed; only a card arriving now gets it back.
        let recorded = Set(seededIds?.transactions ?? [])
        for row in seed.transactions where cards.contains(row.cardId) && !rows.contains(row.id) {
            if let statement = row.statementId, history.contains(statement) {
                guard brought.contains(statement) else { continue }
                copy.transactions.append(row)
            } else if !held.contains(row.cardId) || !recorded.contains(row.id) {
                var row = row
                row.provenance = .manual
                row.statementId = nil
                copy.transactions.append(row)
            }
            rows.insert(row.id)
        }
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
    func updated(from folder: CardProfile) -> CardProfile {
        var next = folder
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

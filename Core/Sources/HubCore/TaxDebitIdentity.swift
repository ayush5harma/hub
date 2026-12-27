import Foundation

// Which payment to the tax department is which. A bank statement's debit is its account, day and sum, so two
// accounts paying the same sum on the same day are two payments. The AIS knows only the day and sum, so one of
// its challans can be one debit and no more.

enum TaxDebitID {
    /// `number` tells apart equal payments of one day in one account.
    static func make(bank: BankName, last4: String, date: String, amount: Double, number: Int) -> String {
        "debit:\(bank.shortID):\(last4):\(ImportPlanner.key(date, amount)):\(number)"
    }

    static func namesAccount(_ id: String) -> Bool { parts(id) == 6 }

    /// "debit:2026-09-14:2500000:0", saved before the account was part of the id.
    static func isOld(_ id: String) -> Bool { parts(id) == 4 }

    private static func parts(_ id: String) -> Int {
        let parts = id.split(separator: ":")
        return parts.first == "debit" ? parts.count : 0
    }
}

extension TaxYearRecord {
    /// The debits of this day and sum already taken to be a challan the AIS lists or a payment counted before.
    func claimants(date: String, amount: Double) -> Set<String> {
        let noted = debitNotes.filter { !$0.byOwner && $0.isFor(date: date, amount: amount) }.compactMap(\.debit)
        let counted = payments.filter {
            TaxDebitID.namesAccount($0.id) && $0.source.kind != .document(.bankStatement)
                && ImportPlanner.isChallan($0, date: date, amount: amount)
        }
        return Set(noted).union(counted.map(\.id))
    }

    /// Whether a challan of this day and sum can be the same money as this debit: not when it is another's.
    func challanCanBe(_ debit: String, date: String, amount: Double) -> Bool {
        let taken = claimants(date: date, amount: amount)
        return taken.isEmpty || taken.contains(debit)
    }

    /// The owner's answer a challan of this day and sum speaks for.
    func ownerNoteForChallan(date: String, amount: Double) -> TaxDebitNote? {
        let mine = debitNotes.filter { $0.byOwner && $0.isFor(date: date, amount: amount) }
        if let unnamed = mine.first(where: { $0.debit == nil }) { return unnamed }
        return mine.first { challanCanBe($0.debit ?? "", date: date, amount: amount) }
    }
}

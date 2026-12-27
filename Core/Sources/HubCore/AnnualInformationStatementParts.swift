import Foundation

/// The three parts that are read, one table shape each. `part` is the number the statement gives it, for errors.
extension AnnualInformationStatementReader {
    // MARK: Tax deducted or collected

    struct TaxRow {
        let serial: Int
        let date: String
        let paid: Double
        let deducted: Double
        let active: Bool
    }

    /// "1 Q2(Jul-Sep) 30/09/2026 4,00,000 52,000 52,000 Active", or for property bought or sold
    /// "1 BTA1234567 <address> 28/10/2026 55,00,000 55,000 Active", where only the tax deposited is given. nil
    /// while the row is not yet whole. The address is read past and not kept.
    private static func taxRow(_ text: String, part: String) throws -> TaxRow? {
        let quarterly = #/([0-9]+) Q[1-4] ?\([A-Za-z]+ ?- ?[A-Za-z]+\) ([^ ]+) ([^ ]+) ([^ ]+) ([^ ]+) ([A-Za-z]+)/#
        let property = #/([0-9]+) [A-Z]{0,6}[0-9]{6,} (?:.* )?([0-9]{2}/[0-9]{2}/[0-9]{4}) ([^ ]+) ([^ ]+) ([A-Za-z]+)/#
        if let row = text.wholeMatch(of: quarterly) {
            guard TaxPDFText.amount(String(row.5), [.indian]) != nil else { throw unreadableTaxRow(part) }
            return try taxRow(serial: row.1, date: row.2, paid: row.3, deducted: row.4, status: row.6, part: part)
        }
        guard let row = text.wholeMatch(of: property) else { return nil }
        return try taxRow(serial: row.1, date: row.2, paid: row.3, deducted: row.4, status: row.5, part: part)
    }

    private static func unreadableTaxRow(_ part: String) -> TaxDocumentError { .unreadable("A tax row in \(part)") }

    private static func taxRow(serial: Substring, date: Substring, paid: Substring, deducted: Substring,
                               status: Substring, part: String) throws -> TaxRow {
        guard let serial = Int(serial), let date = TaxPDFText.day(String(date)),
              let paid = TaxPDFText.amount(String(paid), [.indian]),
              let deducted = TaxPDFText.amount(String(deducted), [.indian]),
              status == "Active" || status == "Inactive" else { throw unreadableTaxRow(part) }
        return TaxRow(serial: serial, date: date, paid: paid, deducted: deducted, active: status == "Active")
    }

    struct Deductions {
        var salary: [Statement.Deduction] = []
        var dividends: [Statement.Deduction] = []
        var other: [Statement.Deduction] = []
        var property: [Statement.PropertyTax] = []

        mutating func add(_ source: Source, _ rows: [TaxRow], part: String) throws {
            guard !rows.isEmpty else { throw TaxDocumentError.missing("The tax rows in \(part)") }
            guard rows.map(\.serial) == Array(1...rows.count) else {
                throw TaxDocumentError.doesNotAddUp("A row is missing from a table in \(part)")
            }
            let active = rows.filter(\.active)
            let deducted = active.reduce(0) { $0 + $1.deducted }
            guard deducted <= source.amount else {
                throw TaxDocumentError.doesNotAddUp("Tax deducted in \(part) is more than the amount it was deducted from")
            }
            guard active.reduce(0, { $0 + $1.paid }) <= source.amount + 1 else {
                throw TaxDocumentError.doesNotAddUp("The rows in \(part) add up to more than their total")
            }
            let deduction = Statement.Deduction(
                code: source.code, source: source.name, amount: source.amount, taxDeducted: deducted,
                entries: active.map { TaxDocumentAmount(source: source.name, amount: $0.paid, date: $0.date) })
            let what = source.description
            if source.code == "TDS-392" || what.contains("salary received") {
                Self.merge(deduction, into: &salary)
            } else if what.contains("dividend") || what.contains("units of mutual fund") {
                // What a fund pays on its units is its dividend, and is listed under that title.
                Self.merge(deduction, into: &dividends)
            } else if (what.contains("immovable property") || what.contains("of property"))
                        && !what.split(whereSeparator: { !$0.isLetter }).contains("rent") {
                // Which way the tax went decides whose credit it is, so an entry that does not say is refused.
                let side: Statement.PropertyTax.Side
                if what.contains("purchase") {
                    side = .paidByOwner
                } else if what.contains("sale") || what.contains("receipt") {
                    side = .deductedFromOwner
                } else {
                    throw TaxDocumentError.unreadable("A property entry in \(part)")
                }
                // For a purchase the source named is the buyer, who is the owner himself.
                let name = side == .paidByOwner ? "Purchase of immovable property" : source.name
                property += active.map {
                    Statement.PropertyTax(side: side, reportedIn: .deduction, source: name, tax: $0.deducted, date: $0.date)
                }
            } else {
                Self.merge(deduction, into: &other)
            }
        }

        private static func merge(_ new: Statement.Deduction, into list: inout [Statement.Deduction]) {
            guard let index = list.firstIndex(where: { $0.source == new.source && $0.code == new.code }) else {
                return list.append(new)
            }
            let old = list[index]
            list[index] = Statement.Deduction(code: old.code, source: old.source, amount: old.amount + new.amount,
                                              taxDeducted: old.taxDeducted + new.taxDeducted, entries: old.entries + new.entries)
        }
    }

    static func deductions(_ section: Section) throws -> Deductions {
        let part = section.label
        let items = items(section.lines)
        var result = Deductions()
        var block: (source: Source, rows: [TaxRow])?
        var pending: (text: String, page: Int, isRow: Bool, lines: Int)?

        func complete() throws {
            guard let gathered = pending else { return }
            if gathered.isRow {
                guard let row = try taxRow(gathered.text, part: part) else { return }
                block?.rows.append(row)
            } else {
                guard let source = try source(gathered.text, page: gathered.page, part: part) else { return }
                block = (source, [])
            }
            pending = nil
        }

        for (index, item) in items.enumerated() {
            guard case .text(let text) = item.kind else { continue }
            // A quarter's row, or a property's by its acknowledgement number.
            let startsRow = text.contains(#/^[0-9]+ (?:Q[1-4]|[A-Z]{0,6}[0-9]{6,} )/#)
            let unattributed = TaxDocumentError.unattributed(part: part, page: pending?.page ?? item.page)
            if isSummaryStart(text) || startsRow {
                guard pending == nil else { throw unattributed }
                if startsRow {
                    guard block != nil else { throw unattributed }
                } else if let done = block {
                    try result.add(done.source, done.rows, part: part)
                    block = nil
                }
                pending = (text, item.page, startsRow, 1)
            } else if let gathered = pending {
                guard gathered.lines < longestRow else { throw unattributed }
                pending = (gathered.text + " " + text, gathered.page, gathered.isRow, gathered.lines + 1)
            } else if isTitle(items, at: index) {
                continue
            } else {
                throw unattributed
            }
            try complete()
        }
        if let pending { throw TaxDocumentError.unattributed(part: part, page: pending.page) }
        if let block { try result.add(block.source, block.rows, part: part) }
        return result
    }

    // MARK: Specified financial transactions

    struct Interest {
        var savings: [TaxDocumentAmount] = []
        var deposit: [TaxDocumentAmount] = []
        var other: [TaxDocumentAmount] = []
        var unread: [String] = []

        mutating func add(_ source: Source) {
            if source.code.contains("(SB)") || source.description.hasSuffix("savings") {
                Self.merge(source, into: &savings)
            } else if source.code.contains("(TD)") || source.description.hasSuffix("term deposit") {
                Self.merge(source, into: &deposit)
            } else {
                Self.merge(source, into: &other)
            }
        }

        private static func merge(_ source: Source, into list: inout [TaxDocumentAmount]) {
            guard let index = list.firstIndex(where: { $0.source == source.name }) else {
                return list.append(TaxDocumentAmount(source: source.name, amount: source.amount))
            }
            list[index] = TaxDocumentAmount(source: source.name, amount: list[index].amount + source.amount)
        }
    }

    /// Only interest is read. The rows under an interest source repeat its amount, and other kinds of entry have
    /// tables of their own shapes; both are passed over, and the other kinds are named.
    static func interest(_ section: Section) throws -> Interest {
        let part = section.label
        let items = items(section.lines)
        var result = Interest()
        var pending: (text: String, page: Int, lines: Int)?
        var passingOver = false
        var sources = 0

        for (index, item) in items.enumerated() {
            guard case .text(let text) = item.kind else {
                if case .header(summary: false) = item.kind, pending == nil, sources > 0 { passingOver = true }
                continue
            }
            let unattributed = TaxDocumentError.unattributed(part: part, page: pending?.page ?? item.page)
            if isSummaryStart(text) {
                guard pending == nil else { throw unattributed }
                sources += 1
                let code = code(text)
                passingOver = !code.hasPrefix("SFT-016")
                if passingOver {
                    if !result.unread.contains(code) { result.unread.append(code) }
                    continue
                }
                pending = (text, item.page, 1)
            } else if let gathered = pending {
                guard gathered.lines < longestRow else { throw unattributed }
                pending = (gathered.text + " " + text, gathered.page, gathered.lines + 1)
            } else if text.contains("SFT-016") {
                // An interest row that did not open the way rows do must not be passed over.
                throw unattributed
            } else if passingOver || isTitle(items, at: index) {
                continue
            } else {
                throw unattributed
            }
            if let gathered = pending, let source = try source(gathered.text, page: gathered.page, part: part) {
                result.add(source)
                pending = nil
            }
        }
        if let pending { throw TaxDocumentError.unattributed(part: part, page: pending.page) }
        return result
    }

    // MARK: Payment of taxes

    struct Challans {
        var payments: [Statement.Payment] = []
        var property: [Statement.PropertyTax] = []
    }

    /// Serial, financial year, the two heads, five amounts, BSR code, date, challan serial and number. The heads
    /// wrap, so the row is read from its date outwards. false while it is not yet whole.
    private static func challan(_ text: String, part: String, into result: inout Challans) throws -> Bool {
        let words = text.split(separator: " ").map(String.init)
        guard let date = words.firstIndex(where: { $0.wholeMatch(of: #/[0-9]{2}\/[0-9]{2}\/[0-9]{4}/#) != nil }),
              date + 1 < words.count else { return false }
        let unreadable = TaxDocumentError.unreadable("A payment in \(part)")
        guard date >= 9, words[date - 1].wholeMatch(of: #/[0-9]{5,7}/#) != nil,
              words[date + 1].wholeMatch(of: #/[0-9]+/#) != nil,
              let day = TaxPDFText.day(words[date]) else { throw unreadable }
        let amounts = words[(date - 6)..<(date - 1)].compactMap { TaxPDFText.amount($0, [.indian]) }
        guard amounts.count == 5 else { throw unreadable }
        let total = amounts[4]
        guard abs(amounts[0..<4].reduce(0, +) - total) <= 0.5 else {
            throw TaxDocumentError.doesNotAddUp("A payment in \(part) is not the sum of its parts")
        }
        let head = words[2..<(date - 6)].joined(separator: " ")
            .replacing(#/(?i)income tax \(other than companies\)/#, with: "")
            .trimmingCharacters(in: .whitespaces)
        let lower = head.lowercased()
        guard !head.isEmpty else { throw unreadable }
        if lower.contains("property") || lower.contains("194ia") || lower.contains("194-ia") {
            result.property.append(Statement.PropertyTax(side: .paidByOwner, reportedIn: .challan, source: head, tax: total, date: day))
        } else {
            let minor: Statement.Payment.MinorHead = lower.contains("advance tax") ? .advanceTax
                : lower.contains(#/self[ -]assessment/#) ? .selfAssessment : .other(head)
            result.payments.append(Statement.Payment(minorHead: minor, total: total, date: day, financialYear: words[1]))
        }
        return true
    }

    static func challans(_ section: Section) throws -> Challans {
        let part = section.label
        let items = items(section.lines)
        var result = Challans()
        var pending: (text: String, page: Int, lines: Int)?
        var numberMayFollow = false

        for (index, item) in items.enumerated() {
            guard case .text(let text) = item.kind else { continue }
            let unattributed = TaxDocumentError.unattributed(part: part, page: pending?.page ?? item.page)
            if text.contains(#/^[0-9]+ 20[0-9]{2}-[0-9]{2}(?: |$)/#) {
                guard pending == nil else { throw unattributed }
                pending = (text, item.page, 1)
            } else if let gathered = pending {
                guard gathered.lines < longestRow else { throw unattributed }
                pending = (gathered.text + " " + text, gathered.page, gathered.lines + 1)
            } else if numberMayFollow && text.wholeMatch(of: #/[0-9]{8,}[A-Z0-9]*/#) != nil {
                // The challan identification number, wrapped under its row.
                numberMayFollow = false
                continue
            } else if isTitle(items, at: index) {
                continue
            } else {
                throw unattributed
            }
            if let gathered = pending, try challan(gathered.text, part: part, into: &result) {
                pending = nil
                numberMayFollow = true
            }
        }
        if let pending { throw TaxDocumentError.unattributed(part: part, page: pending.page) }
        return result
    }
}

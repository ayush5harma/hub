import Foundation

// What each kind of file contributes (see ImportPlanner for the rules they keep).

extension ImportPlanner {
    // MARK: Salary

    static func payroll(_ statement: PayrollTaxStatement, _ context: Context) -> Draft {
        let month = HeldMoneyText.month(statement.asOfMonth)
        var draft = Draft(.payrollStatement, id: "payrollStatement:\(statement.taxYear)", title: "Payroll tax statement as of \(month)",
                          periodTo: HeldDay.number(statement.asOfMonth + "-01").map { HeldDay.text(HeldDay.monthEnd($0)) },
                          importedOn: context.importedOn)
        draft.fixed.salary = TaxSalary(taxableIncome: statement.taxableIncome, taxForYear: statement.totalTax,
                                       taxCutToDate: statement.taxCutThroughMonth, asOfMonth: statement.asOfMonth, source: draft.source)
        if statement.payrollDiffers {
            draft.check("Payroll's tax on the salary", statement.totalTax,
                        "It is not what Hub's rules give on this salary. Check the statement.", warning: true)
        }
        if statement.regime == .old {
            draft.check("Old tax regime", nil, "This statement uses the old regime, but Hub's estimate uses the new one.",
                        warning: true)
        }
        return draft
    }

    static func payslip(_ payslip: Payslip, _ context: Context) -> Draft {
        var draft = Draft(.payslip, id: "payslip:\(payslip.month)", title: "Payslip for \(HeldMoneyText.month(payslip.month))",
                          periodTo: HeldDay.number(payslip.month + "-01").map { HeldDay.text(HeldDay.monthEnd($0)) },
                          importedOn: context.importedOn)
        draft.fixed.payslips = [TaxPayslip(month: payslip.month, netPay: payslip.netPay, incomeTax: payslip.incomeTax,
                                           source: draft.source)]
        return draft
    }

    // MARK: Banks

    /// The AIS names a payer; these are the names of the three banks whose statements Hub reads.
    private static let bankAliases: [(bank: BankName, names: [String])] = [
        (.sbi, ["STATEBANKOFINDIA"]), (.idfcFirst, ["IDFCFIRSTBANK", "IDFCBANK"]), (.indusInd, ["INDUSINDBANK"])
    ]
    private static let aisInterest = "annualInformationStatement:interest:"

    private static func payerKey(_ name: String) -> String { name.uppercased().filter { $0.isLetter || $0.isNumber } }

    private static func bankNamed(_ key: String) -> BankName? {
        bankAliases.first { alias in alias.names.contains { key.contains($0) } }?.bank
    }

    private static func hasStatement(of bank: BankName, _ record: TaxYearRecord) -> Bool {
        let prefix = "bankStatement:\(bank.shortID):"
        return record.documents.contains { $0.id.hasPrefix(prefix) } || record.lines.contains { $0.id.hasPrefix(prefix) }
    }

    /// What the bank's statements give for the kind of interest the AIS names; "other" interest may be either.
    private static func statementInterest(_ bank: BankName, _ kind: TaxLineKind, _ record: TaxYearRecord) -> Double {
        let kinds: Set<TaxLineKind> = kind == .otherInterest ? [.savingsInterest, .depositInterest] : [kind]
        return record.lines.filter { $0.id.hasPrefix("bankStatement:\(bank.shortID):") && kinds.contains($0.kind) }
            .reduce(0) { $0 + $1.amount(in: record.year) }
    }

    private static func countedDividends(_ record: TaxYearRecord) -> Double {
        record.lines.filter { $0.kind == .dividend }.reduce(0) { $0 + $1.amount(in: record.year) }
    }

    static func bank(_ statement: BankStatementSummary, _ context: Context) -> Draft {
        let record = context.record, bank = statement.bank, name = bank.title, last4 = statement.accountLast4
        let id = "bankStatement:\(bank.shortID):\(last4)"
        var draft = Draft(.bankStatement, id: id,
                          title: "\(name) statement, \(day(statement.periodFrom)) to \(day(statement.periodTo))",
                          periodFrom: statement.periodFrom, periodTo: statement.periodTo, importedOn: context.importedOn)
        func inYear(_ amounts: [BankDatedAmount]) -> [BankDatedAmount] {
            amounts.filter { TaxYearSpan.contains($0.date, year: record.year) }
        }
        let yearEnd = TaxYearSpan.end(record.year) ?? statement.periodTo

        for (amounts, kind, suffix, label) in [
            (statement.savingsInterest, TaxLineKind.savingsInterest, "savingsInterest", "\(name) savings interest ending \(last4)"),
            (statement.depositInterest, TaxLineKind.depositInterest, "depositInterest", "\(name) deposit interest ending \(last4)")
        ] {
            let lineID = "\(id):\(suffix)"
            let entries = inYear(amounts).map { TaxDatedAmount(date: $0.date, amount: $0.amount) }
            // With no interest in it, a statement still moves an existing line's date forward.
            guard !entries.isEmpty || record.lines.contains(where: { $0.id == lineID }) else { continue }
            var line = TaxIncomeLine(id: lineID, kind: kind, label: label, entries: entries,
                                     through: min(statement.periodTo, yearEnd), source: draft.source)
            // The rest of the year is projected from the line as it will be kept, older statements included.
            var alone = draft.fixed
            alone.lines = [line]
            if let kept = record.merging(alone).record.lines.first(where: { $0.id == lineID }), let through = kept.through {
                let more = TaxProjection.expectedMore(for: kind, entries: kept.entries, through: through, yearEnd: yearEnd) ?? 0
                line.expectedMore = more > 0 ? more : nil
            }
            draft.fixed.lines.append(line)
        }

        draft.fixed.payments = inYear(statement.depositTaxWithheld).map {
            TaxPayment(id: "\(id):withheld:\(key($0.date, $0.amount))", kind: .taxDeductedElsewhere, date: $0.date,
                       amount: $0.amount, source: draft.source, note: "Tax \(name) kept back from deposit interest")
        }
        debits(statement.taxPayments, of: bank, last4: last4, context, &draft)

        let dividends = inYear(statement.dividends).reduce(0) { $0 + $1.amount }
        if dividends > 0 {
            let more = dividends > countedDividends(record) + 1
            draft.check("Dividends in the \(name) statement", dividends, more
                ? "This is more than the broker reports count. Add the missing report or enter the difference by hand."
                : "Dividends are counted from the broker reports, so this is only a check.", warning: more)
        }

        // The statement is the source for its own bank: interest the AIS gave for it earlier comes out.
        let after = record.merging(draft.fixed).record
        for line in record.lines where line.id.hasPrefix(aisInterest) && line.source.kind == .document(.annualInformationStatement) {
            guard bankNamed(line.id.split(separator: ":").last.map(String.init) ?? "") == bank else { continue }
            draft.fixed.removedLineIDs.append(line.id)
            let shown = line.amount(in: record.year), here = statementInterest(bank, line.kind, after)
            let more = shown > here + 1
            draft.check("\(line.label) in the Annual Information Statement", shown, more
                ? "Taken out, but it was more than the \(name) statements show (\(rupees(here))). Check that every \(name) "
                    + "account and deposit statement is added."
                : "Taken out: the \(name) statement is used instead.", warning: more)
        }

        if statement.closingBalance < 0 {
            draft.check("\(name) balance", statement.closingBalance, "The account is overdrawn, so its balance is not updated.")
        } else {
            let update = BankAccountUpdate(bank: bank, last4: last4, balance: statement.closingBalance, asOf: statement.periodTo)
            if let kept = context.accounts.first(where: { $0.id == update.id }), kept.asOf >= update.asOf {
                draft.check("\(name) balance", statement.closingBalance,
                            "Hub already has a balance as new as this one, so it is kept.")
            } else {
                draft.accountUpdate = update
            }
        }

        if let savings = statement.savingsStatement {
            for entry in context.heldMoney where entry.accountLast4 == last4 {
                do {
                    let kept = try savings.kept(heldFrom: entry.heldFrom, importedOn: context.importedOn)
                    // Tried now, so that a statement that cannot join is said in the preview.
                    _ = try entry.importing(kept)
                    draft.held.append(HeldMoneyStatementImport(entryID: entry.id, statement: kept))
                } catch {
                    draft.check("Money held for \(entry.person)", nil, error.localizedDescription, warning: true)
                }
            }
        }
        return draft
    }

    /// A bank shows only that money went to the tax department: advance tax, last year's balance and tax
    /// deducted on a property purchase look the same. So each is answered by the AIS or by the owner.
    private static func debits(_ debits: [BankDatedAmount], of bank: BankName, last4: String, _ context: Context,
                               _ draft: inout Draft) {
        let record = context.record
        var seen: [String: Int] = [:]
        // For each day and sum: the debits a challan has been taken to be, and what earlier builds saved without
        // saying which account it was, each of which one debit takes over.
        var claimed: [String: Set<String>] = [:]
        var unnamed: [String: [TaxDebitNote]] = [:]
        var oldPayments: [String: [TaxPayment]] = [:]
        for debit in debits {
            let label = "Payment to the tax department on \(day(debit.date))"
            guard TaxYearSpan.contains(debit.date, year: record.year) else {
                draft.check(label, debit.amount, debit.date > (TaxYearSpan.end(record.year) ?? "")
                    ? "It was paid after the tax year ended, so it is not counted from the statement. If it was tax for this "
                        + "year, enter it by hand."
                    : "It is outside this tax year, so it is not counted.")
                continue
            }
            let same = key(debit.date, debit.amount)
            let number = seen[same, default: 0]
            seen[same] = number + 1
            let id = TaxDebitID.make(bank: bank, last4: last4, date: debit.date, amount: debit.amount, number: number)
            if claimed[same] == nil {
                claimed[same] = record.claimants(date: debit.date, amount: debit.amount)
                unnamed[same] = record.debitNotes.filter {
                    $0.byOwner && $0.debit == nil && $0.isFor(date: debit.date, amount: debit.amount)
                }
                oldPayments[same] = record.payments.filter {
                    TaxDebitID.isOld($0.id) && $0.source.kind == .document(.bankStatement)
                        && isChallan($0, date: debit.date, amount: debit.amount)
                }
            }

            /// Which of `count` challans this debit is; nil when the others have taken them all.
            func challan(of count: Int) -> Int? {
                let taken = claimed[same, default: []]
                let place = taken.sorted().firstIndex(of: id) ?? taken.count
                return place < count ? place : nil
            }
            func claim(_ answer: ImportAnswer) {
                claimed[same, default: []].insert(id)
                draft.fixed.debitNotes.append(TaxDebitNote(date: debit.date, amount: debit.amount, answer: answer,
                                                           byOwner: false, debit: id))
            }
            /// The payment an earlier build counted for a debit of this day and sum, taken over by this one.
            func takeOld() -> TaxPayment? {
                guard !record.payments.contains(where: { $0.id == id }),
                      !record.debitNotes.contains(where: { $0.debit == id }),
                      !(oldPayments[same] ?? []).isEmpty else { return nil }
                if let used = unnamed[same]?.firstIndex(where: { $0.answer == .advanceTax }) { unnamed[same]?.remove(at: used) }
                return oldPayments[same]?.removeFirst()
            }

            // With the AIS in this batch, its plan counts the payment or puts the question, so it is asked once.
            let inBatch = context.challans.filter { $0.note.isFor(date: debit.date, amount: debit.amount) }
            if let place = challan(of: inBatch.count) {
                if takeOld() != nil {
                    draft.fixed.payments.append(TaxPayment(id: id, kind: .advanceTax, date: debit.date, amount: debit.amount,
                                                           source: draft.source))
                    draft.fixed.debitNotes.append(TaxDebitNote(date: debit.date, amount: debit.amount, answer: .advanceTax,
                                                               byOwner: true, debit: id))
                }
                claim(inBatch[place].note.answer)
                draft.check(label, debit.amount, reason(inBatch[place].note.answer), follows: inBatch[place].question)
                continue
            }
            // Counted for this very debit: on his word, which he may take back, unless the AIS has it since.
            if let counted = record.payments.first(where: { $0.id == id }) {
                if counted.source.kind == .document(.bankStatement) {
                    draft.ask(id, debit.date, debit.amount, answer: .advanceTax, byOwner: true)
                } else {
                    draft.check(label, debit.amount, "Already counted, so nothing more is added.")
                }
                continue
            }
            let paper = record.debitNotes.filter {
                !$0.byOwner && $0.debit == nil && $0.isFor(date: debit.date, amount: debit.amount)
            }
            let shown = challan(of: paper.count).map { paper[$0].answer }
            func show(_ answer: ImportAnswer) {
                claim(answer)
                draft.check(label, debit.amount, reason(answer))
            }
            if let said = record.debitNotes.first(where: { $0.byOwner && $0.debit == id }) {
                if shown == .propertyPurchase {
                    show(.propertyPurchase)
                } else {
                    draft.ask(id, debit.date, debit.amount, answer: said.answer, byOwner: true)
                }
                continue
            }
            // A payment from the AIS or by hand is one payment, so it is one debit.
            let counted = record.payments.filter {
                $0.source.kind != .document(.bankStatement) && isChallan($0, date: debit.date, amount: debit.amount)
            }
            if challan(of: counted.count) != nil {
                claim(.advanceTax)
                draft.check(label, debit.amount, "Already counted, so nothing more is added.")
            } else if let old = takeOld() {
                draft.ask(id, debit.date, debit.amount, answer: .advanceTax, byOwner: true, replaces: old.id)
            } else if shown == .propertyPurchase {
                show(.propertyPurchase)
            } else if record.challanCanBe(id, date: debit.date, amount: debit.amount), !(unnamed[same] ?? []).isEmpty,
                      let said = unnamed[same]?.removeFirst() {
                draft.ask(id, debit.date, debit.amount, answer: said.answer, byOwner: true)
            } else if let shown {
                show(shown)
            } else {
                draft.ask(id, debit.date, debit.amount, answer: nil, byOwner: false)
            }
        }
    }

    /// Why a bank's debit is not counted from the statement when the AIS covers it: in the AIS's own reading, or
    /// by what the owner said on the AIS's card.
    static func reason(_ answer: ImportAnswer, byOwner: Bool = false) -> String {
        if byOwner {
            return switch answer {
            case .advanceTax: "You said this was advance tax for this year, so it is counted from the Annual Information Statement."
            case .lastYearsReturn: "You said this was tax for last year's return, so it is not counted."
            case .propertyPurchase: "You said this was tax deducted on a property purchase, so it is not counted."
            case .somethingElse: "You said this was something else, so it is not counted."
            }
        }
        return switch answer {
        case .advanceTax: "The Annual Information Statement shows this as tax for this year, and it is counted from there."
        case .propertyPurchase:
            "The Annual Information Statement shows this as tax deducted on a property purchase. It counts towards the "
                + "seller's tax, so it is not counted."
        case .lastYearsReturn:
            "The Annual Information Statement shows this is probably tax for last year's return, so it is not counted."
        case .somethingElse:
            "The Annual Information Statement does not show this as advance or self-assessment tax, so it is not counted."
        }
    }

    // MARK: The AIS

    /// What the AIS says each challan was, to answer for a bank's debit of the same day and sum.
    static func challanNotes(_ statement: AnnualInformationStatement) -> [BatchChallan] {
        func challan(_ date: String, _ amount: Double, _ answer: ImportAnswer, question: ImportQuestion.ID? = nil) -> BatchChallan {
            BatchChallan(note: TaxDebitNote(date: date, amount: amount, answer: answer, byOwner: false), question: question)
        }
        var challans = propertyPurchases(statement).map { challan($0.date, $0.tax, .propertyPurchase) }
        var seen: [String: Int] = [:]
        for payment in statement.payments + statement.paymentsNotCounted {
            let same = key(payment.date, payment.total)
            let number = seen[same, default: 0]
            seen[same] = number + 1
            let answer: ImportAnswer = switch payment.minorHead {
            case .other: .somethingElse
            case .advanceTax, .selfAssessment:
                isThisYears(payment, statement) ? .advanceTax : .lastYearsReturn
            }
            challans.append(challan(payment.date, payment.total, answer, question: questionID(same, number)))
        }
        return challans
    }

    private static func questionID(_ same: String, _ number: Int) -> ImportQuestion.ID { "challan:\(same):\(number)" }

    private static func isThisYears(_ payment: AnnualInformationStatement.Payment, _ statement: AnnualInformationStatement) -> Bool {
        payment.financialYear == statement.taxYear && !payment.mayBelongToPreviousYear
    }

    /// Each purchase deduction once per day and sum: the AIS may list one payment as a deduction and again as
    /// the challan it was deposited with.
    private static func propertyPurchases(_ statement: AnnualInformationStatement) -> [AnnualInformationStatement.PropertyTax] {
        var seen = Set<String>()
        return statement.propertyTax.filter { $0.side == .paidByOwner && seen.insert(key($0.date, $0.tax)).inserted }
    }

    /// One payment per side and sum, however many ways it is listed, never the two lists added together.
    private static func propertyOnce(_ statement: AnnualInformationStatement) -> [AnnualInformationStatement.PropertyTax] {
        var result: [AnnualInformationStatement.PropertyTax] = []
        for side in [AnnualInformationStatement.PropertyTax.Side.paidByOwner, .deductedFromOwner] {
            let listed = statement.propertyTax.filter { $0.side == side }
            var challans = listed.filter { $0.reportedIn == .challan }
            var extra: [AnnualInformationStatement.PropertyTax] = []
            var unmatched = challans
            for deduction in listed where deduction.reportedIn == .deduction {
                if let match = unmatched.firstIndex(where: { abs($0.tax - deduction.tax) < 0.5 }) {
                    unmatched.remove(at: match)
                } else {
                    extra.append(deduction)
                }
            }
            challans += extra
            result += challans
        }
        return result
    }

    static func ais(_ statement: AnnualInformationStatement, _ context: Context) -> Draft {
        let record = context.record, year = statement.taxYear
        var draft = Draft(.annualInformationStatement, id: "annualInformationStatement:\(year)",
                          title: "Annual Information Statement, \(year)", periodFrom: TaxYearSpan.start(year),
                          importedOn: context.importedOn)

        for salary in statement.salary {
            draft.check("Salary from \(salary.source) in the Annual Information Statement", salary.amount,
                        "Salary is taken from the payroll statement and payslips, so this is only a check.")
        }
        if statement.salary.count > 1 {
            draft.check("More than one employer", nil,
                        "Check that the payroll statement includes the pay from your earlier employer.", warning: true)
        }

        // The AIS gives interest for the year with no date: it is put on the year's last day.
        let yearEnd = TaxYearSpan.end(year) ?? context.importedOn
        for (amounts, kind, words) in [(statement.savingsInterest, TaxLineKind.savingsInterest, "savings interest"),
                                       (statement.depositInterest, .depositInterest, "deposit interest"),
                                       (statement.otherInterest, .otherInterest, "interest")] {
            for interest in amounts {
                let payer = payerKey(interest.source)
                if let bank = bankNamed(payer), hasStatement(of: bank, record) {
                    let here = statementInterest(bank, kind, record)
                    let more = interest.amount > here + 1
                    draft.check("\(bank.title) \(words) in the Annual Information Statement", interest.amount, more
                        ? "This is more than the \(bank.title) statements show (\(rupees(here))), which are what is counted. "
                            + "Check that every \(bank.title) account and deposit statement is added."
                        : "Counted from the \(bank.title) statement instead, so this is only a check.", warning: more)
                    continue
                }
                let id = "\(aisInterest)\(kind.rawValue):\(payer)"
                let entry = TaxDatedAmount(date: interest.date ?? yearEnd, amount: interest.amount)
                // Two spellings of one payer are one line.
                if let index = draft.fixed.lines.firstIndex(where: { $0.id == id }) {
                    draft.fixed.lines[index].entries.append(entry)
                } else {
                    draft.fixed.lines.append(TaxIncomeLine(id: id, kind: kind, label: "\(interest.source) \(words)",
                                                           entries: [entry], source: draft.source))
                }
            }
        }
        // It restates the year, so a payer it no longer lists comes out.
        let listed = Set(draft.fixed.lines.map(\.id))
        draft.fixed.removedLineIDs = record.lines.filter {
            $0.id.hasPrefix(aisInterest) && $0.source.kind == .document(.annualInformationStatement) && !listed.contains($0.id)
        }.map(\.id)

        let dividends = statement.dividends.reduce(0) { $0 + $1.amount }
        if dividends > 0 {
            let counted = countedDividends(record), more = dividends > counted + 1
            draft.check("Dividends in the Annual Information Statement", dividends, more
                ? "This is more than the broker reports count (\(rupees(counted))). Add the missing report or enter the "
                    + "difference by hand."
                : "Dividends are counted from the broker reports, so this is only a check.", warning: more)
        }
        let deducted = (statement.dividends + statement.otherDeductions).filter { deduction in
            // IndusInd's own statement already gives what it kept back.
            !(bankNamed(payerKey(deduction.source)) == .indusInd && hasStatement(of: .indusInd, record))
        }.reduce(0) { $0 + $1.taxDeducted }
        if deducted > 0 {
            draft.check("Tax already deducted on dividends or interest", deducted,
                        "Hub does not count this from the Annual Information Statement. Add it by hand to count it.",
                        warning: true)
        }

        for property in propertyOnce(statement) {
            switch property.side {
            case .paidByOwner:
                draft.check("Tax you deducted on a property purchase", property.tax,
                            "It counts towards the seller's tax, not yours, so it is never counted.")
            case .deductedFromOwner:
                draft.check("Tax a buyer deducted from you", property.tax,
                            "A gain on selling property is not part of this estimate, so this tax is not counted either.",
                            warning: true)
            }
        }
        challans(statement, context, &draft)
        if statement.paymentParts == 0 {
            draft.check("Tax payments", nil,
                        "This Annual Information Statement has no list of tax payments, so none were looked for.")
        }
        return draft
    }

    private static func challans(_ statement: AnnualInformationStatement, _ context: Context, _ draft: inout Draft) {
        let record = context.record
        // Tax deducted on a purchase is the seller's credit: one counted earlier as the owner's comes out.
        var taken = Set<String>()
        for purchase in propertyPurchases(statement) {
            draft.fixed.debitNotes.append(TaxDebitNote(date: purchase.date, amount: purchase.tax, answer: .propertyPurchase,
                                                       byOwner: false))
            if let wrong = record.payments.first(where: {
                $0.source.kind != .manual && isChallan($0, date: purchase.date, amount: purchase.tax) && !taken.contains($0.id)
                    && (!TaxDebitID.namesAccount($0.id) || record.challanCanBe($0.id, date: $0.date, amount: $0.amount))
            }) {
                taken.insert(wrong.id)
                draft.fixed.removedPaymentIDs.append(wrong.id)
            }
        }

        var seen: [String: Int] = [:]
        for challan in statement.payments + statement.paymentsNotCounted {
            let label = "Tax paid on \(day(challan.date))"
            let same = key(challan.date, challan.total)
            let number = seen[same, default: 0]
            seen[same] = number + 1
            let said = record.ownerNoteForChallan(date: challan.date, amount: challan.total)
            let kind: TaxPaymentKind
            switch challan.minorHead {
            case .advanceTax: kind = .advanceTax
            case .selfAssessment: kind = .selfAssessment
            case .other:
                draft.check(label, challan.total, "It is not advance tax or self-assessment tax, so it is not counted.")
                draft.fixed.debitNotes.append(TaxDebitNote(date: challan.date, amount: challan.total, answer: .somethingElse,
                                                           byOwner: false))
                continue
            }
            if isThisYears(challan, statement) {
                draft.fixed.payments.append(TaxPayment(id: "annualInformationStatement:challan:\(same)", kind: kind,
                                                       date: challan.date, amount: challan.total, source: draft.source))
                if let said, said.answer != .advanceTax {
                    draft.check(label, challan.total, "You had said this was something else, but the Annual Information "
                                + "Statement lists it as tax for this year, so it is counted.", warning: true)
                    draft.fixed.debitNotes.append(TaxDebitNote(date: challan.date, amount: challan.total, answer: .advanceTax,
                                                               byOwner: false))
                }
                continue
            }
            draft.check(label, challan.total, challan.financialYear == statement.taxYear
                ? "Paid between April and July with a return, so it is usually tax for the year before. It is not counted "
                    + "unless you say it was for this year."
                : "The Annual Information Statement files this under tax year \(challan.financialYear), so it is not "
                    + "counted unless you say it was for this year.")
            // A payment outside the year could not be counted whatever the answer.
            guard TaxYearSpan.contains(challan.date, year: record.year),
                  !record.payments.contains(where: {
                      $0.source.kind == .manual && isChallan($0, date: challan.date, amount: challan.total)
                  }) else { continue }
            draft.ask(questionID(same, number), challan.date, challan.total,
                      answer: said?.answer ?? .lastYearsReturn, byOwner: said != nil)
        }
    }

    // MARK: Brokers

    static func groww(_ gains: GrowwCapitalGains, _ context: Context) -> Draft {
        let record = context.record, prefix = "brokerGains:groww:"
        var draft = Draft(.brokerGains, id: "brokerGains:groww",
                          title: "Groww capital gains, \(day(gains.periodFrom)) to \(day(gains.periodTo))",
                          periodFrom: gains.periodFrom, periodTo: gains.periodTo, importedOn: context.importedOn)
        let held = record.lines.filter { $0.id.hasPrefix(prefix) && $0.source.kind != .manual }
        if held.contains(where: { ($0.through ?? "") > gains.periodTo }) {
            draft.fixed.keepsDocument = false
            draft.check("Groww report to \(day(gains.periodTo))", nil,
                        "A newer Groww report is already in, so this one changes nothing.")
            return draft
        }

        func add(_ suffix: String, _ kind: TaxLineKind, _ label: String, _ sales: [BankDatedAmount], note: String? = nil) {
            guard !sales.isEmpty else { return }
            draft.fixed.lines.append(TaxIncomeLine(
                id: prefix + suffix, kind: kind, label: label,
                entries: sales.map { TaxDatedAmount(date: $0.date, amount: $0.amount) }, through: gains.periodTo,
                source: draft.source, note: note))
        }
        func sales(_ instruments: [BrokerInstrumentGain], _ side: BrokerInstrumentClass) -> [BankDatedAmount] {
            instruments.filter { $0.instrumentClass == side }.flatMap(\.sales)
        }
        add("equityShortTerm", .equityShortTerm, "Groww short-term equity gains",
            sales(gains.shortTerm + gains.buybackShortTerm, .equity))
        add("equityLongTerm", .equityLongTerm, "Groww long-term equity gains",
            sales(gains.longTerm + gains.buybackLongTerm, .equity))
        add("otherShortTerm", .otherGains, "Groww other short-term gains", sales(gains.shortTerm, .other))
        add("otherLongTerm", .otherLongTerm, "Groww other long-term gains", sales(gains.longTerm, .other))

        // Intraday results are business income, which is out of scope: a gain is counted at slab rates, and a
        // loss, which may not be set against other income, is not.
        let intraday = gains.intraday.reduce(0) { $0 + $1.amount }
        if intraday > 0 {
            add("intraday", .other, "Groww intraday trading", gains.intraday, note: "Business income, counted at slab rates")
        } else if intraday < 0 {
            draft.check("Loss on intraday trades", intraday,
                        "A loss from intraday trading cannot be set against other income, so it is not counted.")
        }
        if gains.dividends != 0 {
            // The report gives no dates for dividends: they are put on its last day.
            add("dividends", .dividend, "Groww dividends", [BankDatedAmount(date: gains.periodTo, amount: gains.dividends)])
        }
        // A report from 1 April restates the year, so a class it no longer has comes out.
        if gains.periodFrom <= (TaxYearSpan.start(record.year) ?? "") {
            let listed = Set(draft.fixed.lines.map(\.id))
            draft.fixed.removedLineIDs = held.map(\.id).filter { !listed.contains($0) }
        }
        return draft
    }

    static func indmoney(_ report: INDmoneyTaxReport, _ context: Context) -> Draft {
        let record = context.record, prefix = "consolidatedTaxReport:indmoney:"
        let start = TaxYearSpan.start(record.year) ?? context.importedOn
        // The report gives totals with no date: it can hold nothing later than the day it is imported.
        let asOf = min(max(context.importedOn, start), TaxYearSpan.end(record.year) ?? context.importedOn)
        var draft = Draft(.consolidatedTaxReport, id: "consolidatedTaxReport:indmoney",
                          title: "INDmoney tax report, \(report.taxYear)", periodFrom: start, periodTo: asOf,
                          importedOn: context.importedOn)

        func add(_ suffix: String, _ kind: TaxLineKind, _ label: String, _ entries: [TaxDatedAmount]) {
            guard entries.contains(where: { $0.amount != 0 }) else { return }
            draft.fixed.lines.append(TaxIncomeLine(id: prefix + suffix, kind: kind, label: label, entries: entries,
                                                   through: asOf, source: draft.source))
        }
        func total(_ amount: Double) -> [TaxDatedAmount] { [TaxDatedAmount(date: asOf, amount: amount)] }
        add("equityShortTerm", .equityShortTerm, "INDmoney short-term equity gains", total(report.equityShortTerm))
        add("equityLongTerm", .equityLongTerm, "INDmoney long-term equity gains", total(report.equityLongTerm))
        add("otherShortTerm", .otherGains, "INDmoney other short-term gains", total(report.otherShortTerm))
        add("otherLongTerm", .otherLongTerm, "INDmoney other long-term gains", total(report.otherLongTerm))
        add("dividends", .dividend, "INDmoney Indian dividends", total(report.indianDividends))
        add("foreignDividends", .foreignDividend, "INDmoney US dividends",
            report.usDividends.map { TaxDatedAmount(date: $0.date, amount: $0.amount) })

        for tax in report.usTaxWithheld where TaxYearSpan.contains(tax.date, year: record.year) {
            // A payment cannot be below nothing, and netting it off would guess which one it reverses.
            guard tax.amount > 0 else {
                draft.check("Tax given back abroad on \(day(tax.date))", tax.amount,
                            "Reduce the tax withheld abroad by this much by hand.", warning: true)
                continue
            }
            draft.fixed.payments.append(TaxPayment(
                id: "\(prefix)foreignTax:\(key(tax.date, tax.amount))", kind: .foreignTax, date: tax.date,
                amount: tax.amount, source: draft.source, note: "Tax withheld in the US on dividends"))
        }
        let listed = Set(draft.fixed.lines.map(\.id))
        draft.fixed.removedLineIDs = record.lines.filter {
            $0.id.hasPrefix(prefix) && $0.source.kind != .manual && !listed.contains($0.id)
        }.map(\.id)
        return draft
    }
}

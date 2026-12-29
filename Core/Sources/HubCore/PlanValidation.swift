import Foundation

public enum PlanValidation {
    public static func validate(_ plan: PlanData) throws {
        guard plan.schemaVersion == PlanData.currentSchemaVersion else { throw FinanceError.invalidInput("schemaVersion") }
        try date(plan.asOf, "asOf", required: false)
        try date(plan.meetingDate, "meetingDate", required: false)
        try url(plan.mapURL, "mapURL")
        // Zero is not entered, the same as for the price below.
        try amount(plan.advertisedPlotSqFt, "advertisedPlotSqFt")
        try amount(plan.approvedPlotSqM, "approvedPlotSqM")
        try optionalAmount(plan.negotiationTarget, "negotiationTarget")
        try optionalAmount(plan.maximumOffer, "maximumOffer")
        try inputs(plan.inputs)
        if let finance = plan.financeWorkspace { try HubValidation.validate(finance) }
        if let health = plan.healthWorkspace { try HealthEngine.validate(health) }
        if let home = plan.homeStatus { try homeStatus(home) }
        if let shopping = plan.moveIn { try moveIn(shopping) }
        if let cover = plan.insurance { try insurance(cover) }

        var ids = Set<String>()
        func unique(_ id: String, _ field: String) throws {
            guard !id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, ids.insert(id).inserted else {
                throw FinanceError.invalidInput(field)
            }
        }
        for bank in plan.banks {
            try unique(bank.id, "bank.id")
            try optionalPercent(bank.rate, "bank.rate")
            try optionalPercent(bank.offsetRate, "bank.offsetRate")
            try date(bank.quotedOn, "bank.quotedOn", required: false)
            for link in bank.sourceURLs { try url(link, "bank.sourceURLs") }
        }
        for item in plan.evidence {
            try unique(item.id, "evidence.id")
            try date(item.asOf, "evidence.asOf", required: false)
            if let link = item.url { try url(link, "evidence.url") }
        }
        for holding in plan.holdings {
            try unique(holding.id, "holding.id")
            try amount(holding.value, "holding.value")
            try optionalAmount(holding.invested, "holding.invested")
            try date(holding.asOf, "holding.asOf", required: false)
            try date(holding.availableOn ?? "", "holding.availableOn", required: false)
        }
        for lot in plan.lots {
            try unique(lot.id, "lot.id")
            guard !lot.instrument.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw FinanceError.invalidInput("lot.instrument")
            }
            try date(lot.acquiredOn, "lot.acquiredOn", required: true)
            try amount(lot.units, "lot.units", positive: true)
            try amount(lot.unitCost, "lot.unitCost")
            try percent(lot.exitLoadPercent, "lot.exitLoadPercent")
            try optionalPercent(lot.sttPercent, "lot.sttPercent")
            if lot.taxClass == .equityOriented, lot.sttPercent == nil {
                throw FinanceError.invalidInput("lot.sttPercent")
            }
            guard lot.exitLoadDays >= 0 else { throw FinanceError.invalidInput("lot.exitLoadDays") }
        }
        for task in plan.tasks {
            try unique(task.id, "task.id")
            try date(task.dueDate, "task.dueDate", required: false)
            if let link = task.link {
                // A link is only kept to be opened, so an empty or non-https one is an error, not "absent".
                guard !link.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    throw FinanceError.invalidInput("task.link.title")
                }
                guard !link.url.isEmpty else { throw FinanceError.invalidInput("task.link.url") }
                try url(link.url, "task.link.url")
            }
            if let check = task.liveCheck { try liveCheck(check) }
        }
        for snag in plan.snags {
            try unique(snag.id, "snag.id")
            try date(snag.dueDate, "snag.dueDate", required: false)
        }
        if let preparation = plan.meetingPreparation {
            var referenceIDs = Set<String>()
            for reference in preparation.referenceBrief + preparation.lenderRouteNotes + preparation.liquidityTokenGuidance + preparation.agreementAnnexureDraft {
                guard !reference.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                      referenceIDs.insert(reference.id).inserted else { throw FinanceError.invalidInput("meetingPreparation.reference.id") }
                try date(reference.asOf, "meetingPreparation.reference.asOf", required: true)
                if let link = reference.url { try url(link, "meetingPreparation.reference.url") }
            }
            var recommendedIDs = Set<String>()
            for snag in preparation.recommendedSnags {
                guard !snag.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                      recommendedIDs.insert(snag.id).inserted else { throw FinanceError.invalidInput("meetingPreparation.recommendedSnags.id") }
                try date(snag.dueDate, "meetingPreparation.recommendedSnags.dueDate", required: false)
            }
        }
        for item in plan.furniture {
            try unique(item.id, "furniture.id")
            try optionalAmount(item.agreedValue, "furniture.agreedValue")
        }
        for payment in plan.payments {
            try unique(payment.id, "payment.id")
            try date(payment.date, "payment.date", required: false)
            try amount(payment.grossAmount, "payment.grossAmount")
            try amount(payment.tdsWithheld, "payment.tdsWithheld")
            guard payment.tdsWithheld <= payment.grossAmount else {
                throw FinanceError.invalidInput("payment.tdsWithheld")
            }
        }
        if let workspace = plan.decisionWorkspace {
            try DecisionEngine.validate(workspace, banks: plan.banks)
        }
    }

    /// Ids are unique within each list, not across them: a phase and a stage may share a word.
    /// A date is a real YYYY-MM-DD or absent; an empty string is not "absent" here.
    private static func homeStatus(_ home: HomeStatus) throws {
        try date(home.asOf, "homeStatus.asOf", required: true)
        func uniqueIDs(_ ids: [String], _ name: String) throws {
            var seen = Set<String>()
            for id in ids {
                guard !id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, seen.insert(id).inserted else {
                    throw FinanceError.invalidInput(name)
                }
            }
        }
        func optionalDate(_ text: String?, _ name: String) throws {
            if let text { try date(text, name, required: true) }
        }
        try uniqueIDs(home.phases.map(\.id), "homeStatus.phase.id")
        for phase in home.phases { try optionalDate(phase.date, "homeStatus.phase.date") }
        try uniqueIDs(home.ownership.map(\.id), "homeStatus.ownership.id")
        try uniqueIDs(home.documents.map(\.id), "homeStatus.document.id")
        for document in home.documents {
            try optionalDate(document.date, "homeStatus.document.date")
            if let file = document.bundledFile, !HomeDocument.isValidBundledFile(file) {
                throw FinanceError.invalidInput("homeStatus.document.bundledFile")
            }
        }
        try uniqueIDs(home.questions.map(\.id), "homeStatus.question.id")
        for question in home.questions { try optionalDate(question.dueDate, "homeStatus.question.dueDate") }
        if let loan = home.loan {
            try date(loan.sanctionedOn, "homeStatus.loan.sanctionedOn", required: true)
            try date(loan.firstEMIDate, "homeStatus.loan.firstEMIDate", required: true)
            try optionalDate(loan.sanctionValidUntil, "homeStatus.loan.sanctionValidUntil")
            try amount(loan.sanctionedAmount, "homeStatus.loan.sanctionedAmount")
            try percent(loan.annualRate, "homeStatus.loan.annualRate")
            try optionalPercent(loan.apr, "homeStatus.loan.apr")
            try amount(loan.emi, "homeStatus.loan.emi")
            guard (1...1200).contains(loan.tenureMonths) else { throw FinanceError.invalidInput("homeStatus.loan.tenureMonths") }
            guard (0...1200).contains(loan.moratoriumMonths) else { throw FinanceError.invalidInput("homeStatus.loan.moratoriumMonths") }
            try uniqueIDs(loan.draws.map(\.id), "homeStatus.draw.id")
            if let account = loan.account { try loanAccount(account) }
            try optionalDate(loan.rateCheckedOn, "homeStatus.loan.rateCheckedOn")
            if let changes = loan.rateChanges { try rateChanges(changes, sanctionedOn: loan.sanctionedOn) }
            if let link = loan.rateLink { try rateLink(link) }
            for draw in loan.draws {
                try date(draw.plannedDate, "homeStatus.draw.plannedDate", required: true)
                try optionalDate(draw.drawnOn, "homeStatus.draw.drawnOn")
                try amount(draw.amount, "homeStatus.draw.amount")
            }
        }
        if let construction = home.construction {
            try date(construction.agreementDate, "homeStatus.construction.agreementDate", required: true)
            try optionalDate(construction.targetDate, "homeStatus.construction.targetDate")
            try optionalDate(construction.lastProgressDate, "homeStatus.construction.lastProgressDate")
            try amount(construction.contractAmount, "homeStatus.construction.contractAmount")
            try uniqueIDs(construction.stages.map(\.id), "homeStatus.stage.id")
            for stage in construction.stages { try amount(stage.amount, "homeStatus.stage.amount") }
        }
    }

    private static func insurance(_ plan: InsurancePlan) throws {
        func uniqueIDs(_ ids: [String], _ name: String) throws {
            guard Set(ids).count == ids.count, !ids.contains(where: { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })
            else { throw FinanceError.invalidInput(name) }
        }
        try uniqueIDs(plan.covers.map(\.id), "insurance.covers.id")
        for cover in plan.covers {
            try optionalAmount(cover.coverAmount, "insurance.covers.coverAmount")
            try optionalAmount(cover.yearlyPremium, "insurance.covers.yearlyPremium")
            try date(cover.dueDate, "insurance.covers.dueDate", required: false)
        }
        try uniqueIDs(plan.quotes.map(\.id), "insurance.quotes.id")
        // A quote no cover holds is shown nowhere, and two choices for one cover would both read "Chosen".
        let covers = Set(plan.covers.map(\.id))
        guard plan.quotes.allSatisfy({ covers.contains($0.coverID) }) else {
            throw FinanceError.invalidInput("insurance.quotes.coverID")
        }
        let chosen = plan.quotes.filter(\.chosen).map(\.coverID)
        guard Set(chosen).count == chosen.count else { throw FinanceError.invalidInput("insurance.quotes.chosen") }
        for quote in plan.quotes {
            try optionalAmount(quote.coverAmount, "insurance.quotes.coverAmount")
            try optionalAmount(quote.yearlyPremium, "insurance.quotes.yearlyPremium")
            try optionalPercent(quote.copayPercent, "insurance.quotes.copayPercent")
            try optionalPercent(quote.claimRatioPercent, "insurance.quotes.claimRatioPercent")
            if let months = quote.existingIllnessWaitMonths, !(0...1200).contains(months) {
                throw FinanceError.invalidInput("insurance.quotes.existingIllnessWaitMonths")
            }
            if let age = quote.coverUntilAge, !(0...150).contains(age) {
                throw FinanceError.invalidInput("insurance.quotes.coverUntilAge")
            }
            try date(quote.asOf, "insurance.quotes.asOf", required: false)
        }
        if let call = plan.advisorCall {
            try date(call.date, "insurance.advisorCall.date", required: false)
            guard call.time.isEmpty || call.time.wholeMatch(of: /([01][0-9]|2[0-3]):[0-5][0-9]/) != nil else {
                throw FinanceError.invalidInput("insurance.advisorCall.time")
            }
        }
    }

    /// Item ids are unique in the list and option ids within their item; a chosen option must be
    /// one of the item's own. Prices and budgets are unknown or at least zero, links https.
    private static func moveIn(_ plan: MoveInPlan) throws {
        let month = plan.month.split(separator: "-", omittingEmptySubsequences: false)
        guard plan.month.count == 7, month.count == 2, month[0].count == 4, month[1].count == 2,
              let year = Int(month[0]), let number = Int(month[1]), (1900...2100).contains(year), (1...12).contains(number),
              plan.month.allSatisfy({ $0.isASCII && ($0.isNumber || $0 == "-") }) else {
            throw FinanceError.invalidInput("moveIn.month")
        }
        var itemIDs = Set<String>()
        for item in plan.items {
            guard !item.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, itemIDs.insert(item.id).inserted else {
                throw FinanceError.invalidInput("moveIn.item.id")
            }
            try optionalAmount(item.budgetINR, "moveIn.item.budgetINR")
            try optionalAmount(item.priceINR, "moveIn.item.priceINR")
            var optionIDs = Set<String>()
            for option in item.options {
                guard !option.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, optionIDs.insert(option.id).inserted else {
                    throw FinanceError.invalidInput("moveIn.option.id")
                }
                try optionalAmount(option.priceINR, "moveIn.option.priceINR")
                if let link = option.url { try url(link, "moveIn.option.url") }
                if let day = option.checkedOn { try date(day, "moveIn.option.checkedOn", required: true) }
                if let source = option.source { try aiSource(source, "moveIn.option.source") }
            }
            if let chosen = item.chosenOptionID, !optionIDs.contains(chosen) {
                throw FinanceError.invalidInput("moveIn.item.chosenOptionID")
            }
            if let needs = item.needs, needs.count > MoveInPlan.needsLimit { throw FinanceError.invalidInput("moveIn.item.needs") }
            if let research = item.research {
                if let day = research.on { try date(day, "moveIn.item.research.on", required: true) }
                if let source = research.source { try aiSource(source, "moveIn.item.research.source") }
                if let note = research.note, note.count > MoveInResearch.noteLimit {
                    throw FinanceError.invalidInput("moveIn.item.research.note")
                }
                // One is added after each failed run, so an Int.max from a file would overflow.
                guard (0...1_000_000).contains(research.failures) else { throw FinanceError.invalidInput("moveIn.item.research.failures") }
            }
            if let seenAt = item.seenAt, seenAt < 0 { throw FinanceError.invalidInput("moveIn.item.seenAt") }
            if let note = item.houseNote, note.count > MoveInItem.houseNoteLimit {
                throw FinanceError.invalidInput("moveIn.item.houseNote")
            }
        }
        if let video = plan.walkthrough { try walkthrough(video) }
    }

    /// The file is a plain video name, the day parses, rooms have unique ids and names and run in
    /// video order. A room's item id with no item is fine: items are deleted, and readers skip it.
    private static func walkthrough(_ walkthrough: HouseWalkthrough) throws {
        guard HouseWalkthrough.isValidFile(walkthrough.file) else { throw FinanceError.invalidInput("moveIn.walkthrough.file") }
        try date(walkthrough.recordedOn, "moveIn.walkthrough.recordedOn", required: true)
        if let note = walkthrough.note, note.count > HouseWalkthrough.noteLimit {
            throw FinanceError.invalidInput("moveIn.walkthrough.note")
        }
        guard walkthrough.rooms.count <= HouseWalkthrough.maxRooms else { throw FinanceError.invalidInput("moveIn.walkthrough.rooms") }
        var ids = Set<String>()
        var previous = 0
        for room in walkthrough.rooms {
            guard !room.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, ids.insert(room.id).inserted else {
                throw FinanceError.invalidInput("moveIn.walkthrough.room.id")
            }
            guard !room.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, room.name.count <= HouseWalkthrough.nameLimit else {
                throw FinanceError.invalidInput("moveIn.walkthrough.room.name")
            }
            guard room.startSeconds >= previous else { throw FinanceError.invalidInput("moveIn.walkthrough.room.startSeconds") }
            previous = room.startSeconds
            for (name, list) in [("present", room.present), ("missing", room.missing), ("itemIDs", room.itemIDs)] {
                guard list.count <= HouseWalkthrough.maxListEntries,
                      list.allSatisfy({ $0.count <= HouseWalkthrough.entryLimit }) else {
                    throw FinanceError.invalidInput("moveIn.walkthrough.room.\(name)")
                }
            }
        }
    }

    /// One live check on its own, for the app to test an answer before writing it: a plan that fails
    /// validation is not saved at all, so a bad answer must be refused rather than stored.
    public static func validate(liveCheck check: TaskLiveCheck) throws {
        try liveCheck(check)
    }

    /// The reference is sent to an outside page, so it is checked strictly; times are ISO 8601
    /// date-times and the portal's dates are YYYY-MM-DD once read. Text is the portal's own words,
    /// only bounded in characters and in bytes.
    private static func liveCheck(_ check: TaskLiveCheck) throws {
        // A later build's kind is kept as written and never sent or shown here, and its rules are
        // that build's; judging it by these would stop an older build saving a newer plan.
        guard check.kind.isSupported else { return }
        guard TaskLiveCheck.isValidReference(check.reference) else { throw FinanceError.invalidInput("task.liveCheck.reference") }
        if check.kind == .mpBhulekhOwnerRecord {
            guard let query = check.landRecord else { throw FinanceError.invalidInput("task.liveCheck.landRecord") }
            try landRecord(query)
        }
        if let changed = check.changedAt, TaskLiveCheck.date(changed) == nil {
            throw FinanceError.invalidInput("task.liveCheck.changedAt")
        }
        guard let result = check.lastResult else { return }
        let prefix = "task.liveCheck.lastResult."
        guard TaskLiveCheck.date(result.checkedAt) != nil else { throw FinanceError.invalidInput(prefix + "checkedAt") }
        guard !result.status.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw FinanceError.invalidInput(prefix + "status")
        }
        let texts: [(String, String?)] = [("status", result.status), ("stage", result.stage), ("caseNumber", result.caseNumber),
                                          ("court", result.court), ("patwariReport", result.patwariReport),
                                          ("noticeServed", result.noticeServed), ("ownerShare", result.ownerShare),
                                          ("area", result.area), ("landUse", result.landUse)]
        for (name, text) in texts where !TaskLiveCheckResult.fits(text ?? "") {
            throw FinanceError.invalidInput(prefix + name)
        }
        let days: [(String, String?)] = [("filedOn", result.filedOn), ("orderDate", result.orderDate),
                                         ("patwariReportDate", result.patwariReportDate), ("noticeDate", result.noticeDate)]
        for (name, day) in days {
            if let day { try date(day, prefix + name, required: true) }
        }
        if let count = result.ownerCount, !(0...100_000).contains(count) { throw FinanceError.invalidInput(prefix + "ownerCount") }
        if let digest = result.recordDigest,
           !(digest.count == 16 && digest.allSatisfy({ $0.isASCII && ($0.isNumber || ("a"..."f").contains($0)) })) {
            throw FinanceError.invalidInput(prefix + "recordDigest")
        }
    }

    /// The query is sent to an outside portal, so its numbers and ids are checked as strictly as a
    /// reference; the place is only shown.
    private static func landRecord(_ query: LandRecordQuery) throws {
        let prefix = "task.liveCheck.landRecord."
        guard query.villageID > 0 else { throw FinanceError.invalidInput(prefix + "villageID") }
        if let place = query.place, place.count > LandRecordQuery.placeLimit { throw FinanceError.invalidInput(prefix + "place") }
        guard LandRecordQuery.surveyRange.contains(query.surveys.count) else { throw FinanceError.invalidInput(prefix + "surveys") }
        for survey in query.surveys {
            guard LandRecordQuery.isValidSurveyNo(survey.surveyNo) else { throw FinanceError.invalidInput(prefix + "surveys.surveyNo") }
            if let parcel = survey.parcelID, !LandRecordQuery.isValidParcelID(parcel) {
                throw FinanceError.invalidInput(prefix + "surveys.parcelID")
            }
        }
        guard LandRecordQuery.lookForRange.contains(query.lookFor.count) else { throw FinanceError.invalidInput(prefix + "lookFor") }
        for name in query.lookFor {
            // A spelling that reduces to nothing would match every owner (LandNameMatch).
            guard LandRecordQuery.lookForLength.contains(name.unicodeScalars.count), !LandNameMatch.normalised(name).isEmpty else {
                throw FinanceError.invalidInput(prefix + "lookFor")
            }
        }
    }

    /// A provider name as the app writes it (`HubAIProvider` raw values): 1 to 40 ASCII letters or
    /// digits. Not a fixed list, so a provider added later does not make saved plans invalid.
    private static func aiSource(_ text: String, _ name: String) throws {
        guard (1...40).contains(text.count), text.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else {
            throw FinanceError.invalidInput(name)
        }
    }

    /// Saved in order, one per day, none before the sanction: the schedule reads the rate in force
    /// on a day as the last change on or before it, which needs an unambiguous order.
    private static func rateChanges(_ changes: [HomeLoanRateChange], sanctionedOn: String) throws {
        var ids = Set<String>()
        var previous: String?
        for change in changes {
            guard !change.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, ids.insert(change.id).inserted else {
                throw FinanceError.invalidInput("homeStatus.loan.rateChanges.id")
            }
            try date(change.effectiveFrom, "homeStatus.loan.rateChanges.effectiveFrom", required: true)
            // YYYY-MM-DD compares in date order once both are valid.
            guard change.effectiveFrom >= sanctionedOn, previous.map({ change.effectiveFrom > $0 }) ?? true else {
                throw FinanceError.invalidInput("homeStatus.loan.rateChanges.effectiveFrom")
            }
            try percent(change.annualRate, "homeStatus.loan.rateChanges.annualRate")
            previous = change.effectiveFrom
        }
    }

    private static func rateLink(_ link: HomeLoanRateLink) throws {
        guard !link.benchmark.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              link.benchmark.count <= HomeLoanRateLink.benchmarkLimit else {
            throw FinanceError.invalidInput("homeStatus.loan.rateLink.benchmark")
        }
        guard HomeLoanRateLink.spreadRange.contains(link.spreadOverRepo) else {
            throw FinanceError.invalidInput("homeStatus.loan.rateLink.spreadOverRepo")
        }
        guard (1...HomeLoanRateLink.sourceLimit).contains(link.sources.count),
              link.sources.allSatisfy(HomeLoanRateLink.isUsableSource) else {
            throw FinanceError.invalidInput("homeStatus.loan.rateLink.sources")
        }
    }

    private static func loanAccount(_ account: HomeLoanAccount) throws {
        try date(account.asOf, "homeStatus.loan.account.asOf", required: true)
        try amount(account.outstanding, "homeStatus.loan.account.outstanding")
        var ids = Set<String>()
        for entry in account.interest {
            guard !entry.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, ids.insert(entry.id).inserted else {
                throw FinanceError.invalidInput("homeStatus.loan.account.interest.id")
            }
            try date(entry.appliedOn, "homeStatus.loan.account.interest.appliedOn", required: true)
            try amount(entry.amount, "homeStatus.loan.account.interest.amount")
            if let paid = entry.paidOn {
                try date(paid, "homeStatus.loan.account.interest.paidOn", required: true)
                // YYYY-MM-DD compares in date order once both are valid.
                guard paid >= entry.appliedOn else { throw FinanceError.invalidInput("homeStatus.loan.account.interest.paidOn") }
            }
        }
        var paymentIDs = Set<String>()
        for payment in account.payments ?? [] {
            guard !payment.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, paymentIDs.insert(payment.id).inserted else {
                throw FinanceError.invalidInput("homeStatus.loan.account.payments.id")
            }
            try date(payment.paidOn, "homeStatus.loan.account.payments.paidOn", required: true)
            try amount(payment.amount, "homeStatus.loan.account.payments.amount")
            try optionalAmount(payment.charges, "homeStatus.loan.account.payments.charges")
        }
        if let to = account.statementTo { try date(to, "homeStatus.loan.account.statementTo", required: true) }
        try optionalAmount(account.charges, "homeStatus.loan.account.charges")
    }

    private static func amount(_ value: Double, _ name: String, positive: Bool = false) throws {
        guard AmountLimit.holds(value), value >= 0, !positive || value > 0 else {
            throw FinanceError.invalidInput(name)
        }
    }

    private static func optionalAmount(_ value: Double?, _ name: String) throws {
        if let value { try amount(value, name) }
    }

    private static func percent(_ value: Double, _ name: String) throws {
        try amount(value, name)
        guard value <= 100 else { throw FinanceError.invalidInput(name) }
    }

    private static func optionalPercent(_ value: Double?, _ name: String) throws {
        if let value { try percent(value, name) }
    }

    private static func date(_ text: String, _ name: String, required: Bool) throws {
        if text.isEmpty, !required { return }
        guard text.count == 10, text[text.index(text.startIndex, offsetBy: 4)] == "-",
              text[text.index(text.startIndex, offsetBy: 7)] == "-" else {
            throw FinanceError.invalidInput(name)
        }
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)!
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.isLenient = false
        guard let parsed = formatter.date(from: text), formatter.string(from: parsed) == text,
              let year = formatter.calendar.dateComponents([.year], from: parsed).year,
              (1900...2100).contains(year) else { throw FinanceError.invalidInput(name) }
    }

    private static func url(_ text: String, _ name: String) throws {
        if text.isEmpty { return }
        guard !text.contains(where: { $0.isWhitespace || $0.isNewline }),
              let parts = URLComponents(string: text), parts.scheme?.lowercased() == "https",
              let host = parts.host, !host.isEmpty, parts.user == nil, parts.password == nil,
              let parsed = parts.url, parsed.host != nil else { throw FinanceError.invalidInput(name) }
    }

    private static func inputs(_ value: PurchaseInputs) throws {
        let required: [(String, Double)] = [
            ("inputs.price", value.price), ("inputs.requestedLoan", value.requestedLoan),
            ("inputs.bankCash", value.bankCash), ("inputs.cardDues", value.cardDues),
            ("inputs.confirmedAdditionalCash", value.confirmedAdditionalCash),
            ("inputs.confirmedNetRedemptions", value.confirmedNetRedemptions),
            ("inputs.monthlyNetIncome", value.monthlyNetIncome),
            ("inputs.offsetBalance", value.offsetBalance), ("inputs.annualOffsetFees", value.annualOffsetFees)
        ]
        for (name, number) in required { try amount(number, name) }
        let optional: [(String, Double?)] = [
            ("inputs.bankAcceptedCost", value.bankAcceptedCost), ("inputs.bankValuation", value.bankValuation),
            ("inputs.sanctionedLoan", value.sanctionedLoan), ("inputs.stampValue", value.stampValue),
            ("inputs.stampDuty", value.stampDuty), ("inputs.registrationFee", value.registrationFee),
            ("inputs.gst", value.gst), ("inputs.otherFees", value.otherFees),
            ("inputs.mortgageCharges", value.mortgageCharges), ("inputs.renovationBudget", value.renovationBudget),
            ("inputs.renovationLoan", value.renovationLoan), ("inputs.alreadyPaid", value.alreadyPaid),
            ("inputs.tokenRequested", value.tokenRequested), ("inputs.emergencyReserve", value.emergencyReserve),
            ("inputs.operatingReserve", value.operatingReserve), ("inputs.taxReserve", value.taxReserve),
            ("inputs.otherCommitted", value.otherCommitted), ("inputs.monthlySpending", value.monthlySpending),
            ("inputs.otherMonthlyEMIs", value.otherMonthlyEMIs), ("inputs.monthlySIPs", value.monthlySIPs)
        ]
        for (name, number) in optional { try optionalAmount(number, name) }
        if let surplus = value.expectedMonthlySurplus, !AmountLimit.holds(surplus) {
            throw FinanceError.invalidInput("inputs.expectedMonthlySurplus")
        }
        try percent(value.annualRate, "inputs.annualRate")
        try percent(value.offsetRate, "inputs.offsetRate")
        try percent(value.alternativeAfterTaxYield, "inputs.alternativeAfterTaxYield")
        try optionalPercent(value.renovationRate, "inputs.renovationRate")
        guard (1...100).contains(value.years) else { throw FinanceError.invalidInput("inputs.years") }
        if let years = value.renovationYears, !(1...100).contains(years) {
            throw FinanceError.invalidInput("inputs.renovationYears")
        }
        try date(value.closingDate, "inputs.closingDate", required: false)
    }
}

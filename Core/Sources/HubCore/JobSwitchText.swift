import Foundation

/// The words the job switch pages use, in Core so they are tested once.
public enum JobSwitchText {
    /// Whole rupees, as held money's rows show them.
    public static func rupees(_ value: Double) -> String { HeldMoneyText.rupees(value) }

    /// "₹32.5 lakh", how pay is spoken of in job postings.
    public static func lakh(_ value: Double) -> String {
        let number = (value / 100_000).formatted(.number.locale(Locale(identifier: "en_IN")).precision(.fractionLength(0...2)))
        return "₹\(number) lakh"
    }

    public static func status(_ status: JobLeadStatus) -> String {
        switch status {
        case .new: "New"
        case .shortlisted: "Shortlisted"
        case .applied: "Applied"
        case .interviewing: "Interviewing"
        case .offer: "Offer"
        case .rejected: "Rejected"
        case .skipped: "Skipped"
        }
    }

    public static func mode(_ mode: JobWorkMode) -> String {
        switch mode {
        case .remote: "Remote"
        case .hybrid: "Hybrid"
        case .office: "Office"
        case .unknown: "Work mode not stated"
        }
    }

    /// Nil when no payback date is kept: an amount with no date says nothing about when it is owed.
    public static func payback(_ current: JobCurrentPackage) -> String? {
        guard let until = current.paybackUntil else { return nil }
        let start = "A last working day on or before \(HeldMoneyText.date(until)) means "
        return start + (current.paybackAmount.map { "\(rupees($0)) is owed." } ?? "a payback is owed. Its amount is not set.")
    }
}

/// The brief the owner copies into the assistant. It states only what is set, and never what he earns now:
/// the assistant searches outside this phone and writes to recruiters' pages.
public enum JobSearchBrief {
    /// The one shape JobLeadParser reads back.
    static let answerFormat = "LEAD | company | role | pay | remote or hybrid or office | location | link | where found | one-line note"

    public static func text(profile: JobSearchProfile, current: JobCurrentPackage?, today: String) -> String {
        brief(profile: profile, current: current, today: today, recurring: false)
    }

    /// The same brief for an assistant that can run it on a schedule.
    public static func recurringText(profile: JobSearchProfile, current: JobCurrentPackage?, today: String) -> String {
        brief(profile: profile, current: current, today: today, recurring: true)
    }

    /// For a connected ledger: the assistant writes the roles into the sheet, so there is nothing to paste back.
    public static func ledgerText(profile: JobSearchProfile, current: JobCurrentPackage?, today: String, sheet: LedgerSheet?) -> String {
        brief(profile: profile, current: current, today: today, recurring: false, ledger: true, sheet: sheet)
    }

    public static func ledgerRecurringText(profile: JobSearchProfile, current: JobCurrentPackage?, today: String,
                                           sheet: LedgerSheet?) -> String {
        brief(profile: profile, current: current, today: today, recurring: true, ledger: true, sheet: sheet)
    }

    /// "the Google Sheet "name" (address)", or by its name alone when the script gave no address.
    static func naming(_ sheet: LedgerSheet?) -> String {
        let name = sheet?.name ?? "Hub ledger"
        guard let url = sheet?.url else { return "the Google Sheet named \"\(name)\" in my Drive" }
        return "the Google Sheet \"\(name)\" (\(url))"
    }

    private static func brief(profile: JobSearchProfile, current: JobCurrentPackage?, today: String, recurring: Bool,
                              ledger: Bool = false, sheet: LedgerSheet? = nil) -> String {
        var wanted: [String] = []
        func list(_ label: String, _ values: [String]) {
            if !values.isEmpty { wanted.append("\(label): \(values.joined(separator: ", ")).") }
        }
        list("Roles to look for", profile.roles)
        list("Skills", profile.skills)
        if let floor = profile.minFixedAnnual {
            wanted.append("Pay: at least \(JobSwitchText.lakh(floor)) a year of fixed cash.")
        }
        if let target = profile.targetFixedAnnual {
            wanted.append("I am aiming for \(JobSwitchText.lakh(target)) a year of fixed cash.")
        }
        if profile.minFixedAnnual != nil || profile.targetFixedAnnual != nil {
            wanted.append("Fixed cash is salary paid as money: leave out bonus, stock, joining bonus and the employer's PF and NPS. List a role that does not state its pay too.")
        }
        if profile.remotePreferred { wanted.append("I prefer remote roles.") }
        list("Acceptable cities for a role that needs me in an office", profile.officeCities)
        if let extra = profile.officeExtraAnnual {
            wanted.append("An office role must pay at least \(JobSwitchText.lakh(extra)) a year more fixed cash than a remote one.")
        }
        list("Leave out", profile.exclude)
        if let days = current?.noticeDays { wanted.append("My notice period is \(days == 1 ? "1 day" : "\(days) days").") }
        if let notes = profile.notes?.trimmingCharacters(in: .whitespacesAndNewlines), !notes.isEmpty {
            wanted.append("Also: \(notes)")
        }

        let ask = ledger ? "Find open roles for me and record them in my sheet." : "Find open roles for me and report them."
        var parts = ["Job search brief, \(HeldMoneyText.date(today)).\n\(ask)"]
        if !wanted.isEmpty { parts.append(wanted.joined(separator: "\n")) }
        parts.append("Search company career pages, job boards and my own email for messages from recruiters.")
        if ledger {
            parts.append("""
            Record the roles in \(naming(sheet)). Open it, read its Read me tab and follow those rules:
            - Add one row per role to the Leads tab, with Status new.
            - Write dates as text, yyyy-MM-dd.
            - The link identifies the row: before adding one, check the link is not already listed.
            - For a recruiter email with no posting, use the link to that email thread.
            - Never delete rows.
            """)
            parts.append("Do not apply to anything, do not reply to anyone and do not send anything.")
            if recurring { parts.append("Repeat this every weekday morning and only add roles not listed before.") }
        } else {
            parts.append("Do not apply to anything, do not reply to anyone and do not send anything. Only find and report.")
            if recurring { parts.append("Repeat this every weekday morning and only list roles not listed before.") }
            parts.append("""
            Answer with one line per role, exactly in the form below, with no other text on those lines, at most 15 lines. \
            Put - for anything you do not know. Every line needs the full https link to the posting; mention a role \
            without one outside these lines.
            \(answerFormat)
            """)
        }
        return parts.joined(separator: "\n\n")
    }
}

/// The second errand for an assistant, offered when a ledger is connected: say what is due, and put what it
/// finds in the Inbox for the owner to accept or decline.
public enum DailyCheckBrief {
    public static func text(today: String, sheet: LedgerSheet?, everyMorning: Bool) -> String {
        let heading = everyMorning ? "Daily check. Do this every morning." : "Daily check, \(HeldMoneyText.date(today))."
        return """
        \(heading)
        Open \(JobSearchBrief.naming(sheet)) and read its Read me tab.

        1. Read the Agenda tab and tell me what is due in the next three days.
        2. Look through my email and calendar for bills, due dates, renewals, deliveries and recruiter messages from the \
        last two days, and add one row each to the Inbox tab: Kind task, bill, date or note; Status new; Added by your \
        name; dates as text, yyyy-MM-dd. Do not add one that is already there.

        Do not pay, reply, send or change anything else.
        """
    }
}

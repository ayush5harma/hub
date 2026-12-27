import SwiftUI
import HubCore

/// A to-do's live status, read from the office's own page: where the application stands, when Hub
/// last looked, and a way to look again. Sits under the to-do's website in its editor.
struct TaskLiveStatusSection: View {
    let check: TaskLiveCheck
    let model: TaskLiveCheckModel
    /// Asks the screen that owns the check to run it, so it ends when that screen closes.
    let checkNow: () -> Void
    /// The same for a typed captcha and a new one (land record only).
    var codeAction: (LandCodeAction) -> Void = { _ in }

    var body: some View {
        let now = Date()
        Section {
            if let result = check.lastResult {
                if check.kind == .mpBhulekhOwnerRecord {
                    landRows(result, check: check)
                } else {
                    row("Status", result.plainStatus, id: "todo.live.status")
                    if let stage = result.plainStage { row("Stage", stage, id: "todo.live.stage") }
                    if let number = result.caseNumber { row("Case number", number, id: "todo.live.case") }
                    if let court = result.court {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Court").foregroundStyle(HubTheme.secondaryText)
                            Text(court).fixedSize(horizontal: false, vertical: true)
                        }
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("todo.live.court")
                    }
                    if let filed = result.filedOn { row("Applied on", HubFormat.date(filed), id: "todo.live.filed") }
                    if let order = result.orderDate { row("Order date", HubFormat.date(order), id: "todo.live.order") }
                    if let report = joined(result.patwariReport, result.patwariReportDate) {
                        row("Patwari report", report, id: "todo.live.patwari")
                    }
                    if let notice = joined(result.noticeServed, result.noticeDate) { row("Notice", notice, id: "todo.live.notice") }
                    if result.detailUnread == true {
                        Text(result.stage == nil
                             ? "The portal’s detailed view could not be read this time."
                             : "The portal’s detailed view could not be read this time, so the stage and the steps after it are from an earlier check.")
                            .font(HubType.footnote)
                            .foregroundStyle(HubTheme.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("todo.live.detailUnread")
                    }
                }
                if check.changedRecently(now: now), let changed = check.changedAt {
                    // Only the icon takes the area tint; the sentence keeps the primary text colour.
                    Label {
                        Text(check.kind == .mpBhulekhOwnerRecord
                             ? "The record changed since the previous check (\(TaskLiveCheckText.ago(changed, now: now)))"
                             : "Changed since the previous check (\(TaskLiveCheckText.ago(changed, now: now)))")
                    } icon: {
                        Image(systemName: "bell.badge").foregroundStyle(HubTheme.Area.home.tint)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("todo.live.changed")
                }
                if check.kind == .mpBhulekhOwnerRecord, !model.ownersNow.isEmpty { ownersNow }
                Text("Checked \(TaskLiveCheckText.ago(result.checkedAt, now: now))")
                    .font(HubType.footnote)
                    .foregroundStyle(HubTheme.secondaryText)
                    .accessibilityIdentifier("todo.live.checked")
            } else {
                Text("Not checked yet.")
                    .foregroundStyle(HubTheme.secondaryText)
                    .accessibilityIdentifier("todo.live.never")
            }
            if let prompt = model.codePrompt { codeEntry(prompt) }
            Button(action: checkNow) {
                HStack(spacing: 10) {
                    if model.isChecking {
                        ProgressView().accessibilityHidden(true)
                    } else {
                        Image(systemName: "arrow.clockwise").accessibilityHidden(true)
                    }
                    Text(model.isChecking ? "Checking…" : "Check now")
                }
                .frame(maxWidth: .infinity, minHeight: HubTheme.Size.minimumTarget, alignment: .leading)
                .contentShape(Rectangle())
            }
            .disabled(model.isChecking)
            .accessibilityHint(check.kind == .mpBhulekhOwnerRecord
                               ? "Asks the MP Bhulekh portal who is recorded as owner of the survey"
                               : "Asks the \(check.kind.sourceName) portal for this application’s status")
            .accessibilityIdentifier("todo.live.checkNow")
            if let message = model.errorMessage {
                Label(message, systemImage: "exclamationmark.triangle")
                    .font(HubType.footnote)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
                    // Without combining, the Label's icon and text are two elements and the id reaches neither
                    // (measured in the land-record UI test: the error showed on screen but the id was not found).
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("todo.live.error")
            }
        } header: {
            Text("Live status")
        } footer: {
            if check.kind == .mpBhulekhOwnerRecord, let query = check.landRecord {
                Text("A regional feature (India, Madhya Pradesh). Read from the MP Bhulekh portal for survey \(query.surveysText). Hub looks again when this to-do opens, at most once a day. The portal asks for a code each time: Hub reads it itself and asks you to type it only when it cannot. Other owners’ names are shown here and never saved.")
            } else {
                Text("A regional feature (India, Madhya Pradesh). Read from the \(check.kind.sourceName) portal for application \(check.reference). Hub looks again when this to-do opens, at most once a day.")
            }
        }
    }

    /// A land record's answer: whether the name is on it, the share, and what the parcel is.
    @ViewBuilder private func landRows(_ result: TaskLiveCheckResult, check: TaskLiveCheck) -> some View {
        let listed = result.ownerListed == true
        row("Your name", listed ? "On the record" : "Not on the record yet", id: "todo.live.land.listed")
        if listed, let share = result.ownerShare { row("Your share", share, id: "todo.live.land.share") }
        if let count = result.ownerCount { row("Owners listed", "\(count)", id: "todo.live.land.owners") }
        if let area = result.area { row("Area", area, id: "todo.live.land.area") }
        if let use = result.landUse { row("Land use", use, id: "todo.live.land.use") }
        if let query = check.landRecord {
            VStack(alignment: .leading, spacing: 2) {
                Text("Place").foregroundStyle(HubTheme.secondaryText)
                Text([query.place, "Survey \(query.surveysText)"].compactMap { $0 }.joined(separator: " · "))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("todo.live.land.place")
        }
        if result.detailUnread == true {
            Text("The parcel’s area and land use could not be read this time, so any shown are from an earlier check.")
                .font(HubType.footnote)
                .foregroundStyle(HubTheme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("todo.live.detailUnread")
        }
    }

    /// Everyone the portal listed in this visit's check. Held in memory for this screen only.
    private var ownersNow: some View {
        DisclosureGroup("Owners listed now") {
            ForEach(Array(model.ownersNow.enumerated()), id: \.offset) { _, survey in
                VStack(alignment: .leading, spacing: 8) {
                    if model.ownersNow.count > 1 {
                        Text("Survey \(survey.survey)").font(HubType.footnote).foregroundStyle(HubTheme.secondaryText)
                    }
                    ForEach(Array(survey.owners.enumerated()), id: \.offset) { _, owner in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(owner.displayName).fixedSize(horizontal: false, vertical: true)
                            let detail = [owner.relation, owner.share.map { "Share \($0)" }].compactMap { $0 }.filter { !$0.isEmpty }
                            if !detail.isEmpty {
                                Text(detail.joined(separator: " · ")).font(HubType.footnote).foregroundStyle(HubTheme.secondaryText)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
            Text("Shown for this visit only. Hub does not save other owners’ names.")
                .font(HubType.footnote).foregroundStyle(HubTheme.secondaryText).fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityIdentifier("todo.live.land.ownersList")
    }

    /// The portal's captcha, when the phone could not read it: the picture, a field, Submit and a
    /// way to get another. Inline in the section, never a pop-up.
    @ViewBuilder private func codeEntry(_ prompt: TaskLiveCheckModel.CodePrompt) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Hub could not read the portal’s code for survey \(prompt.survey). Type the code shown.")
                .fixedSize(horizontal: false, vertical: true)
            if let picture = UIImage(data: prompt.image) {
                Image(uiImage: picture)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: 90)
                    .accessibilityLabel("Code to type. New code fetches another one.")
                    .accessibilityIdentifier("todo.live.captcha.image")
            }
            TextField("Type the code shown", text: Bindable(model).typedCode)
                .textInputAutocapitalization(.characters)
                .autocorrectionDisabled()
                .keyboardType(.asciiCapable)
                .submitLabel(.done)
                .onSubmit { codeAction(.submit) }
                .frame(minHeight: HubTheme.Size.minimumTarget)
                .accessibilityIdentifier("todo.live.captcha.field")
        }
        Button { codeAction(.submit) } label: {
            Text("Submit").frame(maxWidth: .infinity, minHeight: HubTheme.Size.minimumTarget, alignment: .leading).contentShape(Rectangle())
        }
        .disabled(model.isChecking || model.typedCode.trimmingCharacters(in: .whitespaces).isEmpty)
        .accessibilityIdentifier("todo.live.captcha.submit")
        Button { codeAction(.newCode) } label: {
            Text("New code").frame(maxWidth: .infinity, minHeight: HubTheme.Size.minimumTarget, alignment: .leading).contentShape(Rectangle())
        }
        .disabled(model.isChecking)
        .accessibilityHint("Shows another code image")
        .accessibilityIdentifier("todo.live.captcha.new")
    }

    private func row(_ title: String, _ value: String, id: String) -> some View {
        LabeledContent(title) {
            Text(value).multilineTextAlignment(.trailing)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(id)
    }

    /// "Yes · 25 Nov 2026", either part alone, or nil when the portal gave neither.
    private func joined(_ value: String?, _ day: String?) -> String? {
        let parts = [value, day.map { HubFormat.date($0) }].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

/// The live status under a to-do's title wherever to-dos are listed; nothing before the first answer.
struct TaskLiveStatusLine: View {
    let task: JourneyTask
    var font: Font = HubType.supporting

    var body: some View {
        if let line = TaskLiveCheckText.rowLine(task) {
            Text(line)
                .font(font)
                .foregroundStyle(HubTheme.secondaryText)
                .accessibilityIdentifier("todo.live.row.\(task.id)")
        }
    }
}

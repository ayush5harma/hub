import QuickLook
import SwiftUI
import UniformTypeIdentifiers
import HubCore

enum ResumeText {
    static func day(_ createdAt: String) -> String? {
        ISO8601DateFormatter().date(from: createdAt).map { HubFormat.date(HealthEngine.dateString($0)) }
    }

    static func pages(_ count: Int) -> String { "\(count) page\(count == 1 ? "" : "s")" }

    /// "1 page, updated 14 Sep 2026", or what to do when there is none.
    static func status(_ copy: ResumeCopy?) -> String {
        guard let copy else { return "Add your résumé" }
        let what = copy.hasPDF ? copy.pages.map(pages) ?? "PDF" : "LaTeX source only, no PDF"
        return day(copy.createdAt).map { "\(what), updated \($0)" } ?? what
    }
}

/// The résumé's place on Job switch: its first page and how it stands.
struct ResumeSection: View {
    private let store = ResumeStore.shared

    var body: some View {
        let status = ResumeText.status(store.main)
        HubPageSection("Résumé") {
            HubTap.push { ResumePage() }.control {
                HStack(spacing: 12) {
                    ResumeThumbnail(url: store.main.flatMap(store.pdfURL), width: 44)
                    Text(status)
                        .font(.body)
                        .foregroundStyle(.primary)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: "chevron.right")
                        .font(HubType.cardStatus.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
                .hubCardSurface()
            }
            .buttonStyle(HubCardPressStyle())
            .accessibilityLabel("Résumé, \(status)")
            .accessibilityIdentifier("finance.jobSwitch.resume")
        }
    }
}

/// The first page of a PDF, as paper.
struct ResumeThumbnail: View {
    let url: URL?
    let width: CGFloat
    @State private var image: UIImage?

    /// A4.
    private var height: CGFloat { width * 842 / 595 }

    var body: some View {
        ZStack {
            Color.white
            if let image {
                Image(uiImage: image).resizable().scaledToFit()
            } else {
                Image(systemName: "doc.text").foregroundStyle(.gray)
            }
        }
        .frame(width: width, height: height)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color(uiColor: .separator)))
        .accessibilityHidden(true)
        .task(id: url) {
            image = url.flatMap { ResumePDF.thumbnail($0, size: CGSize(width: width * 3, height: height * 3)) }
        }
    }
}

/// What a job site would miss in the PDF, in one line.
struct ResumeCheckLine: View {
    let check: ResumeTextCheck
    let identifier: String

    var body: some View {
        let findings = check.findings
        Group {
            if findings.isEmpty {
                line("Its text reads cleanly for job sites.", "checkmark.circle")
            } else if findings.count == 1 {
                line(findings[0], "exclamationmark.circle")
            } else {
                DisclosureGroup("\(findings.count) things job sites may miss") {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(findings, id: \.self) { line($0, "exclamationmark.circle") }
                    }
                    .padding(.top, 8)
                }
                .font(HubType.supporting.weight(.semibold))
                .frame(minHeight: HubTheme.Size.minimumTarget)
            }
        }
        .accessibilityIdentifier(identifier)
    }

    private func line(_ text: String, _ symbol: String) -> some View {
        Label(text, systemImage: symbol)
            .font(HubType.supporting)
            .foregroundStyle(.primary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// Why something could not be done, with the way to fix it and the build log behind a tap.
struct ResumeProblemCard: View {
    let problem: ResumeHub.Problem
    let prefix: String

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(problem.message)
                .font(.body.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("\(prefix).error")
            if let log = problem.log {
                DisclosureGroup("Show the build log") {
                    Text(verbatim: log)
                        .font(.system(.footnote, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(minHeight: HubTheme.Size.minimumTarget)
                .accessibilityIdentifier("\(prefix).log")
            }
            if problem.opensSettings {
                NavigationLink {
                    HubBridgeSettingsView()
                } label: {
                    Label("Open Hub connection", systemImage: "server.rack")
                        .font(HubType.sectionAction)
                        .frame(minHeight: HubTheme.Size.minimumTarget)
                }
                .accessibilityIdentifier("\(prefix).connection")
            }
        }
        .hubCardSurface()
    }
}

/// The résumé: what it is now, share it or have the hub rewrite it, and the copies kept before.
struct ResumePage: View {
    private let store = ResumeStore.shared
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var preview: URL?
    @State private var updating = false
    @State private var importing = false
    @State private var confirmingRebuild = false
    @State private var deleting: ResumeCopy?
    @State private var build: Task<Void, Never>?

    static let texType = UTType(filenameExtension: "tex") ?? .plainText

    var body: some View {
        HubCategoryPage("Résumé", area: .finance) {
            if let main = store.main { current(main) } else { empty }
            if let problem = store.problem { ResumeProblemCard(problem: problem, prefix: "resume") }
        } secondary: {
            jobCopies
            earlier
        }
        .columnsOnPadOnly()
        .toolbar {
            // With no résumé the page's one button already brings it in.
            if store.main != nil { ToolbarItem(placement: .topBarTrailing) { files } }
        }
        .task { await store.checkHub() }
        .quickLookPreview($preview)
        .sheet(isPresented: $updating) { ResumeUpdateSheet() }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.pdf, Self.texType, .plainText],
                      allowsMultipleSelection: true) { picked in
            guard case .success(let urls) = picked else { return }
            build = Task { await store.bringIn(urls) }
        }
        .confirmationDialog("Rebuild the PDF?", isPresented: $confirmingRebuild, titleVisibility: .visible) {
            Button("Rebuild PDF") { build = Task { await store.rebuild() } }
        } message: {
            Text("Your hub builds a new PDF from the LaTeX source. The one you have stays under Earlier versions.")
        }
        .confirmationDialog("Delete this copy?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            titleVisibility: .visible, presenting: deleting) { copy in
            Button("Delete", role: .destructive) { store.delete(copy.id) }
        } message: { copy in
            Text(verbatim: copy.job.map { "The copy for \($0.role) at \($0.company)." } ?? "The earlier version \"\(copy.label)\".")
        }
    }

    // MARK: The résumé

    private func current(_ main: ResumeCopy) -> some View {
        let large = dynamicTypeSize.isAccessibilitySize
        return VStack(alignment: .leading, spacing: 12) {
            // At the largest sizes the page picture alone filled the screen, so there it follows the actions.
            if !large { picture(main, width: 210) }
            Text(ResumeText.status(main))
                .font(.title3.bold())
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("resume.status")
            if let reading = store.reading(of: main) {
                ResumeCheckLine(check: reading.check, identifier: "resume.check")
            }
            if let working = store.working {
                HStack(spacing: 12) {
                    ProgressView()
                    Text(working).font(HubType.supporting).fixedSize(horizontal: false, vertical: true)
                }
                Button("Cancel") { build?.cancel() }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                    .accessibilityIdentifier("resume.cancel")
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) { share(main); update(main) }
                VStack(alignment: .leading, spacing: 8) { share(main); update(main) }
            }
            .controlSize(.large)
            if !main.hasTex {
                note("There is no LaTeX source. Bring in the .tex from the menu at the top to update it with AI.")
            } else if store.lacksPDFBuilds {
                note(main.hasPDF ? "Your hub does not build PDFs, so Rebuild PDF is not offered."
                     : "There is no PDF, and your hub does not build them. Build it on your computer, then bring in "
                     + "both files from the menu at the top.")
                    .accessibilityIdentifier("resume.noBuilds")
            } else if !main.hasPDF {
                note("There is no PDF yet. Rebuild PDF, in the menu at the top, makes one.")
            }
            if large { picture(main, width: 180) }
        }
        .hubCardSurface()
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(HubType.supporting)
            .foregroundStyle(HubTheme.secondaryText)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func picture(_ main: ResumeCopy, width: CGFloat) -> some View {
        Button { preview = store.sharePDF(main) } label: {
            ResumeThumbnail(url: store.pdfURL(of: main), width: width)
        }
        .buttonStyle(HubCardPressStyle())
        .disabled(!main.hasPDF)
        .accessibilityLabel("First page of your résumé")
        .accessibilityHint("Opens the PDF")
        .accessibilityIdentifier("resume.thumbnail")
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder private func share(_ main: ResumeCopy) -> some View {
        if let url = store.sharePDF(main) {
            ShareLink(item: url) {
                Label("Share", systemImage: "square.and.arrow.up").font(HubType.sectionAction).frame(minHeight: 28)
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)
            .tint(HubTheme.prominentFill)
            .accessibilityLabel("Share \(url.lastPathComponent)")
            .accessibilityIdentifier("resume.share")
        }
    }

    @ViewBuilder private func update(_ main: ResumeCopy) -> some View {
        if main.hasTex {
            Button { updating = true } label: {
                Label("Update with AI", systemImage: "sparkles").font(HubType.sectionAction).frame(minHeight: 28)
            }
            .buttonStyle(.bordered)
            .buttonBorderShape(.capsule)
            .disabled(store.working != nil)
            .accessibilityIdentifier("resume.update")
        }
    }

    private var empty: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Add your résumé").font(.title2.bold()).accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("resume.status")
            note("Bring in the PDF and its LaTeX source from Files. A .tex file on its own is sent to your hub, "
                 + "which builds the PDF.")
            if let working = store.working {
                HStack(spacing: 12) {
                    ProgressView()
                    Text(working).font(HubType.supporting)
                }
            }
            Button { importing = true } label: {
                Label("Bring in from Files", systemImage: "folder").font(HubType.sectionAction).frame(minHeight: 28)
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)
            .controlSize(.large)
            .tint(HubTheme.prominentFill)
            .accessibilityIdentifier("resume.bringIn")
        }
        .fixedSize(horizontal: false, vertical: true)
        .hubCardSurface()
    }

    private var files: some View {
        Menu {
            if let main = store.main, let tex = store.shareTex(main) {
                ShareLink(item: tex) { Label("Share LaTeX source", systemImage: "curlybraces") }
                    .accessibilityIdentifier("resume.files.shareTex")
            }
            // The second line is the menu's subtitle: choosing a .tex with no PDF sends it (2026-12-27).
            Button { importing = true } label: {
                Text("Bring in from Files")
                Text("A .tex on its own goes to your hub")
                Image(systemName: "folder")
            }
            .accessibilityIdentifier("resume.files.bringIn")
            if store.main?.hasTex == true, !store.lacksPDFBuilds {
                Button("Rebuild PDF", systemImage: "arrow.clockwise") { confirmingRebuild = true }
                    .accessibilityIdentifier("resume.files.rebuild")
            }
        } label: {
            Label("Résumé files", systemImage: "ellipsis")
        }
        .disabled(store.working != nil)
        .accessibilityIdentifier("resume.files")
    }

    // MARK: Copies

    @ViewBuilder private var jobCopies: some View {
        let copies = store.library.jobCopies
        if !copies.isEmpty {
            HubPageSection("For specific jobs") {
                FinanceRowCard {
                    ForEach(copies) { copy in
                        row(copy, title: copy.job?.company ?? copy.label,
                            subtitle: [copy.job?.role, ResumeText.day(copy.createdAt)].compactMap { $0 }.joined(separator: " · "),
                            prefix: "resume.job")
                    }
                }
            }
        }
    }

    @ViewBuilder private var earlier: some View {
        let copies = store.library.history
        if !copies.isEmpty {
            HubPageSection("Earlier versions") {
                FinanceRowCard {
                    ForEach(copies) { copy in
                        row(copy, title: copy.label,
                            subtitle: [ResumeText.day(copy.createdAt), copy.pages.map(ResumeText.pages)]
                                .compactMap { $0 }.joined(separator: " · "),
                            prefix: "resume.version")
                    }
                }
            }
        }
    }

    private func row(_ copy: ResumeCopy, title: String, subtitle: String, prefix: String) -> some View {
        HStack(spacing: 8) {
            Button { preview = store.sharePDF(copy) ?? store.shareTex(copy) } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: title).font(.body).foregroundStyle(.primary)
                    Text(verbatim: subtitle).font(HubType.supporting).foregroundStyle(HubTheme.secondaryText)
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, minHeight: HubTheme.Size.minimumTarget, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(HubCardPressStyle())
            .accessibilityLabel("\(title), \(subtitle)")
            .accessibilityHint("Previews it")
            .accessibilityIdentifier("\(prefix).\(copy.id)")
            Menu {
                Button("Preview", systemImage: "eye") { preview = store.sharePDF(copy) ?? store.shareTex(copy) }
                if let url = store.sharePDF(copy) {
                    ShareLink(item: url) { Label("Share PDF", systemImage: "square.and.arrow.up") }
                }
                if let url = store.shareTex(copy) {
                    ShareLink(item: url) { Label("Share LaTeX source", systemImage: "curlybraces") }
                }
                if copy.job == nil {
                    Button("Restore as my résumé", systemImage: "arrow.uturn.backward") {
                        if store.restore(copy.id) { AccessibilityNotification.Announcement("Restored").post() }
                    }
                }
                Button("Delete", systemImage: "trash", role: .destructive) { deleting = copy }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.title3)
                    .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                    .frame(width: HubTheme.Size.minimumTarget, height: HubTheme.Size.minimumTarget)
                    .contentShape(Rectangle())
            }
            .disabled(store.working != nil)
            .accessibilityLabel("More for \(title)")
            .accessibilityIdentifier("\(prefix).\(copy.id).menu")
        }
        .padding(.horizontal, HubTheme.Space.cardPadding)
        .padding(.vertical, 8)
    }
}

import SwiftUI
import UniformTypeIdentifiers
import HubCore

/// Brings in a Hub profile folder from Files (a plan, cards, documents, a résumé and a hub address), or one
/// plan update from it. Nothing changes until what was found, and what it would replace, has been shown.
struct HubProfileImportView: View {
    /// The first run's way on: once an import succeeds the page ends with "Continue", and it is the
    /// only way off the page, so first run cannot be left half done.
    private let onImported: (() -> Void)?

    init(onImported: (() -> Void)? = nil) { self.onImported = onImported }

    @State private var picking = false
    @State private var pickingUpdate = false
    @State private var working = false
    @State private var staged: HubStagedProfile?
    @State private var profile: ProfileFolder?
    @State private var preview: HubProfilePreview?
    @State private var done: HubProfilePreview?
    @State private var update: PlanUpdate?
    @State private var updateResult: String?
    @State private var problem: String?

    var body: some View {
        Form {
            if let done {
                result(done)
            } else if let preview {
                found(preview)
            } else {
                choose
            }
            if let problem {
                Section {
                    Label(problem, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.primary)
                        .accessibilityIdentifier("profile.problem")
                }
            }
            if preview == nil { planUpdate }
        }
        .hubReadableList()
        .navigationTitle("Import a profile")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(finishes)
        .interactiveDismissDisabled(finishes)
        .onDisappear { drop() }
    }

    private var finishes: Bool { done != nil && onImported != nil }

    // MARK: the folder

    private var choose: some View {
        Section {
            VStack(alignment: .leading, spacing: 6) {
                Text("Bring in your own data")
                    .font(.title2.weight(.semibold))
                    .accessibilityIdentifier("profile.import")
                Text("A profile folder holds your plan, cards, documents, photos, résumé, name and areas, and hub address.")
                    .font(.subheadline)
                    .foregroundStyle(HubTheme.secondaryText)
            }
            .fixedSize(horizontal: false, vertical: true)
            Button { pickFolder() } label: {
                Group {
                    if working { ProgressView() } else { Text("Choose folder").font(.headline) }
                }
                .frame(maxWidth: .infinity, minHeight: HubTheme.Size.minimumTarget)
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.roundedRectangle(radius: HubTheme.innerRadius + 2))
            .disabled(working)
            .accessibilityIdentifier("profile.choose")
            .fileImporter(isPresented: $picking, allowedContentTypes: [.folder]) { response in
                switch response {
                case .success(let folder): open(folder)
                case .failure(let error): problem = error.localizedDescription
                }
            }
        } footer: {
            Text("Nothing changes until you have seen what is in it.")
        }
    }

    @ViewBuilder private func found(_ preview: HubProfilePreview) -> some View {
        Section("In this folder") {
            ForEach(preview.rows) { row in
                LabeledContent(row.label, value: row.value)
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("profile.row.\(row.id)")
            }
        }
        if preview.importsSomething {
            lines("What changes", preview.changes, identifier: "profile.changes")
        }
        lines("Stays as it is", preview.kept, identifier: "profile.kept")
        notImported(preview.notImported)
        Section {
            if preview.importsSomething {
                Button { confirm() } label: {
                    Text("Import").font(.headline).frame(maxWidth: .infinity, minHeight: HubTheme.Size.minimumTarget)
                }
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.roundedRectangle(radius: HubTheme.innerRadius + 2))
                .accessibilityIdentifier("profile.confirm")
            }
            Button { drop(); problem = nil } label: {
                Text(preview.importsSomething ? "Cancel" : "Choose another folder")
                    .frame(maxWidth: .infinity, minHeight: HubTheme.Size.minimumTarget)
            }
            .accessibilityIdentifier("profile.cancel")
        }
    }

    private func result(_ done: HubProfilePreview) -> some View {
        Group {
            Section {
                Label("Imported", systemImage: "checkmark.circle.fill")
                    .font(.title2.weight(.semibold))
                    .accessibilityIdentifier("profile.done")
            } footer: {
                Text("What was here before is kept in Hub's own storage, and goes into your backups.")
            }
            lines("What changed", done.changes, identifier: "profile.changed")
            notImported(done.notImported)
            if let onImported {
                Section {
                    Button(action: onImported) {
                        Text("Continue").font(.headline).frame(maxWidth: .infinity, minHeight: HubTheme.Size.minimumTarget)
                    }
                    .buttonStyle(.borderedProminent)
                    .buttonBorderShape(.roundedRectangle(radius: HubTheme.innerRadius + 2))
                    .accessibilityIdentifier("profile.continue")
                }
            }
        }
    }

    @ViewBuilder private func lines(_ title: String, _ lines: [String], identifier: String) -> some View {
        if !lines.isEmpty {
            Section(title) {
                ForEach(lines, id: \.self) { line in
                    Text(line)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier(identifier)
                }
            }
        }
    }

    @ViewBuilder private func notImported(_ notes: [ProfileNote]) -> some View {
        if !notes.isEmpty {
            Section("Not imported") {
                ForEach(notes) { note in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(note.path)
                        Text(note.reason).font(.subheadline).foregroundStyle(HubTheme.secondaryText)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("profile.note")
                }
            }
        }
    }

    // MARK: one plan update

    private var planUpdate: some View {
        Section {
            if let update {
                VStack(alignment: .leading, spacing: 6) {
                    Text(update.group.summary.isEmpty ? update.group.id : update.group.summary)
                        .font(.headline)
                        .accessibilityIdentifier("profile.update.summary")
                    Text("Makes \(update.checks) check\(update.checks == 1 ? "" : "s"), then changes "
                        + "\(update.changes) place\(update.changes == 1 ? "" : "s") in: \(update.areas.joined(separator: ", ")).")
                        .font(.subheadline)
                        .accessibilityIdentifier("profile.update.checks")
                    if update.checks == 0 {
                        Label("It checks nothing, so it would overwrite your own edits.", systemImage: "exclamationmark.triangle.fill")
                            .font(.subheadline)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                DisclosureGroup("Places it changes") {
                    ForEach(update.places.indices, id: \.self) { index in
                        Text(update.places[index]).font(.footnote.monospaced())
                    }
                }
                .accessibilityIdentifier("profile.update.places")
                if updateResult == nil {
                    Button { run(update) } label: {
                        Text("Apply this update").font(.headline)
                            .frame(maxWidth: .infinity, minHeight: HubTheme.Size.minimumTarget)
                    }
                    .buttonStyle(.borderedProminent)
                    .buttonBorderShape(.roundedRectangle(radius: HubTheme.innerRadius + 2))
                    .accessibilityIdentifier("profile.update.apply")
                }
            }
            if let updateResult {
                Text(updateResult)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("profile.update.result")
            }
            Button { pickUpdate() } label: {
                Label(update == nil ? "Apply a plan update" : "Choose another update", systemImage: "doc.badge.gearshape")
            }
            .accessibilityIdentifier("profile.update.choose")
            .fileImporter(isPresented: $pickingUpdate, allowedContentTypes: [.json]) { response in
                switch response {
                case .success(let file): read(update: file)
                case .failure(let error): problem = error.localizedDescription
                }
            }
        } header: {
            Text("Plan update")
        } footer: {
            Text("One file from the folder's plan/updates. It changes nothing unless its checks match.")
        }
    }

    // MARK: actions

    private func pickFolder() {
        problem = nil
        done = nil
        #if DEBUG
        // A UI test cannot drive the system folder picker; it names the folder instead.
        if let path = ProcessInfo.processInfo.environment["HubTestProfileFolder"] { return open(URL(fileURLWithPath: path)) }
        #endif
        picking = true
    }

    private func open(_ folder: URL) {
        working = true
        problem = nil
        Task {
            defer { working = false }
            do {
                let (staged, profile) = try await Task.detached {
                    let staged = try HubProfileImport.stage(folder)
                    do { return (staged, try HubProfileImport.read(staged)) }
                    catch {
                        HubProfileImport.discard(staged)
                        throw error
                    }
                }.value
                self.staged = staged
                self.profile = profile
                preview = HubProfileImport.app.preview(profile)
            } catch {
                problem = error.localizedDescription
            }
        }
    }

    private func confirm() {
        guard let profile else { return }
        do {
            done = try HubProfileImport.app.apply(profile)
            problem = nil
            drop()
        } catch {
            problem = "Nothing was changed. \(error.localizedDescription)"
        }
    }

    private func drop() {
        if let staged { HubProfileImport.discard(staged) }
        staged = nil
        profile = nil
        preview = nil
    }

    private func pickUpdate() {
        problem = nil
        #if DEBUG
        if let path = ProcessInfo.processInfo.environment["HubTestPlanUpdate"] { return read(update: URL(fileURLWithPath: path)) }
        #endif
        pickingUpdate = true
    }

    private func read(update file: URL) {
        update = nil
        updateResult = nil
        let access = file.startAccessingSecurityScopedResource()
        defer { if access { file.stopAccessingSecurityScopedResource() } }
        var coordination: NSError?
        var outcome: Result<PlanUpdate, Error>?
        NSFileCoordinator().coordinate(readingItemAt: file, options: [], error: &coordination) { url in
            outcome = Result {
                let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
                guard size <= ProfileLimits.standard.updateBytes else { throw ProfileError.tooLarge }
                return try PlanUpdate.read(Data(contentsOf: url))
            }
        }
        do {
            if let coordination { throw coordination }
            update = try outcome?.get()
        } catch {
            problem = error.localizedDescription
        }
    }

    private func run(_ update: PlanUpdate) {
        do {
            switch try HubProfileImport.app.apply(update) {
            case .applied: updateResult = "Applied."
            case .skipped(let why): updateResult = "Skipped, and nothing was changed. \(why)"
            case .alreadyDecided(let record):
                updateResult = "This update was already \(record.result == .applied ? "applied" : "skipped") on "
                    + "\(HubFormat.date(record.date)). Nothing was changed."
            }
            problem = nil
        } catch {
            problem = error.localizedDescription
        }
    }
}

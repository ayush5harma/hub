import SwiftUI
import UIKit
import UniformTypeIdentifiers
import HubCore

/// Settings > Backup & restore: is my data safe, and the one tap that makes it so.
struct HubBackupView: View {
    @Environment(PlanStore.self) private var store
    @AppStorage(BackupInventory.lastBackupKey) private var lastBackup = ""
    @State private var usePassword = true
    @State private var password = ""
    @State private var repeated = ""
    @State private var working = false
    @State private var share: PickedFile?
    @State private var picking = false
    @State private var restoring: PickedFile?
    @State private var counts: [BackupManifest.Count] = []
    @State private var secretNames: [String] = []
    @State private var undoable: Date?
    @State private var confirmUndo = false
    @State private var notice: String?
    @State private var problem: String? = HubBackupService.launchProblem

    private static let minimumPassword = 8
    private var passwordReady: Bool { !usePassword || (password.count >= Self.minimumPassword && password == repeated) }

    var body: some View {
        Form {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    Text(lastBackup.isEmpty ? "Not backed up yet" : "Last backup \(HubFormat.timestamp(lastBackup))")
                        .font(.title2.weight(.semibold))
                        .accessibilityIdentifier("backup.status")
                    Text("Save the file to iCloud Drive. It brings Hub back after \(HubDevice.aPhone) reset.")
                        .font(.subheadline)
                        .foregroundStyle(HubTheme.secondaryText)
                }
                .fixedSize(horizontal: false, vertical: true)
                Button { backUp() } label: {
                    Group {
                        if working { ProgressView() } else { Text("Back up now").font(.headline) }
                    }
                    .frame(maxWidth: .infinity, minHeight: HubTheme.Size.minimumTarget)
                }
                .buttonStyle(.borderedProminent)
                .disabled(working || !passwordReady)
                .accessibilityIdentifier("backup.now")
                if let notice {
                    Label(notice, systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.primary)
                        .accessibilityIdentifier("backup.notice")
                }
                if let problem {
                    Label(problem, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.primary)
                        .accessibilityIdentifier("backup.problem")
                }
            }
            Section {
                Toggle("Protect with a password", isOn: $usePassword)
                    .accessibilityIdentifier("backup.usePassword")
                if usePassword {
                    SecureField("Password", text: $password).accessibilityIdentifier("backup.password")
                    SecureField("Password again", text: $repeated).accessibilityIdentifier("backup.passwordAgain")
                }
            } footer: {
                Text(passwordHelp)
            }
            Section {
                Button { pick() } label: { Label("Restore from a backup", systemImage: "arrow.down.doc") }
                    .accessibilityIdentifier("backup.restore")
                NavigationLink { HubProfileExportView() } label: {
                    Label("Export profile folder", systemImage: "square.and.arrow.up.on.square")
                }
                .accessibilityIdentifier("backup.export")
                NavigationLink { HubProfileImportView() } label: { Label("Import a profile folder", systemImage: "folder") }
                    .accessibilityIdentifier("backup.profile")
                if let undoable {
                    Button { confirmUndo = true } label: {
                        Label("Undo the restore of \(HubFormat.date(HealthEngine.dateString(undoable)))", systemImage: "arrow.uturn.backward")
                    }
                    .accessibilityIdentifier("backup.undo")
                }
            }
            if !counts.isEmpty {
                Section {
                    ForEach(counts, id: \.name) { LabeledContent($0.name, value: "\($0.count)") }
                } header: {
                    Text("What gets saved")
                } footer: {
                    Text("Everything in Hub. Reminders and calendar events stay in Apple's apps.")
                }
            }
            Section {
                NavigationLink("Plan file and reset") { HubPlanFileView() }
                    .accessibilityIdentifier("backup.planFile")
            }
        }
        .hubReadableList()
        .navigationTitle("Backup & restore")
        .navigationBarTitleDisplayMode(.inline)
        .task { refresh() }
        .sheet(item: $share) { file in
            HubShareSheet(file: file.url) { saved in
                if saved { saveFinished() }
                // The file stays until the next launch: AirDrop can still be reading it.
                share = nil
            }
        }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.data]) { result in
            do { restoring = PickedFile(url: try HubBackupService.take(result.get())); problem = nil }
            catch { problem = error.localizedDescription }
        }
        .sheet(item: $restoring) { file in
            HubRestoreSheet(file: file.url) { date in
                notice = "Restored the backup of \(HubFormat.timestamp(date))."
                refresh()
            }
        }
        .alert("Undo the restore?", isPresented: $confirmUndo) {
            Button("Cancel", role: .cancel) { }
            Button("Undo restore", role: .destructive) {
                do { try HubBackupService.undoRestore(); notice = "The restore was undone."; problem = nil }
                catch { problem = error.localizedDescription }
                refresh()
            }
        } message: {
            Text("Hub goes back to what was here before. Changes made since are lost.")
        }
    }

    private var passwordHelp: String {
        if usePassword {
            return "At least \(Self.minimumPassword) characters. The password encrypts the file, and without it the file cannot be opened."
        }
        let warning = "Without a password, anyone who gets the file can read everything in it."
        return secretNames.isEmpty ? warning
            : "\(warning) After a restore you also re-enter: \(secretNames.joined(separator: ", "))."
    }

    private func refresh() {
        // So the counts include a plan that has not been written to its file yet.
        store.saveBeforeBackup()
        let support = HubBackupService.engine.locations.container["ApplicationSupport"]
        counts = support.map(BackupEngine.counts(in:)) ?? []
        secretNames = BackupInventory.leftOutNames((try? HubBackupService.engine.secrets.items()) ?? [])
        undoable = HubBackupService.engine.undoableRestore
    }

    private func backUp() {
        working = true
        notice = nil
        problem = nil
        Task {
            defer { working = false }
            do {
                let url = try await HubBackupService.makeBackup(password: usePassword ? password : nil)
                refresh()
                if HubBackupService.testFile == nil { share = PickedFile(url: url) } else { saveFinished() }
            } catch {
                problem = "The backup was not made. \(error.localizedDescription)"
            }
        }
    }

    private func saveFinished() {
        lastBackup = ISO8601DateFormatter().string(from: Date())
        notice = "Backup saved."
        usePassword = true
        password = ""
        repeated = ""
    }

    private func pick() {
        notice = nil
        problem = nil
        if let testFile = HubBackupService.testFile { restoring = PickedFile(url: testFile) } else { picking = true }
    }
}

struct PickedFile: Identifiable {
    let url: URL
    var id: URL { url }
}

/// The system share sheet, which offers Save to Files and iCloud Drive and says whether it was used.
private struct HubShareSheet: UIViewControllerRepresentable {
    let file: URL
    let done: (Bool) -> Void

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: [file], applicationActivities: nil)
        controller.completionWithItemsHandler = { _, completed, _, _ in done(completed) }
        return controller
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

/// What a backup file holds, checked in full before anything changes.
struct HubRestoreSheet: View {
    let file: URL
    let restored: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var needsPassword = false
    @State private var password = ""
    @State private var contents: BackupContents?
    @State private var addressChanges: [BackupAddressChange] = []
    /// Off until the person says yes: a backup file never moves a connection on its own.
    @State private var acceptedAddresses: Set<BackupAddressChange.Connection> = []
    @State private var destinationNotes: [String] = []
    @State private var working = false
    @State private var problem: String?

    var body: some View {
        NavigationStack {
            Form {
                // First in the form, so it is on screen in every state. Below the list of what a backup holds
                // it was off the screen, and a restore that failed looked as if the button did nothing
                // (seen 29 Dec 2026, rehearsing a move between two builds).
                if let problem {
                    Section {
                        Label(problem, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.primary)
                            .accessibilityIdentifier("restore.problem")
                    }
                }
                if let contents {
                    preview(contents)
                } else if needsPassword {
                    Section {
                        SecureField("Password", text: $password)
                            .onSubmit { open() }
                            .accessibilityIdentifier("restore.password")
                        Button("Open backup") { open() }
                            .disabled(password.isEmpty || working)
                            .accessibilityIdentifier("restore.open")
                    } header: {
                        Text("This backup has a password")
                    }
                }
                if working { ProgressView("Checking the file") }
            }
            .navigationTitle("Restore")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }.accessibilityIdentifier("restore.cancel")
                }
            }
        }
        .task {
            do {
                if try BackupEngine.header(of: file).encryption == nil { open() } else { needsPassword = true }
            } catch {
                problem = error.localizedDescription
            }
        }
        .onDisappear { if let contents { HubBackupService.engine.discard(contents) } }
    }

    @ViewBuilder private func preview(_ contents: BackupContents) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 6) {
                Text("Backup of \(HubFormat.timestamp(contents.header.createdAt))")
                    .font(.title3.weight(.semibold))
                    .accessibilityIdentifier("restore.date")
                Text("Made by Hub \(contents.header.appVersion) (\(contents.header.appBuild)). Every file checked for damage.")
                    .font(.subheadline)
                    .foregroundStyle(HubTheme.secondaryText)
            }
            .fixedSize(horizontal: false, vertical: true)
            if isNewer(contents.header.appBuild) {
                Label("A newer Hub made this. Update Hub first, or some details may be lost.", systemImage: "exclamationmark.triangle.fill")
            }
        }
        ForEach(addressChanges) { change in addressSection(change) }
        if !destinationNotes.isEmpty {
            Section("Events and reminders") {
                ForEach(destinationNotes, id: \.self) { Text($0).accessibilityIdentifier("restore.destination") }
            }
        }
        Section {
            Button { restore(contents) } label: {
                Text("Restore this backup").font(.headline)
                    .frame(maxWidth: .infinity, minHeight: HubTheme.Size.minimumTarget)
            }
            .buttonStyle(.borderedProminent)
            .accessibilityIdentifier("restore.confirm")
        } footer: {
            Text("It replaces what is in Hub now. A connection this file does not hold stays. You can undo this once.")
        }
        if !contents.manifest.counts.isEmpty {
            Section("In this backup") {
                ForEach(contents.manifest.counts, id: \.name) { LabeledContent($0.name, value: "\($0.count)") }
            }
        }
        if !contents.manifest.leftOut.isEmpty {
            Section("Not in this file, enter again") {
                ForEach(contents.manifest.leftOut, id: \.self) { Text($0) }
            }
        }
    }

    private func addressSection(_ change: BackupAddressChange) -> some View {
        Section {
            LabeledContent("Now", value: change.currentName ?? "Not connected")
            LabeledContent("In this backup", value: change.incomingName)
            Toggle("Connect to \(change.incomingName)", isOn: Binding(
                get: { acceptedAddresses.contains(change.connection) },
                set: { if $0 { acceptedAddresses.insert(change.connection) } else { acceptedAddresses.remove(change.connection) } }))
                .accessibilityIdentifier("restore.address.\(change.connection.rawValue)")
        } header: {
            Text(change.connection == .bridge ? "Your hub" : "Shared sheet")
        } footer: {
            Text("Left off, this connection stays as it is. Turn it on only if you know this address: what Hub "
                 + "sends there goes to whoever runs it.")
        }
    }

    private func isNewer(_ build: String) -> Bool {
        let current = Bundle.main.infoDictionary?["CFBundleVersion"] as? String
        guard let made = Int(build), let here = current.flatMap(Int.init) else { return false }
        return made > here
    }

    private func open() {
        working = true
        problem = nil
        Task {
            defer { working = false }
            do {
                let opened = try await HubBackupService.open(file, password: password)
                acceptedAddresses = []
                addressChanges = try HubBackupService.engine.addressChanges(opened)
                destinationNotes = try HubBackupService.engine.destinationNotes(opened)
                contents = opened
            } catch {
                problem = error.localizedDescription
                // So the next try is typed from empty, not onto the wrong one.
                password = ""
            }
        }
    }

    private func restore(_ contents: BackupContents) {
        do {
            try HubBackupService.restore(contents, accepting: acceptedAddresses)
            password = ""
            self.contents = nil
            restored(contents.header.createdAt)
            dismiss()
        } catch {
            problem = error as? BackupError == .notPutBack ? error.localizedDescription
                : "Nothing was changed. \(error.localizedDescription)"
        }
    }
}

/// The plan alone as JSON, and starting over: needed rarely, so one tap further down.
struct HubPlanFileView: View {
    @Environment(PlanStore.self) private var store
    @State private var planExport: URL?
    @State private var showImporter = false
    @State private var pendingImport: URL?
    @State private var confirmImport = false
    @State private var confirmReset = false
    @State private var actionError: String?

    var body: some View {
        Form {
            Section {
                Button {
                    do { planExport = try store.exportPlan(); actionError = nil }
                    catch { actionError = error.localizedDescription }
                } label: {
                    Label("Prepare Plan Export", systemImage: "doc.badge.arrow.up")
                }
                .accessibilityIdentifier("settings.prepareExport")
                if let planExport {
                    ShareLink(item: planExport) { Label("Share Plan (JSON)", systemImage: "square.and.arrow.up") }
                        .accessibilityIdentifier("settings.shareExport")
                }
                Button { showImporter = true } label: {
                    Label("Import Plan…", systemImage: "square.and.arrow.down")
                }
                .accessibilityIdentifier("settings.importJSON")
                if let actionError {
                    Label(actionError, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.primary)
                }
            } header: {
                Text("Plan file")
            } footer: {
                Text("The plan only: no cards, photos or settings. It holds personal information.")
            }
            Section {
                Button(role: .destructive) { confirmReset = true } label: {
                    Label(store.policy == .blank ? "Reset to an empty plan" : "Reset to Bundled Plan", systemImage: "arrow.counterclockwise")
                }
                .accessibilityIdentifier("settings.reset")
            } footer: {
                Text("Import and reset keep a copy of the current plan first.")
            }
        }
        .hubReadableList()
        .navigationTitle("Plan file and reset")
        .navigationBarTitleDisplayMode(.inline)
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.json]) { stage($0) }
        .alert("Replace current plan?", isPresented: $confirmImport) {
            Button("Cancel", role: .cancel) { discardPendingImport() }
            Button("Import and Replace", role: .destructive) {
                if let pendingImport {
                    do { try store.importPlan(from: pendingImport); planExport = nil; actionError = nil }
                    catch { actionError = error.localizedDescription }
                }
                discardPendingImport()
            }
        } message: {
            Text("The current plan will be backed up on this device before the imported JSON replaces it.")
        }
        .alert(store.policy == .blank ? "Reset to an empty plan?" : "Reset to bundled plan?", isPresented: $confirmReset) {
            Button("Cancel", role: .cancel) { }
            Button("Reset", role: .destructive) {
                do { try store.resetToBundledPlan(); planExport = nil; actionError = nil }
                catch { actionError = error.localizedDescription }
            }
        } message: {
            Text("The current plan will be backed up on this device before reset.")
        }
    }

    /// Copies the chosen file into temporary storage first, so the confirmation does not depend on the
    /// security-scoped URL staying open.
    private func stage(_ response: Result<URL, Error>) {
        do {
            let selected = try response.get()
            let access = selected.startAccessingSecurityScopedResource()
            defer { if access { selected.stopAccessingSecurityScopedResource() } }
            let bytes = try Data(contentsOf: selected)
            guard bytes.count < 10_000_000 else { throw StoreError.message("The plan file is too large.") }
            let copy = FileManager.default.temporaryDirectory.appendingPathComponent("Hub-Pending-Import-\(UUID().uuidString).json")
            try bytes.write(to: copy, options: [.atomic, .completeFileProtection])
            pendingImport = copy
            confirmImport = true
            actionError = nil
        } catch {
            actionError = error.localizedDescription
        }
    }

    private func discardPendingImport() {
        if let pendingImport { try? FileManager.default.removeItem(at: pendingImport) }
        pendingImport = nil
    }
}

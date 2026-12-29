import SwiftUI
import HubCore

/// Settings > Backup & restore > Export profile folder: the person's data as plain files they can keep,
/// edit, build from, or import into Hub on another phone.
struct HubProfileExportView: View {
    private struct Written {
        let folder: URL
        let notes: [ProfileNote]
    }

    @State private var working = false
    /// Written and waiting for the person to say where it goes.
    @State private var written: Written?
    @State private var choosingPlace = false
    @State private var saved: Written?
    @State private var problem: String?

    var body: some View {
        Form {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Take your data with you")
                        .font(.title2.weight(.semibold))
                        .accessibilityIdentifier("export.title")
                    Text("One folder you can import into Hub on another \(HubDevice.phone), or edit by hand.")
                        .font(.subheadline)
                        .foregroundStyle(HubTheme.secondaryText)
                }
                .fixedSize(horizontal: false, vertical: true)
                Button { export() } label: {
                    Group {
                        if working { ProgressView() } else { Text("Export profile folder").font(.headline) }
                    }
                    .frame(maxWidth: .infinity, minHeight: HubTheme.Size.minimumTarget)
                }
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.roundedRectangle(radius: HubTheme.innerRadius + 2))
                .disabled(working)
                .accessibilityIdentifier("export.now")
                if let problem {
                    Label(problem, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.primary)
                        .accessibilityIdentifier("export.problem")
                }
            } footer: {
                Text("The folder is not encrypted: anyone who can open it can read it. A backup with a password is the protected copy.")
            }
            if let saved {
                Section {
                    Label("Folder saved", systemImage: "checkmark.circle.fill")
                        .font(.headline)
                        .accessibilityIdentifier("export.done")
                    #if DEBUG
                    // A UI test imports what was written, so it has to be told where that is.
                    if Self.testFolder != nil {
                        Text(saved.folder.path).font(.caption2).accessibilityIdentifier("export.path")
                    }
                    #endif
                    ForEach(saved.notes) { note in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(note.path)
                            Text(note.reason).font(.subheadline).foregroundStyle(HubTheme.secondaryText)
                        }
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("export.note")
                    }
                }
            }
            Section("In the folder") {
                line("Your plan, cards and their statements, papers, videos, repair photos, résumé and its copies, your name and areas, and the hub and sheet addresses.", "export.contents")
            }
            Section("Not in the folder") {
                line("Tokens, keys and statement passwords, the sheet's sharing switches, other app settings, and Reminders and calendar events.", "export.leftOut")
            }
        }
        .hubReadableList()
        .navigationTitle("Export a profile")
        .navigationBarTitleDisplayMode(.inline)
        // The system's own mover, not a picker wrapped in a sheet: the wrapped one dismissed itself and then
        // the sheet, which closed Settings with it, so the saved notes were never seen (29 Dec 2026).
        .fileMover(isPresented: $choosingPlace, file: written?.folder) { result in
            switch result {
            case .success: saved = written
            case .failure(let error): problem = "The folder could not be saved. \(error.localizedDescription)"
            }
        }
    }

    private func line(_ text: String, _ identifier: String) -> some View {
        Text(text).fixedSize(horizontal: false, vertical: true).accessibilityIdentifier(identifier)
    }

    /// The UI tests' stand-in for the file picker: a folder on the Mac to write into.
    private static var testFolder: URL? {
        #if DEBUG
        ProcessInfo.processInfo.environment["HubTestExportFolder"].map { URL(fileURLWithPath: $0, isDirectory: true) }
        #else
        nil
        #endif
    }

    private func export() {
        problem = nil
        saved = nil
        let source = HubProfileExport.app
        if let refusal = source.refusal { return problem = refusal }
        working = true
        let export = source.gather()
        let parent = Self.testFolder ?? HubProfileExport.freshFolder()
        Task {
            defer { working = false }
            do {
                // Off the main thread: a video can be a gigabyte.
                let (folder, notes) = try await Task.detached { try HubProfileExport.write(export, into: parent) }.value
                let made = Written(folder: folder, notes: notes)
                written = made
                if Self.testFolder != nil { saved = made } else { choosingPlace = true }
            } catch {
                problem = "The folder could not be written. \(error.localizedDescription)"
            }
        }
    }
}

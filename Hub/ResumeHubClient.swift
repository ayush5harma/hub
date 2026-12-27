import Foundation
import UIKit
import HubCore

/// The hub's two résumé build jobs. Their wire types are in Core (ResumeHub).
protocol ResumeHubbing: Sendable {
    /// The job types the hub says it can run now.
    func resumeTypes() async throws -> [String]
    func resumeUpdate(_ input: ResumeUpdateRequest) async throws -> ResumeUpdateResult
    func resumeCompile(_ input: ResumeCompileRequest) async throws -> ResumeBuild
}

extension HubBridgeClient: ResumeHubbing {
    func resumeTypes() async throws -> [String] { try await health().types ?? [] }

    /// A rewrite is one Claude run and up to two builds, with one more Claude run if the first build fails.
    func resumeUpdate(_ input: ResumeUpdateRequest) async throws -> ResumeUpdateResult {
        try await buildJob("resume-update", input, limit: .seconds(600), as: ResumeUpdateResult.self)
    }

    func resumeCompile(_ input: ResumeCompileRequest) async throws -> ResumeBuild {
        try await buildJob("resume-compile", input, limit: .seconds(300), as: ResumeBuild.self)
    }

    /// Past its limit the job is stopped: the owner can ask again, and nothing was saved.
    private func buildJob<Input: Encodable & Sendable, Result: Decodable & Sendable>(
        _ type: String, _ input: Input, limit: Duration, as result: Result.Type
    ) async throws -> Result {
        var client = self
        client.deadline = deadline ?? limit
        do {
            return try await client.runJob(type: type, input: input, cards: 0, as: result, progress: { _ in })
        } catch HubBridgeError.stillRunning(let jobId, let minutes) {
            await purge(jobId)
            throw HubBridgeError.jobFailed("it was still working after \(minutes) minutes, so it was stopped.")
        }
    }
}

/// How the app reaches the hub for the résumé, and what it says when it cannot.
enum ResumeHub {
    /// Nil when no hub is set up.
    @MainActor static func saved() throws -> (any ResumeHubbing)? {
        guard HubBridgeSettings.isConfigured else { return nil }
        return try HubBridgeSettings.makeClient() as? any ResumeHubbing
    }

    /// Why a hub job could not be done, in the owner's words.
    struct Problem: LocalizedError, Equatable {
        var message: String
        /// The last lines of a failed build.
        var log: String?
        var opensSettings = false
        var errorDescription: String? { message }

        static let notConnected = Problem(message: "Your hub is not connected, so nothing was sent.", opensSettings: true)
        static let cannotBuild = Problem(message: "This hub cannot build PDFs yet. Update the hub, then try again.",
                                         opensSettings: true)
        /// A hub that rewrites but does not compile: nothing to update, so no settings link.
        static let noPDFBuilds = Problem(message: "Your hub does not build PDFs, so nothing was built. Build it on your computer, "
                                         + "then bring in the PDF together with its .tex.")
    }

    /// The hub for a job of `type`, after checking that it can run it now.
    @MainActor static func ready(for type: String, hub: @MainActor () throws -> (any ResumeHubbing)?) async throws -> any ResumeHubbing {
        guard let client = try hub() else { throw Problem.notConnected }
        let types = try await client.resumeTypes()
        // Since 27 Dec 2026 a hub leaves resume-compile out while its PDF builds are off, and still updates.
        guard types.contains(type) else {
            throw type == "resume-compile" && types.contains("resume-update") ? Problem.noPDFBuilds : Problem.cannotBuild
        }
        return client
    }

    static func problem(_ error: Error) -> Problem {
        switch error {
        case let problem as Problem: return problem
        case HubBridgeError.jobFailed(let why, let detailClass):
            switch ResumeJobFailure(message: why, detailClass: detailClass) {
            case .unapprovedSource:
                return Problem(message: "Your hub has not approved this résumé's layout for building a PDF. "
                               + "Its operator approves it once with the hub's tex-approve tool.")
            case .addedLink:
                return Problem(message: "The change added a link that was not in your résumé, so it was not kept.")
            case .unsafe:
                return Problem(message: "The rewrite used LaTeX commands your résumé does not use, so it was not accepted.")
            case .build(let log):
                return Problem(message: "The hub could not build a PDF from this, so there is nothing to keep.",
                               log: log.isEmpty ? nil : log)
            case .noEngine: return .cannotBuild
            case .other: return Problem(message: HubBridgeError.jobFailed(why).localizedDescription)
            }
        case HubBridgeError.notConfigured, HubBridgeError.unauthorized, HubBridgeError.insecureURL:
            return Problem(message: error.localizedDescription, opensSettings: true)
        default: return Problem(message: error.localizedDescription)
        }
    }
}

#if DEBUG
/// The stub hub (-HubCardsStubBridge -HubResumeStub): it rewords a line or two of whatever it is sent and
/// draws its own small PDF, so no test needs a TeX engine.
/// -HubResumeStubFail unsafe|compile: the next job fails that way.
/// -HubResumeStubNoPDF: a hub with PDF builds off.
/// -HubResumeStubDelay <seconds>: how long a job takes, so the progress row can be seen.
extension HubBridgeStub: ResumeHubbing {
    func resumeTypes() async throws -> [String] {
        guard ProcessInfo.processInfo.arguments.contains("-HubResumeStub") else { return [] }
        return Self.buildsPDF ? ["resume-update", "resume-compile"] : ["resume-update"]
    }

    private static var buildsPDF: Bool { !ProcessInfo.processInfo.arguments.contains("-HubResumeStubNoPDF") }

    private func wait() async throws {
        let seconds = UserDefaults.standard.double(forKey: "HubResumeStubDelay")
        try await Task.sleep(for: seconds > 0 ? .seconds(seconds) : delay)
        switch UserDefaults.standard.string(forKey: "HubResumeStubFail") {
        case "unsafe": throw HubBridgeError.jobFailed("resume-unsafe: the rewrite used \\write")
        case "compile": throw HubBridgeError.jobFailed("resume-compile: ! Undefined control sequence.\nl.42 \\stubcommand")
        default: break
        }
    }

    func resumeUpdate(_ input: ResumeUpdateRequest) async throws -> ResumeUpdateResult {
        try await wait()
        let tex = Self.reworded(input.tex)
        let build = Self.buildsPDF ? await MainActor.run { ResumeStubPDF.build(tex) } : nil
        let asked = input.listing.map { " for \($0.role) at \($0.company)" } ?? ""
        return ResumeUpdateResult(
            tex: tex,
            summary: "Stub summary\(asked): tightened the summary and moved one point up. Nothing your résumé does not say was added.",
            build: build.map {
                ResumeBuild(pdf: $0.pdf, pages: $0.pages, warnings: ["Test hub: this PDF is a stand-in."], engine: "stub")
            })
    }

    func resumeCompile(_ input: ResumeCompileRequest) async throws -> ResumeBuild {
        try await wait()
        return await MainActor.run { ResumeStubPDF.build(input.tex) }
    }

    /// Swaps the first two points and rewords the summary of the demo résumé; any other source gets
    /// one more sentence on its first point.
    static func reworded(_ tex: String) -> String {
        var lines = tex.components(separatedBy: "\n")
        let items = lines.indices.filter { lines[$0].trimmingCharacters(in: .whitespaces).hasPrefix("\\item ") }
        if items.count > 1 { lines.swapAt(items[0], items[1]) }
        var text = lines.joined(separator: "\n")
        let demo = "Backend engineer with six years of work on payment and billing services."
        if text.contains(demo) {
            text = text.replacingOccurrences(of: demo, with: "Platform engineer who runs payment and billing services.")
        } else if let first = items.first {
            var changed = text.components(separatedBy: "\n")
            changed[first] += " Stub rewrite."
            text = changed.joined(separator: "\n")
        }
        return text
    }
}

/// An A4 page of the words in a source. Not typeset LaTeX.
enum ResumeStubPDF {
    @MainActor static func build(_ tex: String) -> ResumeBuild {
        let page = CGRect(x: 0, y: 0, width: 595, height: 842)
        let body = tex.components(separatedBy: "\\begin{document}").last ?? tex
        let lines = body.components(separatedBy: "\n").map(ResumeDiff.readable).filter { !$0.isEmpty }
        var pages = 0
        let data = UIGraphicsPDFRenderer(bounds: page).pdfData { context in
            var y = page.maxY
            for line in lines {
                // No joined letters, so the stub's PDF passes the text check as a good build does.
                let text = NSAttributedString(string: line, attributes: [.font: UIFont(name: "Helvetica", size: 11)!, .ligature: 0])
                let height = ceil(text.boundingRect(with: CGSize(width: 499, height: 600), options: .usesLineFragmentOrigin,
                                                    context: nil).height)
                if y + height > page.maxY - 48 {
                    context.beginPage()
                    pages += 1
                    y = 48
                }
                text.draw(with: CGRect(x: 48, y: y, width: 499, height: height), options: .usesLineFragmentOrigin, context: nil)
                y += height + 6
            }
            if pages == 0 { context.beginPage(); pages = 1 }
        }
        return ResumeBuild(pdf: data, pages: pages, engine: "stub")
    }
}
#endif

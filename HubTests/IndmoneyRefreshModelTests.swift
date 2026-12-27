import Foundation
import XCTest
import HubCore
@testable import Hub

/// The sheet's states and lines, run against the DEBUG stub: invented figures, no network, no sign-in page.
@MainActor final class IndmoneyRefreshModelTests: XCTestCase {
    private func model(_ run: @escaping IndmoneyRefreshModel.Run) -> IndmoneyRefreshModel {
        IndmoneyRefreshModel(today: { "2026-12-26" }, run: run)
    }

    private func stubbed() -> IndmoneyRefreshModel {
        model { progress in
            await IndmoneyRefresh(transport: IndmoneyStub(), signIn: IndmoneyStub.signIn).refresh(progress: progress)
        }
    }

    func testARunGivesTotalsRowsTheAccessLineAndADigest() async throws {
        let model = stubbed()
        XCTAssertEqual(model.state, .ready)
        XCTAssertNil(model.accessLine)
        model.start()
        XCTAssertEqual(model.progressLine, "Signing in")
        await model.wait()
        XCTAssertEqual(model.accessLine, "Access removed. Hub can no longer read your INDmoney.")
        XCTAssertFalse(model.accessNeedsOwner)
        XCTAssertNil(model.failureLine)
        XCTAssertEqual(model.totals.map(\.assetType), [.mf, .indStock, .usStock, .epf])
        XCTAssertEqual(model.holdings?.rows.first?.name, "EPF account")
        let digest = try XCTUnwrap(model.digest)
        XCTAssertTrue(digest.hasPrefix("Holdings read from INDmoney on 26 Dec 2026."))
        XCTAssertFalse(digest.contains("Example Employer"))
    }

    func testClosingTheSignInPageGoesBackToTheStart() async {
        let model = model { _ in IndmoneyRefresh.Outcome(holdings: .failure(.cancelled), access: .notGranted) }
        model.start()
        await model.wait()
        XCTAssertEqual(model.state, .ready)
    }

    func testALeftoverAccessSaysHowToRemoveItAndAFailureHasNoDigest() async {
        for access in [IndmoneyRefresh.Access.notRemoved, .unknown] {
            let model = model { _ in IndmoneyRefresh.Outcome(holdings: .failure(.offline), access: access) }
            model.start()
            await model.wait()
            XCTAssertTrue(model.accessNeedsOwner)
            XCTAssertTrue(model.accessLine?.contains("connection named Hub") == true)
            XCTAssertEqual(model.failureLine, IndmoneyError.offline.errorDescription)
            XCTAssertNil(model.digest)
        }
    }

    func testStoppingWaitsForTheRunToRemoveAccess() async {
        let model = model { progress in
            await progress(.reading)
            while !Task.isCancelled { await Task.yield() }
            await progress(.removingAccess)
            return IndmoneyRefresh.Outcome(holdings: .failure(.cancelled), access: .removed)
        }
        model.start()
        model.stop()
        XCTAssertTrue(model.isStopping)
        XCTAssertTrue(model.isWorking)
        await model.wait()
        XCTAssertFalse(model.isStopping)
        XCTAssertEqual(model.accessLine, "Access removed. Hub can no longer read your INDmoney.")
        XCTAssertNil(model.digest)
    }

    func testNothingHeldHasNoDigest() async {
        let model = model { _ in IndmoneyRefresh.Outcome(holdings: .success(IndmoneyHoldings(classes: [])), access: .removed) }
        model.start()
        await model.wait()
        XCTAssertTrue(model.totals.isEmpty)
        XCTAssertNil(model.digest)
    }
}

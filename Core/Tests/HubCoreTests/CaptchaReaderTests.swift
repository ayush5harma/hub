#if canImport(Vision)
import Foundation
import XCTest
@testable import HubCore

/// Three real captcha images from the portal (public, no personal data) with their answers in the
/// file names, taken on 20 Dec 2026. The Mac's text recognition read all three, as the phone's does.
final class CaptchaReaderTests: XCTestCase {
    private func sample(_ answer: String) throws -> Data {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "sample-\(answer)", withExtension: "png", subdirectory: "Fixtures"), answer)
        return try Data(contentsOf: url)
    }

    func testTheThreeLiveSamplesReadCorrectly() throws {
        for answer in ["6ABUG", "XR5YY", "SDLBX"] {
            XCTAssertEqual(CaptchaReader.read(try sample(answer)), answer)
        }
    }

    func testSomethingThatIsNotAnImageOrHasNoLettersReadsAsNothing() throws {
        XCTAssertNil(CaptchaReader.read(Data("not a png".utf8)))
        XCTAssertNil(CaptchaReader.read(Data()))
        // A plain grey picture has no text to find.
        let grey = [Bool](repeating: false, count: 200 * 80)
        let picture = try XCTUnwrap(CaptchaReader.image(grey, width: 200, height: 80))
        XCTAssertNil(CaptchaReader.recognise(picture))
    }

    func testErodingThenDilatingRemovesALoneInkPixelAndKeepsASolidBlock() {
        let width = 20, height = 20
        var mask = [Bool](repeating: false, count: width * height)
        mask[2 * width + 2] = true
        for y in 8..<14 { for x in 8..<14 { mask[y * width + x] = true } }
        let opened = CaptchaReader.dilate(CaptchaReader.erode(mask, width, height), width, height)
        XCTAssertFalse(opened[2 * width + 2], "a one-pixel speck is noise")
        XCTAssertTrue(opened[10 * width + 10])
        XCTAssertEqual(opened.filter { $0 }.count, 36, "a solid 6x6 block comes back whole")
    }
}
#endif

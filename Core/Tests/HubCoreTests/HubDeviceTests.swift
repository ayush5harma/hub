import Testing
@testable import HubCore

/// The device's name in a sentence: the iPhone's wording stays as it was, an iPad is not a phone.
struct HubDeviceTests {
    @Test func theModelIdentifierTellsAnIPadFromAnIPhone() {
        #expect(HubDevice.isPad(model: "iPad16,3"))
        #expect(!HubDevice.isPad(model: "iPhone18,1"))
        #expect(!HubDevice.isPad(model: "arm64"))
    }

    @Test func theNamesAreTheOnesTheSentencesUsed() {
        #expect(HubDevice.name(pad: false) == "iPhone")
        #expect(HubDevice.phone(pad: false) == "phone")
        #expect(HubDevice.name(pad: true) == "iPad")
        #expect(HubDevice.phone(pad: true) == "iPad")
    }
}

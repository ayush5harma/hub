import Foundation

/// What a sentence calls the device it is read on. Until 28 Dec 2026 an iPad was told that its plan
/// stayed on "this phone". Read from the machine rather than UIKit, so Core's own messages can use it.
public enum HubDevice {
    public static let isPad: Bool = isPad(model: model)
    /// "iPhone" or "iPad", for the sentences that said "iPhone".
    public static var name: String { name(pad: isPad) }
    /// "phone" or "iPad", for the sentences that said "phone".
    public static var phone: String { phone(pad: isPad) }
    /// "a phone" or "an iPad".
    public static var aPhone: String { isPad ? "an iPad" : "a phone" }
    /// The SF Symbol of the device.
    public static var symbol: String { isPad ? "ipad" : "iphone" }

    static func isPad(model: String) -> Bool { model.hasPrefix("iPad") }
    static func name(pad: Bool) -> String { pad ? "iPad" : "iPhone" }
    static func phone(pad: Bool) -> String { pad ? "iPad" : "phone" }

    /// A simulator's machine is the Mac's, so it names the model in the environment.
    private static var model: String {
        if let simulated = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] { return simulated }
        var system = utsname()
        uname(&system)
        return withUnsafeBytes(of: &system.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
    }
}

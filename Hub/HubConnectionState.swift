import Foundation
import Observation

/// Whether a hub is set up, as something a view can watch: `HubBridgeSettings` reads the Keychain, so a
/// screen already on show would keep a hub-only control hidden after the hub was connected. Controls that
/// only a hub can serve are hidden, or say so, while this is false.
@MainActor @Observable final class HubConnectionState {
    static let shared = HubConnectionState()
    private(set) var isConnected = HubBridgeSettings.isConfigured

    func refresh() { isConnected = HubBridgeSettings.isConfigured }
}

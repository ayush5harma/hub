import Foundation
import HubCore

/// Cards typed by hand, so that a person without a hub can have any at all.
extension CardsStore {
    func saveProfile(_ profile: CardProfile) throws {
        try update { try $0.savingProfile(profile) }
    }

    /// The saved statement password goes too: nothing can use it once the card is gone.
    func removeProfile(id: String, keychain: HubKeychain = .statementPasswords) throws {
        try update { try $0.removingProfile(id: id) }
        try? keychain.delete(id)
    }
}

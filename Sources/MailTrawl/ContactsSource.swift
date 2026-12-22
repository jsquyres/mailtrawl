import Contacts
import Foundation
import MailTrawlCore

/// Reads names, nicknames and email addresses from macOS Contacts, for
/// address suggestions. Used only when turned on in Settings; MailTrawl
/// never writes to Contacts.
enum ContactsSource {
    enum Access { case notAsked, allowed, denied }

    static var access: Access {
        switch CNContactStore.authorizationStatus(for: .contacts) {
        case .notDetermined: return .notAsked
        case .denied, .restricted: return .denied
        case .authorized: return .allowed
        @unknown default: return .allowed // e.g. limited access: use what we're given
        }
    }

    /// Shows the system's permission prompt (once; later calls return the
    /// earlier answer).
    static func requestAccess() async -> Bool {
        (try? await CNContactStore().requestAccess(for: .contacts)) ?? false
    }

    /// Every card that has an email address. Slow on big address books:
    /// call off the main thread.
    static func loadCards() throws -> [ContactCard] {
        let keys: [CNKeyDescriptor] = [
            CNContactFormatter.descriptorForRequiredKeys(for: .fullName),
            CNContactNicknameKey as CNKeyDescriptor,
            CNContactOrganizationNameKey as CNKeyDescriptor,
            CNContactEmailAddressesKey as CNKeyDescriptor,
        ]
        let request = CNContactFetchRequest(keysToFetch: keys)
        request.unifyResults = true
        var cards: [ContactCard] = []
        try CNContactStore().enumerateContacts(with: request) { contact, _ in
            let emails = contact.emailAddresses.map { String($0.value) }.filter { $0.contains("@") }
            guard !emails.isEmpty else { return }
            let full = CNContactFormatter.string(from: contact, style: .fullName) ?? ""
            let name = full.isEmpty ? contact.organizationName : full
            cards.append(ContactCard(name: name, nickname: contact.nickname, emails: emails))
        }
        return cards
    }

    /// System Settings › Privacy & Security › Contacts.
    static let settingsURL = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Contacts")!
}

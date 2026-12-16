import AeroKit
import Foundation

struct ContactProfile: Equatable, Sendable {
    var nickname: String?
    var avatar: URL?
    var color: DocketColor?
}

enum GroupsContactsWire {
    static func profiles(_ json: JSONValue) -> [Ship: ContactProfile] {
        guard case let .object(entries) = json else { return [:] }
        var contacts: [Ship: ContactProfile] = [:]
        for (key, entry) in entries {
            guard let ship = Ship(key) else { continue }
            switch entry {
            case let .object(fields):
                contacts[ship] = profile(fields["contact"], overrides: fields["mod"])
            case let .array(pair) where pair.count == 2:
                contacts[ship] = profile(pair[0], overrides: pair[1])
            default:
                continue
            }
        }
        return contacts
    }

    static func profile(_ base: JSONValue?, overrides: JSONValue? = nil) -> ContactProfile? {
        func field(_ profile: JSONValue?, _ key: String, _ type: String) -> String? {
            guard case let .object(fields) = profile,
                  case let .object(field) = fields[key], field["type"] == .string(type),
                  case let .string(raw) = field["value"] else { return nil }
            let text = GroupsWire.clean(raw)
            return text.isEmpty ? nil : text
        }

        func avatar(_ profile: JSONValue?) -> URL? {
            field(profile, "avatar", "look").flatMap(GroupsWire.webURL)
        }

        func color(_ profile: JSONValue?) -> DocketColor? {
            field(profile, "color", "tint").flatMap { DocketColor(hex: $0, tint: true) }
        }

        let contact = ContactProfile(
            nickname: field(overrides, "nickname", "text") ?? field(base, "nickname", "text"),
            avatar: avatar(overrides) ?? avatar(base),
            color: color(overrides) ?? color(base)
        )
        return contact == ContactProfile() ? nil : contact
    }
}

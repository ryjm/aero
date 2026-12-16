import AeroKit

enum GroupsContactsWire {
    static func nicknames(_ book: JSONValue) -> [Ship: String] {
        guard case let .object(entries) = book else { return [:] }
        var names: [Ship: String] = [:]
        for (key, entry) in entries {
            guard case let .array(profiles) = entry, profiles.count == 2,
                  let name = nickname(profiles[1]) ?? nickname(profiles[0]),
                  let ship = Ship(key) else { continue }
            names[ship] = name
        }
        return names
    }

    private static func nickname(_ profile: JSONValue) -> String? {
        guard case let .object(fields) = profile,
              case let .object(field) = fields["nickname"],
              field["type"] == .string("text"),
              case let .string(raw) = field["value"] else { return nil }
        let name = GroupsWire.clean(raw)
        return name.isEmpty ? nil : name
    }
}

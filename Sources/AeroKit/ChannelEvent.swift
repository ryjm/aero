public enum ChannelEvent: Hashable, Sendable {
    case pokeAck(id: Int, result: Ack)
    /// The first `.ok` establishes the watch. A later `.ok` ends an `.interrupted`: after the session
    /// rebound the watch on a replacement channel (with that channel's id), or after the same channel's
    /// event stream reopened and resumes from the last event it delivered.
    case watchAck(id: Int, result: Ack)
    case fact(id: Int, json: JSONValue, mark: String?)
    case kick(id: Int)
    /// The session stopped hearing this established watch's channel: the channel was lost and is being
    /// replaced, or its event stream dropped and is reconnecting. Facts may be missing or late, so treat
    /// state as possibly stale until a later `.watchAck(id:result: .ok)`.
    case interrupted(id: Int)

    public enum Ack: Hashable, Sendable {
        case ok
        case err(String)
    }

    public init(_ json: JSONValue) throws {
        guard case let .object(fields) = json else {
            throw AeroError.malformedEvent("event")
        }
        let id = try Self.requireID(fields["id"])
        guard case let .string(response) = fields["response"] else {
            throw AeroError.malformedEvent("response")
        }
        switch response {
        case "poke":
            self = .pokeAck(id: id, result: try Self.ack(fields))
        case "subscribe":
            self = .watchAck(id: id, result: try Self.ack(fields))
        case "diff":
            guard let body = fields["json"] else {
                throw AeroError.malformedEvent("json")
            }
            let mark: String?
            if let raw = fields["mark"] {
                guard case let .string(value) = raw else {
                    throw AeroError.malformedEvent("mark")
                }
                mark = value
            } else {
                mark = nil
            }
            self = .fact(id: id, json: body, mark: mark)
        case "quit":
            self = .kick(id: id)
        default:
            throw AeroError.malformedEvent(response)
        }
    }

    private static func requireID(_ value: JSONValue?) throws -> Int {
        guard case let .int(number) = value, let id = Int(exactly: number), id >= 0 else {
            throw AeroError.malformedEvent("id")
        }
        return id
    }

    private static func ack(_ fields: [String: JSONValue]) throws -> Ack {
        if let err = fields["err"] {
            return .err(errText(err))
        }
        if fields["ok"] != nil {
            return .ok
        }
        throw AeroError.malformedEvent("ack")
    }
}

func errText(_ value: JSONValue) -> String {
    switch value {
    case let .string(text):
        return text
    case let .array(items):
        return items.map { item in
            if case let .string(text) = item { return text }
            return item.jsonText()
        }.joined(separator: "\n")
    default:
        return value.jsonText()
    }
}

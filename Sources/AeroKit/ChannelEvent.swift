public enum ChannelEvent: Hashable, Sendable {
    case pokeAck(id: Int, result: Ack)
    /// The first `.ok` establishes the watch. A later `.ok` ends an `.interrupted`. It is the ack of a
    /// subscription the session made after the interruption: a rebind on a replacement channel, or a
    /// renewal under a new id on the same channel once its event stream reopened. Facts sent before this
    /// ack may be missing; facts and a quit of the superseded subscription are dropped.
    case watchAck(id: Int, result: Ack)
    case fact(id: Int, json: JSONValue, mark: String?)
    case kick(id: Int)
    /// The session stopped hearing this established watch's channel: the channel was lost and is being
    /// replaced, or its event stream dropped and is reconnecting. No fact reaches the watch until a later
    /// `.watchAck(id:result: .ok)`, and facts sent in between may be lost, so treat state as stale until then.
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

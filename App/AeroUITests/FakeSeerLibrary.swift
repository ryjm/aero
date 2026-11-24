import Foundation

struct FakeSeerCard {
    let id: String
    let title: String
    let front: String
    let back: String
    var author: String?
    var box = 0
    var interval = "~s0"
    var ease = ".2.5"
    var lastReview: Int64?
}

struct FakeSeerDeck {
    let owner: String
    let name: String
    let title: String
    let cards: [FakeSeerCard]
}

/// `/seer/stacks.json` as `state-to-json` writes it (`desk/lib/seer-json.hoon`). The desk derives its queue from our own
/// stacks' `review-items`, keyed by each item's author (`sm2-reviews`), so every queued card sits in both `items` and
/// `review-items` of our own stack of that name. A followed key is our copy of the remote author's card; its face comes
/// from the followed stack (`lookup-stack`).
extension FakeSeerShip {
    static func libraryJSON(own: [FakeSeerDeck], followed: [FakeSeerDeck] = [], queue: [(String, String, String)]) -> String {
        let queued = Set(queue.map { "\($0.0)|\($0.1)|\($0.2)" })
        func item(_ card: FakeSeerCard, owner: String) -> [String: Any] {
            [
                "name": card.id,
                "content": [
                    "note-id": card.id, "author": card.author ?? owner, "title": card.title, "date-created": 1_762_000_000_000,
                    "snippet": String(card.front.prefix(40)), "front": card.front, "back": card.back,
                    "num-comments": 0, "comments": [Any](), "read": true, "pending": false,
                ] as [String: Any],
                "learn": ["ease": card.ease, "interval": card.interval, "box": String(card.box)],
                "last-review": card.lastReview.map { $0 as Any } ?? NSNull(),
            ]
        }
        func stack(_ deck: FakeSeerDeck, own: Bool) -> [String: Any] {
            var items: [String: Any] = [:]
            var review: [String: Any] = [:]
            for card in deck.cards {
                let encoded = item(card, owner: deck.owner)
                items[card.id] = encoded
                if own, queued.contains("\(card.author ?? deck.owner)|\(deck.name)|\(card.id)") { review[card.id] = encoded }
            }
            return [
                "info": [
                    "owner": deck.owner, "title": deck.title, "allow-edit": "none", "date-created": 1_762_000_000_000,
                    "last-modified": 1_763_800_000_000, "filename": deck.name,
                ] as [String: Any],
                "items": items, "review-items": review,
                "contributors": ["mod": "black", "who": [String]()] as [String: Any],
                "subscribers": [String](), "last-update": 1_763_800_000_000,
            ]
        }
        var subs: [String: [String: Any]] = [:]
        for deck in followed {
            subs[String(deck.owner.dropFirst()), default: [:]][deck.name] = stack(deck, own: false)
        }
        let root: [String: Any] = [
            "pubs": Dictionary(uniqueKeysWithValues: own.map { ($0.name, stack($0, own: true)) }),
            "subs": subs,
            "review": queue.map { ["who": $0.0, "stack": $0.1, "item": $0.2] },
        ]
        let data = (try? JSONSerialization.data(withJSONObject: root, options: [.sortedKeys])) ?? Data("{}".utf8)
        return String(decoding: data, as: UTF8.self)
    }

    /// Our own `shared` holds a copy of ~nec's card that ~nec still authors, as a fork leaves it, so the queue key
    /// `[~nec shared remote]` is ours to review while its face comes from the followed stack.
    static let sameNamedStacks = libraryJSON(
        own: [FakeSeerDeck(owner: "~zod", name: "shared", title: "Local stack", cards: [
            FakeSeerCard(id: "local", title: "Local card", front: "Local prompt", back: "Local answer"),
            FakeSeerCard(id: "remote", title: "Remote card", front: "Remote prompt", back: "Remote answer", author: "~nec"),
        ])],
        followed: [FakeSeerDeck(owner: "~nec", name: "shared", title: "Remote stack", cards: [
            FakeSeerCard(id: "remote", title: "Remote card", front: "Remote prompt", back: "Remote answer", box: 4)
        ])],
        queue: [("~nec", "shared", "remote")]
    )

    /// One owned card: grading it completes the session.
    static let single = libraryJSON(
        own: [FakeSeerDeck(owner: "~zod", name: "practice", title: "Practice", cards: [
            FakeSeerCard(id: "only", title: "Only card", front: "Only front", back: "Only back"),
        ])],
        queue: [("~zod", "practice", "only")]
    )

    /// Our copy of ~nec's card is still due, but we no longer follow ~nec's stack: `lookup-stack` finds nothing.
    static let dangling = libraryJSON(
        own: [FakeSeerDeck(owner: "~zod", name: "absent", title: "Absent", cards: [
            FakeSeerCard(id: "gone", title: "Gone card", front: "Gone front", back: "Gone back", author: "~nec"),
        ])],
        queue: [("~nec", "absent", "gone")]
    )

    static let stacks = libraryJSON(
        own: [
            FakeSeerDeck(owner: "~zod", name: "practice", title: "Practice", cards: [
                FakeSeerCard(id: "first", title: "First card", front: "First front", back: "First back"),
                FakeSeerCard(id: "second", title: "Second card", front: "Second front", back: "Second back"),
            ]),
            FakeSeerDeck(owner: "~zod", name: "secondary", title: "Second stack", cards: [
                FakeSeerCard(id: "third", title: "Third card", front: "Third front", back: "Third back"),
            ]),
        ],
        queue: [("~zod", "practice", "first"), ("~zod", "practice", "second"), ("~zod", "secondary", "third")]
    )

    private static let day: Int64 = 86_400_000

    /// A library that reads like a real one: Hoon runes, Urbit basics, a stack whose notes carry Seer's `;>` frontmatter, and a stack followed from another ship whose first card we forked into our own stack of that name.
    static let library = libraryJSON(
        own: [
            FakeSeerDeck(owner: "~zod", name: "hoon-runes", title: "Hoon runes", cards: [
                FakeSeerCard(id: "barcen", title: "Core with arms", front: "What does `|%` build?", back: "A core with no sample: a battery of arms, each written `++  name`, closed with `--`.", box: 2, interval: "~d1", lastReview: 1_763_700_000_000),
                FakeSeerCard(id: "bartis", title: "Gate", front: "What does `|=` produce?", back: "A gate: a core with one arm, `$`, and a sample.\n\n`|=  a=@ud  (add a 1)` is a function that adds one.", box: 1, interval: "~m15", lastReview: 1_763_790_000_000),
                FakeSeerCard(id: "wutcol", title: "Branch on a loobean", front: "How does `?:` branch?", back: "`?:  test  yes  no`. When the test is `%.y` it evaluates `yes`, otherwise `no`."),
                FakeSeerCard(id: "tisfas", title: "Pin a face", front: "What does `=/` do?", back: "It pins a named value onto the subject for the rest of the expression: `=/  x  5  (add x x)` is `10`.", box: 3, interval: "~d3", lastReview: 1_763_500_000_000),
                FakeSeerCard(id: "colhep", title: "Cell", front: "What is `:-`?", back: "It builds a cell from two values. `[a b]` is the irregular form."),
                FakeSeerCard(id: "sigpam", title: "Debug print", front: "When is `~&` useful?", back: "To print a value while a computation runs, without changing its result.", box: 4, interval: "~d9", lastReview: 1_763_000_000_000),
            ]),
            FakeSeerDeck(owner: "~zod", name: "urbit-basics", title: "Urbit basics", cards: [
                FakeSeerCard(id: "arvo", title: "Arvo", front: "What is Arvo?", back: "Urbit's operating system: a pure function from an event and the current state to effects and a new state.", box: 2, interval: "~d1", lastReview: 1_763_710_000_000),
                FakeSeerCard(id: "nock", title: "Nock", front: "What is Nock?", back: "A tiny combinator calculus with twelve rules. Every Urbit program compiles to it."),
                FakeSeerCard(id: "ship-classes", title: "Ship classes", front: "Name the five kinds of ship.", back: "Galaxies, stars, planets, moons and comets, told apart by the size of their address.", box: 5, interval: "~d21", lastReview: 1_762_500_000_000),
                FakeSeerCard(id: "gall", title: "Gall", front: "What does Gall run?", back: "Userspace agents: state machines that answer pokes, watches and scries."),
            ]),
            FakeSeerDeck(owner: "~zod", name: "seer-arch-bridge", title: "Seer architecture: the bridge process", cards: [
                FakeSeerCard(id: "canary", title: "Alignment canary", front: ":-  :~\n  [%author '~zod']\n  [%title 'Alignment canary']\n    ==\n;>\nWhat does check-ship-alignment.mjs verify?", back: ":-  :~\n  [%author '~zod']\n    ==\n;>\nA read-only release canary: every entry of the tool contract, the orientation read, a library read, watermark resume, and an unknown-operation receipt.\n\nExit 0 means aligned, 1 means drift, 2 means a configuration or connectivity problem."),
                FakeSeerCard(id: "catalog", title: "Model catalog", front: ":-  :~\n  [%author '~zod']\n    ==\n;>\nWhere does the bridge learn which models a provider offers?", back: ":-  :~\n  [%author '~zod']\n    ==\n;>\nFrom the provider's catalog, which the ship refreshes when you ask it to. The bridge registers only profiles it can run."),
            ]),
            FakeSeerDeck(owner: "~zod", name: "japanese-kana", title: "Japanese kana", cards: [
                FakeSeerCard(id: "ka", title: "か", front: "How is か read?", back: "ka", author: "~sampel-palnet"),
            ]),
        ],
        followed: [
            FakeSeerDeck(owner: "~sampel-palnet", name: "japanese-kana", title: "Japanese kana", cards: [
                FakeSeerCard(id: "ka", title: "か", front: "How is か read?", back: "ka", author: "~sampel-palnet"),
                FakeSeerCard(id: "sa", title: "さ", front: "How is さ read?", back: "sa", author: "~sampel-palnet"),
                FakeSeerCard(id: "ta", title: "た", front: "How is た read?", back: "ta", author: "~sampel-palnet"),
            ]),
        ],
        queue: [
            ("~zod", "hoon-runes", "bartis"), ("~zod", "urbit-basics", "nock"), ("~zod", "hoon-runes", "wutcol"),
            ("~zod", "seer-arch-bridge", "canary"), ("~zod", "hoon-runes", "colhep"), ("~sampel-palnet", "japanese-kana", "ka"),
            ("~zod", "urbit-basics", "gall"), ("~zod", "seer-arch-bridge", "catalog"),
        ]
    )
}

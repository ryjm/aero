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

    func encoded(owner: String) -> [String: Any] {
        [
            "name": id,
            "content": [
                "note-id": id, "author": author ?? owner, "title": title, "date-created": 1_762_000_000_000,
                "snippet": String(front.prefix(40)), "front": front, "back": back,
                "num-comments": 0, "comments": [Any](), "read": true, "pending": false,
            ] as [String: Any],
            "learn": ["ease": ease, "interval": interval, "box": String(box)],
            "last-review": lastReview.map { $0 as Any } ?? NSNull(),
        ]
    }
}

struct FakeSeerDeck {
    let owner: String
    let name: String
    let title: String
    let cards: [FakeSeerCard]
    /// The stack's `review-items`, a separate map of item snapshots (`desk/sur/seer.hoon` `stack`). Nil derives it as
    /// `add-review-item` fills it for our own cards (`desk/app/seer.hoon:801–810`): each queued card's own item.
    /// A fork sets it explicitly: `%copy-stack` copies the publisher's `review-items` with their authors, while
    /// `update-owner` rewrites only `items[*].content.author` to us (`desk/app/seer.hoon:852–865,2826–2839`).
    var review: [FakeSeerCard]?
    // A subscription can have review snapshots even when it contributes nothing to our queue.
    var queuedIDs: Set<String> = []

    /// `review-items` is `review` when set, else the snapshots of the cards named in `queuedIDs` or `alsoQueued`.
    func encoded(alsoQueued: Set<String> = []) -> [String: Any] {
        let items = Dictionary(uniqueKeysWithValues: cards.map { ($0.id, $0.encoded(owner: owner)) })
        let snapshots = review.map { Dictionary(uniqueKeysWithValues: $0.map { ($0.id, $0.encoded(owner: owner)) }) }
        return [
            "info": [
                "owner": owner, "title": title, "allow-edit": "none", "date-created": 1_762_000_000_000,
                "last-modified": 1_763_800_000_000, "filename": name,
            ] as [String: Any],
            "items": items,
            "review-items": snapshots ?? items.filter { queuedIDs.contains($0.key) || alsoQueued.contains($0.key) },
            "contributors": ["mod": "black", "who": [String]()] as [String: Any],
            "subscribers": [String](), "last-update": 1_763_800_000_000,
        ]
    }
}

/// `/seer/stacks.json` as `state-to-json` writes it (`desk/lib/seer-json.hoon`). The desk derives its queue from our own
/// stacks' `review-items`, keyed by each snapshot's author (`sm2-reviews`, `desk/app/seer.hoon:5602–5608`), not from
/// `items`. In a fork the two disagree: `items` holds our copy, authored by us, and `review-items` the snapshot still
/// authored by the remote ship, whose key `[remote stack item]` takes its face from the followed stack (`lookup-stack`).
extension FakeSeerShip {
    static func libraryJSON(own: [FakeSeerDeck], followed: [FakeSeerDeck] = [], queue: [(String, String, String)]) -> String {
        let queued = Set(queue.map { "\($0.0)|\($0.1)|\($0.2)" })
        func ownedStack(_ deck: FakeSeerDeck) -> [String: Any] {
            let due = deck.cards.lazy.filter { queued.contains("\($0.author ?? deck.owner)|\(deck.name)|\($0.id)") }
            return deck.encoded(alsoQueued: Set(due.map(\.id)))
        }
        var subs: [String: [String: Any]] = [:]
        for deck in followed {
            subs[String(deck.owner.dropFirst()), default: [:]][deck.name] = deck.encoded()
        }
        let root: [String: Any] = [
            "pubs": Dictionary(uniqueKeysWithValues: own.map { ($0.name, ownedStack($0)) }),
            "subs": subs,
            "review": queue.map { ["who": $0.0, "stack": $0.1, "item": $0.2] },
        ]
        let data = (try? JSONSerialization.data(withJSONObject: root, options: [.sortedKeys])) ?? Data("{}".utf8)
        return String(decoding: data, as: UTF8.self)
    }

    /// Our own `shared` is a fork of ~nec's: `items` holds our copy, rewritten to our authorship, and `review-items`
    /// the publisher's snapshot, still authored by ~nec (`desk/app/seer.hoon:852–865,2826–2839`; the desk asserts the
    /// local author at `desk/tests/seer.hoon:1301–1311`). The SM-2 key `[~nec shared remote]` comes from the snapshot
    /// (`sm2-reviews`) and its face from the followed stack, which ~nec has since edited: the followed text ("Remote …")
    /// differs from our copy ("Forked …"), so each surface shows which map it read. ~nec's `extra` is not ours and not
    /// due; copying it is the direct %new-item command that succeeds (`desk/tests/seer.hoon:2276–2290`).
    static let sameNamedStacks = libraryJSON(
        own: [FakeSeerDeck(owner: "~zod", name: "shared", title: "Local stack", cards: [
            FakeSeerCard(id: "local", title: "Local card", front: "Local prompt", back: "Local answer"),
            FakeSeerCard(id: "remote", title: "Forked card", front: "Forked prompt", back: "Forked answer"),
        ], review: [
            FakeSeerCard(id: "remote", title: "Forked card", front: "Forked prompt", back: "Forked answer", author: "~nec"),
        ])],
        followed: [FakeSeerDeck(owner: "~nec", name: "shared", title: "Remote stack", cards: [
            FakeSeerCard(id: "remote", title: "Remote card", front: "Remote prompt", back: "Remote answer", box: 4),
            FakeSeerCard(id: "extra", title: "Extra card", front: "Extra prompt", back: "Extra answer"),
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

    /// Our fork of ~nec's card is still due by ~nec's review snapshot, but we no longer follow ~nec's stack:
    /// `lookup-stack` finds nothing (`desk/app/seer/index.hoon:4734–4737`).
    static let dangling = libraryJSON(
        own: [FakeSeerDeck(owner: "~zod", name: "absent", title: "Absent", cards: [
            FakeSeerCard(id: "gone", title: "Gone card", front: "Gone front", back: "Gone back"),
        ], review: [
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

    /// A library that reads like a real one: Hoon runes, Urbit basics, a stack whose notes carry Seer's `;>` frontmatter, and a stack followed from another ship whose first card we forked into our own stack of that name. As for `sameNamedStacks`, our forked `ka` is ours in `items` and ~sampel-palnet's in `review-items`, and the publisher has since reworded its card.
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
                FakeSeerCard(id: "ka", title: "か", front: "Read か aloud.", back: "ka"),
            ], review: [
                FakeSeerCard(id: "ka", title: "か", front: "Read か aloud.", back: "ka", author: "~sampel-palnet"),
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

# First native module

## Problem

Aero can decide to open a charge natively. A native screen can't do anything useful once it is open.

The decision path is complete. `nativeManifest(for:)` GETs `/apps/<base>/aero.json` for a glob or `<site path>/aero.json` for a site app. It does not follow redirects. A 404, a 3xx, HTML, or bad JSON gives nil, and the charge opens on the web. A 5xx throws. `NativeRegistry.resolve(charge:manifest:)` returns the module or nil. `Destination.choose(charge:module:ship:)` returns `.native(screen)` only when the module casts to `NativeScreen`. `ShipShell.open(_:)` then sets `opened`.

What a module can do once it is open is the missing part. Today's code has three gaps.

- `NativeModule` exposes only `id: ModuleID` and `version: ModuleVersion`. `NativeScreen` adds `@MainActor func makeView() -> AnyView`. `makeView()` takes no arguments, so a native screen has no way to read from the ship. It has no session, no scry, and no subscribe.
- `ShipShell` holds the session behind `protocol ShipSession`. That protocol has `login`, `ship`, `charges`, `nativeManifest`, and `urbauth`. It has no scry, poke, subscribe, or GET. If the shell wanted to pass ship access down, it has none to pass.
- `ShipShell.disconnect()` sets `session = nil` without calling `AeroSession.close()`. An open channel is left for Eyre to time out. `closeOpened()` clears `opened` and leaves alone any ship state a screen created.

No real module exists either. `AeroApp` ships `try! NativeRegistry([])`. `ProbeScreen` in `AeroTests` is the only `NativeScreen`, and it is test-only.

The SDK also has a gap in what it has proven against a real ship. Earlier live probes on ~master subscribed to docket and contacts. Both sent only subscribe acks and never a fact. The SDK has never parsed a real Eyre fact from a ship.

`AeroSession` already has most of what a module needs: `scry(app:path:)`, `poke(app:mark:json:ship:)`, `subscribe(app:path:ship:)`, `unsubscribe(_:)`, and `close()`. Internally `requestJSON(path:method:body:auth:)` does an authenticated JSON request with re-login. There is no public GET for an app's own HTTP route.

## Usage

The shell opens a charge the same way it does today. The only difference is that a native open now carries a context.

    @State private var shell = ShipShell(
        registry: try! NativeRegistry([try! SeerModule()]),
        codes: KeychainCodeStore(),
        addresses: DefaultsAddressStore()
    )

    await shell.open(seerCharge)

    switch shell.opened {
    case let .native(screen, context):
        screen.makeView(context)
    case let .web(seed):
        ShipWebView(seed: seed)
            .id(seed.token)
    case nil:
        EmptyView()
    }

A module author writes a screen against `NativeContext`. The screen reads through `context.access`. It never ends a watch itself.

    struct SeerModule: NativeScreen {
        let id: ModuleID
        let version: ModuleVersion

        init() throws {
            id = try ModuleID("seer")
            version = try ModuleVersion("1.0.0")
        }

        @MainActor func makeView(_ context: NativeContext) -> AnyView {
            AnyView(SeerScreen(context: context))
        }
    }

    struct SeerScreen: View {
        let context: NativeContext
        @State private var due: Int?
        @State private var queue: [SeerCard] = []

        var body: some View {
            ReviewDeck(due: due, cards: queue, openWeb: context.openWeb)
                .task { await load() }
        }

        private func load() async {
            do {
                let stacks = try await context.access.fetchJSON(path: try ShipPath("/seer/stacks.json"))
                guard let parsed = SeerStacks(stacks) else { return context.openWeb() }
                queue = parsed.reviewQueue
                let tile = try await context.access.subscribe(
                    app: try Term("seer"),
                    path: try ShipPath("/seertile"),
                    ship: nil
                )
                for try await event in tile.events {
                    if let count = SeerTile(event)?.review { due = count }
                }
            } catch {
                context.openWeb()
            }
        }
    }

The screen does not call `unsubscribe`. When the user leaves, the shell calls `end()` on the scope behind `context.access`. This attempts to unsubscribe the `/seertile` watch and rejects new calls. Teardown is best effort: pending operations may still finish, and a failed unsubscribe can leave a watch until session cleanup. The `catch` may run after the user leaves, but stream termination can also finish iteration normally. `openWeb` does nothing once its scope has ended, so a late call cannot open a web view the user did not ask for.

## Picking the module

Three installed apps could be the first module.

| App | Moons | Facts on watch | JSON reads | Native gain |
| --- | --- | --- | --- | --- |
| Seer 0.2.0 | ~master, ~dister | `/seertile` gives `{"review": N}` at once | `/seer/stacks.json` and others over HTTP | One-handed card loop, flip, swipe, haptics, live due count |
| Pals 1.0.17 | ~dister | `/targets` and `/leeches` give one fact per ship | `%noun` scries only | Native friend list with sigils and a share sheet |
| Bide | ~master | None. `on-watch` takes only `/http-response` | `/x/state` and `/x/defs` | Game UI with haptics |

Seer is a spaced repetition app. A review session is a one-handed card loop. Native gives a card flip, swipe, and haptics, with no page reload between cards. The `/seertile` fact gives a live due count. Later work could put that count in a widget or a badge. Push is out of scope in v1.

Pals gains less. It is ~paldev's app, served by rudder at `/pals`, so serving `aero.json` means changing someone else's agent. Bide's state JSON is large and its core loop is all writes. It also sends no facts, so it would not prove the subscribe path.

Toil sends many JSON facts on watch. Its facts are huge, its wasm web client already has a phone layout, and its core loop is prompts that cost provider tokens. Groups is too big, and Tlon owns it.

We pick Seer. It is on both moons, it gives a real JSON fact on subscribe with no poke, and its review loop is the kind of thing native does better.

## Module boundary designs

The boundary is what every later module copies. Three designs were considered.

### Design A, narrow handle

AeroKit gets a protocol that `AeroSession` conforms to. The screen takes it directly.

    public protocol ShipAccess: Sendable {
        func scry(app: Term, path: ShipPath) async throws -> JSONValue
        func fetchJSON(path: ShipPath) async throws -> JSONValue
        func subscribe(app: Term, path: ShipPath, ship: Ship?) async throws -> Subscription
        func unsubscribe(_ subscription: Subscription) async throws
    }

    protocol NativeScreen: NativeModule {
        @MainActor func makeView(access: any ShipAccess, charge: Charge) -> AnyView
    }

The module owns teardown. SwiftUI `.task` cancellation ends the stream, and ending the stream unsubscribes.

Ruled out:

- A module calling `login`, `close`, or `urbauth`.

Still possible:

- A subscription that outlives the screen. An unstructured `Task` or a model object that stays alive keeps its watch. It can keep calling the ship after the user left.

This is the smallest diff. It depends on consumer teardown. When a stream terminates, `subscriberEnded` sends an unsubscribe. Tests now cover cancellation before and after `subscribe` returns, plus dropping a scoped stream without a reader. The narrow handle still leaves every module author responsible for teardown.

### Design B, shell-owned feeds

The module declares the data it wants. The shell does all IO.

    protocol NativeScreen: NativeModule {
        associatedtype Model: Sendable
        static var feeds: [Feed] { get }
        static func reduce(_ model: Model, _ update: FeedUpdate) -> Model
        @MainActor func makeView(_ model: Model) -> AnyView
    }

    enum Feed {
        case scry(Term, ShipPath)
        case watch(Term, ShipPath)
        case fetch(ShipPath)
    }

Ruled out:

- Any IO done by the module.
- Any leak, since the module holds nothing that talks to the ship.

Writes need an intent enum that the shell turns back into poke calls. That is the effect list 0003 rejected. The associated type breaks `any NativeScreen` in the registry and in `Opened`, so both need a type-erasing box. This design has the biggest surface.

### Design C, scoped access owned by the shell

AeroKit gets the same `ShipAccess` as Design A, plus an actor that scopes it.

    public protocol ShipAccess: Sendable {
        func scry(app: Term, path: ShipPath) async throws -> JSONValue
        func fetchJSON(path: ShipPath) async throws -> JSONValue
        func subscribe(app: Term, path: ShipPath, ship: Ship?) async throws -> Subscription
        func unsubscribe(_ subscription: Subscription) async throws
    }

    extension AeroSession: ShipAccess {}

    public actor ModuleScope: ShipAccess {
        public init(_ access: any ShipAccess)
        public func end() async
    }

The app passes the scope inside a context.

    protocol NativeScreen: NativeModule {
        @MainActor func makeView(_ context: NativeContext) -> AnyView
    }

    @MainActor struct NativeContext {
        let charge: Charge
        let ship: Ship
        let access: ModuleScope
        let openWeb: @MainActor () -> Void
    }

    enum Opened {
        case native(any NativeScreen, NativeContext)
        case web(WebSeed)
    }

Ruled out:

- A native screen with no ship access.
- New calls through the scope after the shell ends it.
- A module calling `login`, `close`, or `urbauth`.
- A native `Opened` without a ready session. The scope is only built inside `.ready`.

This costs one small actor and one new public method. My estimate is a diff about the size of PR #8. Teardown lives in one place.

### Comparison

| | A, narrow handle | B, shell-owned feeds | C, scoped access |
| --- | --- | --- | --- |
| Module can read the ship | Yes | Through declared feeds | Yes |
| Module can call `login`, `close`, `urbauth` | No | No | No |
| Watch can outlive the screen | Yes | No | Yes, while operations are pending or cleanup fails |
| Calls after the user left | Possible | No | New calls after end throw `AeroError.closed`; admitted work and cleanup may finish |
| Teardown owner | Each module | Shell | Shell |
| Consumer stream termination | Module owns teardown | No consumer-owned watch stream | Tested drop/cancel/finish cleanup, plus shell-owned best-effort `end()` |
| Writes | Direct calls | Intent enum | Direct calls, added later |
| `any NativeScreen` still works | Yes | Needs a box | Yes |
| Size | Smallest | Largest | One actor, one method |

### Pick

We pick C. The boundary is the contract every later module copies. C puts teardown in the shell, where 0003 already put the open token, and adds tested consumer-stream cleanup through a forwarding task. A is smaller but leaves teardown to each module. B rebuilds the effect list 0003 rejected.

## Shape

### `ShipAccess`

`ShipAccess` is the only way a module talks to the ship. It lives in AeroKit and is `Sendable`.

- `scry`, `fetchJSON`, `subscribe`, and `unsubscribe` are the whole surface.
- `poke` is not on `ShipAccess` in the first PRs. It is added with the grading PR, together with the attempt-state rules from #9.
- `AeroSession` conforms with no new behavior beyond `fetchJSON`.

### `fetchJSON`

`AeroSession.fetchJSON(path:)` is new and public. It is an authenticated GET of the ship's own HTTP route, such as `/seer/stacks.json`.

    public func fetchJSON(path: ShipPath) async throws -> JSONValue

- It is built on the existing internal JSON request and authentication helpers.
- It sends the `urbauth-~ship` cookie and never follows redirects.
- On a 401, 403, or a 3xx Location resolving to the same ship's `/~/login`, it re-logs in once and retries. A second login redirect throws `unauthorized`. Other 3xx responses throw `http(status:body:)`.
- Login redirect Locations may be relative, including `/~/login?redirect=/seer/stacks.json`, or absolute. Matching the resolved path and origin treats them as a 401; the query does not affect classification. Other redirects remain HTTP failures even when FoundationNetworking delivers an empty response body.
- It returns the decoded body as `JSONValue`. An empty successful body returns `.null`, matching `requestJSON`. A non-empty body that is not JSON throws `AeroError.invalidJSON`.

### `ModuleScope`

`ModuleScope` wraps any `ShipAccess` and admits calls only while open.

- Each subscription forwards through the scope's own termination-aware stream. It records the forwarding task by token, without retaining the returned consumer stream. Dropping that stream, cancelling its reader, or underlying termination prunes the record and attempts unsubscribe before cancelling the forwarding task.
- `end()` attempts to unsubscribe each recorded watch. Successful unsubscribes finish their consumer streams. Failure does not stop cleanup of other watches; session close-time DELETE is the backstop. A failed end unsubscribe may leave the watch and its forwarding task alive until session cleanup.
- Events already buffered in the wrapper stream survive teardown and may still be yielded after `unsubscribe` or `end`. Consumers needing screen-lifetime delivery must also cancel their reading task.
- `end()` is idempotent. A second call sends nothing and does not join cleanup already in progress.
- After `end()`, every new call throws `AeroError.closed` without sending a request. Reads admitted before end may finish.
- A subscribe that was in flight when `end()` ran is unsubscribed best effort if it succeeds later, and its caller gets `AeroError.closed`. An underlying subscribe error passes through unchanged. `end()` does not wait for pending watch acknowledgements.
- Explicit `unsubscribe` of an unowned subscription is a no-op while open. An owned subscription is removed before awaiting the request. Failure restores ownership only while the scope and consumer remain open; otherwise one best-effort cleanup attempt runs before the original error is rethrown.
- Ending a scope does not close the underlying session or end watches owned by another scope.

### `NativeContext`

`NativeContext` is what a screen receives. It is built by the shell and only by the shell.

- `charge` and `ship` say what is open and where.
- `access` is the `ModuleScope` for this open.
- `openWeb` replaces the native screen with the web view for the same charge.

### Shell lifecycle

`ShipSession` gains one method.

    func access() -> any ShipAccess

`ShipShell` owns every scope.

- `open` builds one `ModuleScope` per native open, and only while the shell is `.ready`.
- When the open token is replaced, the shell calls `end()` on the previous scope.
- `closeOpened()` calls `end()` on the current scope before it clears `opened`.
- `disconnect()` calls `end()` on the current scope, then `close()` on the session, then sets `session = nil`. This fixes gap 2.
- A web open builds no scope.

### Web fallback

There are two fallbacks. The static one is unchanged from 0002.

- A registered version below `minVersion` resolves to nil. The web view opens with no message.
- A manifest that is missing, redirected, HTML, or bad JSON gives nil. The web view opens.

The runtime fallback is new.

- `NativeContext.openWeb` runs the same `WebSeed` path as a nil module for the same charge.
- `openWeb` calls `end()` before loading the web view. This rejects new native calls and attempts watch cleanup, not a strict teardown barrier. Pending operations or failed unsubscribes may outlive the native screen; session cleanup remains the backstop.
- `openWeb` does nothing after its scope has ended, or after the open token has moved on. A late call from a cancelled task cannot replace what the user opened next.
- A module that cannot decode the ship's JSON calls `openWeb`. The user sees the web view instead of an error screen.

## Seer data

Seer's agent binds `/seer` and `/apps/seer`. Its site href is `/apps/seer`, so the manifest path is `/apps/seer/aero.json`. Today that path falls through `web-get` to `not-found:gen`. It is a 404, so the shell opens the web view. That is correct by the 0002 contract.

The module reads two things. The due count comes from a watch.

    subscribe(app: "seer", path: "/seertile", ship: nil)

`on-watch /seertile` gives a `%json` fact at once, built by `make-tile-json`. It is re-sent when review state changes.

    {"review": 165}

The count covers review items across all stacks. On ~master the scry `/agent-context` reports 165 cards queued for review, so the first fact is expected to carry 165. Gall delivers this fact during the agent's own `on-watch` with an explicit path. That the watcher receives it is inferred from Gall. PR 1 proves it live.

The review queue comes from an HTTP route.

    fetchJSON(path: "/seer/stacks.json")

It returns `state-to-json`.

    {
        "pubs": {
            "<stack>": {
                "info": ...,
                "review-items": { "<item>": <item-json> },
                "items": { ... }
            }
        },
        "subs": ...,
        ...
    }

Each item is shaped like this.

    {
        "content": { "note-id": ..., "author": ..., "title": ..., ... },
        "learn": { "ease": ..., "interval": ..., "box": ... },
        "last-review": ...,
        "name": ...
    }

Two other routes exist and are not used in v1.

- `GET /seer/update-review.json` returns `[{"who", "stack", "item"}]`.
- `GET /seer/learn/<stack>/<item>.json` returns that item's learn status.

The module uses `fetchJSON` because Seer's scries are mostly `%noun` marks (`stacks`, `review`, `all`). Eyre's JSON scry cannot read the card list. The JSON scry `/agent-context` returns metadata and counts only. On ~master it reports 10 stacks and 165 cards, all 165 queued for review.

Grading a card is a write. The web form POSTs `/apps/seer/actions/answer` with owner, stack, item, and answer. The `%seer-action` mark grabs JSON through `json-to-command`, a schema-versioned command with an epoch and an operation id. Grading is out of scope for the read-only first module.

## Tradeoffs accepted

- We accept one new actor and one new public method in AeroKit, in exchange for teardown that lives in one place.
- We accept that a module cannot poke in v1, in exchange for a first module that cannot change ship state.
- We accept that Seer opens on the web in the shipping app until the ship serves `aero.json`, in exchange for no ship change before the native screen is proven.
- We accept that Seer needs a small change to serve `aero.json`, in exchange for proving the contract on an app that is in real use.
- We accept reading Seer's card list over its HTTP route instead of a scry, in exchange for JSON today without changing Seer's marks.
- We accept a silent fall to the web view when Seer's JSON does not decode, in exchange for no error screen the user can do nothing about.
- We accept that Linux cannot run the shell and screen tests, in exchange for keeping those types in the app target where SwiftUI lives.

## Delivery

Each PR is small, written tests first, and authored only as Jake Miller.

1. **AeroKit adds `fetchJSON(path:)`, `ShipAccess`, and `ModuleScope`.**
   Proof is FakeEyre tests. A fetch sends the cookie and re-logs in once on 401 or 403. `end()` unsubscribes every live watch on the fake ship. Calls after `end()` throw `AeroError.closed`. `end()` during an in-flight subscribe unsubscribes when the subscribe lands. `end()` twice sends one unsubscribe per watch. A new test covers the stream-drop unsubscribe.
   Verified with Linux and macOS `swift test`. Then live and read-only on ~master. Fetch `/seer/stacks.json` and check for 10 stacks. Subscribe `/seertile` through a scope and receive a `{"review": N}` fact. This is the first real Eyre fact the SDK parses. Call `end()` and confirm Eyre drops the watch. Delete the test channel after.

2. **The app adds `NativeContext` and the shell scope lifecycle.**
   Adds `makeView(_:)` and `Opened.native(screen, context)`. The shell ends the scope on replace, on close, and on disconnect. `disconnect()` closes the session. `ProbeScreen` takes the context.
   Proof is shell tests with a fake `ShipAccess` that counts unsubscribes.
   Verified in the macOS CI `ios` job. Linux cannot run these.

3. **The app adds Seer decoding.**
   Pure parsers for `/seer/stacks.json` and the `/seertile` fact. Fixtures are captured read-only from ~master and committed after removing anything private. A decode failure is a value, not a crash.
   Verified in the macOS CI `ios` job only.

4. **The app adds the Seer screen.**
   Due count from `/seertile`, review queue from `/seer/stacks.json`, card flip front and back, read-only. `Open on web` calls `openWeb`. Registers `SeerModule` at 1.0.0 in `AeroApp`.
   Proof is a UI test with a fake session whose fake ship serves `aero.json`, and a second one with `minVersion` 2.0.0 that opens the web view.
   Verified in the macOS CI `ios` job. Then live with a simulator pass on a Mac that can reach ~master. Until the ship serves `aero.json`, the shipping app still opens Seer on the web, which is correct.

5. **Seer serves `/apps/seer/aero.json`. This is ship-side and gated.**
   See the next section.
   Verified live with a pass that shows Seer open natively on ~master and on ~dister.

6. **Grading comes later and is gated.**
   Adds `poke` to `ShipAccess` with the attempt-state rules from #9.
   Needs the yes in the next section before any live test.

## Ship-side work that needs Jake

Each item changes a ship. Each needs Jake's yes. Each goes through the ship bots, never through Aero agents directly, and never on ~littel-wolfur.

- **Seer `aero.json` route.** Add a `web-get` route in the seer agent in ryjm/srrs. It answers `/apps/seer/aero.json` with `application/json` and this body.

      {"module":"seer","minVersion":"1.0.0"}

  Seer is a site app, so the file cannot be a static glob file. This is a commit to the srrs repo, then a commit and a revive on the seer desk of ~master and ~dister.
- **Grading tests.** Any grading test on ~master writes card state. It needs a yes and should use a throwaway stack.
- **Optional test desk.** If Jake prefers not to touch Seer, a test-only desk on ~master could serve `aero.json` for a fake module. We do not recommend this. It proves the contract against an app nobody uses.

## Open questions

1. Is Seer the right first module, given it is Jake's own app and needs a small Seer change to serve `aero.json`?
2. May the ship bots add the `aero.json` route to Seer in ryjm/srrs and install it on the seer desk of ~master and ~dister when PR 4 is green?
3. Is grading, a write to Seer state, in scope for the first module? May tests grade a throwaway stack on ~master?
4. Should Seer's `aero.json` `minVersion` move with Seer's JSON format? That way a Seer change that breaks the native parser bumps it, and old Aero builds fall back to the web view.

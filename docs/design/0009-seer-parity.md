# Seer parity

Native Seer in Aero should do what a person can do in the web %seer. This document derives the feature list from the desk source, names the native design, records the RWKV decision, and keeps the decision trail.

## Depth prompt

The task ran the ambitious-mode Depth prompt on Jake's words, "now we need to enhance the aero swift native version - it needs to have parity with the web version in terms of functionality. use ambitious mode, we want this looking pristine".

> I want a deeper version of this task, not a bigger one. Before rewriting it: (1) say what a top professional in this field would do here that I'm not asking for; (2) name the rawest material they would start from instead of what has already been digested for me; (3) name the specific methods and tools they would use; (4) say what, other than you or me, would show the result is right. Then rewrite my prompt to ask for exactly that.

1. **What a top professional would do that the prompt does not ask for.** Treat the ship as the contract, not the web layout. Derive the feature list from the agent's routes and handlers. Send native writes through the same entry point the browser uses, so they carry the same authority, idempotency and receipts. Find the side effects a JSON-only client would silently skip, such as the review page stamping when a card was shown. Decide in writing which features stay on the web and why. Prove accessibility with audits, not by eye.
2. **The rawest material.** The Hoon source: `web-get` and `web-post` in `desk/app/seer.hoon`, `apply-command` and `apply-seer-action`, the JSON encoders in `desk/lib/seer-json.hoon`, `desk/lib/seer-read.hoon` and `desk/lib/seer-effects.hoon`, the Sail renderers in `desk/app/seer/index.hoon`, the loader `desk/lib/web/rwkv-loader.js`, and the desk tests that pin authority rules. Behaviour on the simulator itself, not claims about it.
3. **Methods and tools.** A parity matrix with `file:line` for every row. Typed Swift values parsed at the boundary. A fake ship that speaks the agent's real wire formats, used by unit tests, UI tests and screenshots. Swift Testing for decoders and state machines, XCUITest for flows, `performAccessibilityAudit` in light, dark and the largest text size. Probes on the simulator for JavaScriptCore and WebKit. A stub wasm engine that implements the RWKV engine ABI so the real loader can run end to end.
4. **Outside judges.** The ship's own receipts and its desk tests. The ship's loader bytes running unmodified in WebKit and posting the same body Node posts. Test results from the simulator, counted from the result bundle. Screenshots. Jake's review.

**Rewritten prompt.** Make native Seer in Aero do everything a person can do in the web %seer, using the ship as the contract. Derive a parity matrix from the desk's routes, handlers and renderers, with `file:line` for each row. Send every write through the operator form routes the browser uses, with an idempotent operation id and a receipt that confirms the result. Keep RWKV scheduling byte-identical by running the ship's own loader in WebKit. Show the web's information in native SwiftUI idioms. Prove each slice on the simulator with a fake ship that speaks the real formats, unit and UI tests, accessibility audits, and screenshots in light and dark. Leave a feature on the web only with a written reason.

## What the desk source says

These findings shape every native slice. Each is backed by source and, where marked, by a measurement.

- **Channel pokes are not operator actions.** `trusted-operator` (`desk/app/seer.hoon:2512`) accepts only `sap` paths `/gall/hood`, `/gall/dojo`, `/gall/seer`, `/gall/seer-cli` and `/dill`. Eyre's deals carry `sap` `/eyre` (`from-eyre`, `desk/app/seer.hoon:155`). `apply-command` then refuses every non-planner action with `unauthorized` / `operator-entrypoint-required` (`desk/app/seer.hoon:2588`). The desk test `test-planner-transport-cannot-grant-operator-actions` (`desk/tests/seer.hoon:1488`) proves a grade sent that way is refused and the card's box stays 0. The browser's form routes call `web-command` with `operator-authorized %.y` (`desk/app/seer.hoon:1656`). Native writes therefore use those routes. `ShipAccess.request` already does an authenticated form POST, so the SDK needs no `poke`.
- **Every form carries an envelope.** `identify-posts` (`desk/app/seer/index.hoon:164`) adds a hidden `operation-id` and `idempotency-epoch` to every POST form. `web-command` refuses an empty or over-128-byte operation id (`desk/app/seer.hoon:1661`). `apply-command` ignores a repeat of `[epoch operation]` (`desk/app/seer.hoon:2556`), so a retry with the same id never applies twice. New capture, change, source and question ids derive from the envelope (`form-id`, `desk/app/seer.hoon:1592`).
- **The answer route returns a page, not a result.** `apply-web-action` renders the next page with a notice (`desk/app/seer.hoon:1636`). The structured result is `GET /apps/seer/operation-result` (`desk/app/seer.hoon:965`), which returns `receipt-json` and reports a miss as `outcome-unknown` / `receipt-not-found` (`desk/lib/seer-effects.hoon:562`).
- **Showing a card has a side effect.** `stamp-shown` records when the review page first renders its head card (`desk/app/seer.hoon:1737`). `%answered-item` logs that time as `shown-at` (`desk/app/seer.hoon:2848`), and RWKV uses `answered_at - shown_at` as the answer time (`RWKV.md`, Replay). A client that never renders `/apps/seer/review` logs every answer as shown when answered. The answer POST renders the review page, so it stamps the next head itself.
- **Most AI state is readable as JSON, some is not.** `agent-read` (`desk/lib/seer-read.hoon:7`) serves stacks, cards, captures, proposals, questions, changes, contexts, logins and models as JSON, keyed by a jammed query noun in `@uv`. It blanks the sign-in link, one-time code and failure message (`desk/lib/seer-read.hoon:581`). The Activity receipt list, shared clay paths, other ships' manifests, the clay desk list and file walk, staleness badges and the saved-copy inventory exist only in rendered HTML.
- **No web form edits a card or renames a stack.** `%edit-item` and `%edit-stack` are reachable only through assistant change plans (`desk/app/seer.hoon:1069-1590` has no route for either). There is no unsubscribe form. Settings has no RWKV controls; `%set-rwkv-config` is a dojo poke (`RWKV.md`, Configuration), which a channel poke cannot send.

## Parity matrix

"Native today" is `458bf9b`. "Plan" names the branch. "Verified by" names the check that proves the row, and is updated as each gate passes. Web paths are relative to `srrs/`.

### Review

| Feature | Web source | Native today | Plan | Verified by |
| --- | --- | --- | --- | --- |
| Review queue in ship order, head card only | `desk/app/seer/index.hoon:4667`, `desk/app/seer.hoon:5492` | Read-only deck by stack, any order | 1 | Session unit tests; UI test grades in queue order |
| Grade Again, Hard, Good, Easy | `desk/app/seer/index.hoon:5233`, `desk/app/seer.hoon:1192` | None | 1 | Fake ship records `answer` fields; UI test |
| Shown-at stamping before grading | `desk/app/seer.hoon:1737`, `:2848` | None | 1 | Fake ship counts review renders; session unit tests |
| Flip and hide the answer | `desk/app/seer/index.hoon:4762` | Flip | 1 | UI test |
| Card origin, title, box | `desk/app/seer/index.hoon:4742` | Title, box | 1 | UI test |
| `;>` body stripping | `desk/app/seer/index.hoon:6666` | Different rule (`:-  :~` header) | 1 | Unit test with the web's byte rule |
| Session tally and progress | `desk/app/seer/index.hoon:1636` | None | 1 | Session unit tests |
| Empty state and five-second refresh | `desk/app/seer/index.hoon:4700` | "All caught up" | 1 | UI test |
| Session complete line | `desk/app/seer/index.hoon:1773` | None | 1 | Session unit tests |
| Keys: space, 1-4 | `desk/app/seer/index.hoon:1961` | None | 1 | Hardware keyboard shortcuts on the grade and flip buttons |
| Live due count | `desk/app/seer.hoon:5333` | `/seertile` | 1 | Existing UI test, kept |
| Grading a followed stack's card copies it | `desk/app/seer.hoon:2840` | None | 1 | Ship-side effect; native sends the same route |
| Review assistant panel | `desk/app/seer/index.hoon:4786` | None | 4 | UI test |

### Library, stacks, shared

| Feature | Web source | Native today | Plan | Verified by |
| --- | --- | --- | --- | --- |
| Library list with card counts | `desk/app/seer/index.hoon:5254` | Due piles only | 2 | UI test |
| New stack | `desk/app/seer/index.hoon:5563`, `desk/app/seer.hoon:1112` | None | 2 | Fake ship records fields; duplicate id message |
| Stack page header and card list sorted by id | `desk/app/seer/index.hoon:5365`, `:5417` | None | 2 | UI test |
| Card front and back | `desk/app/seer/index.hoon:5677` | Deck | 2 | UI test |
| Add card | `desk/app/seer/index.hoon:5628`, `desk/app/seer.hoon:1122` | None | 2 | Fake ship records fields |
| Delete card, confirmed | `desk/app/seer/index.hoon:6636` | None | 2 | UI test confirms |
| Review next (raise card) | `desk/app/seer/index.hoon:6627` | None | 2 | Fake ship records fields |
| Start review (queue stack) | `desk/app/seer/index.hoon:5398` | None | 2 | UI test lands in review |
| Delete stack, confirmed | `desk/app/seer/index.hoon:5666` | None | 2 | UI test confirms |
| Owner-only controls hidden on followed stacks | `desk/app/seer/index.hoon:5395` | n/a | 2 | UI test |
| Shared list | `desk/app/seer/index.hoon:5302` | None | 2 | UI test |
| Follow a stack (import) | `desk/app/seer/index.hoon:5591`, `desk/app/seer.hoon:1571` | None | 2 | Fake ship records fields |
| Copy a followed stack | `desk/app/seer/index.hoon:5408`, `desk/app/seer.hoon:1581` | None | 2 | Fake ship records fields |
| Missing stack page | `desk/app/seer/index.hoon:5369` | n/a | 2 | Unit test |
| Search and filter | none on the web | None | 2 | Native addition: filter cards by title and text |
| Stack and card sources | `desk/app/seer/index.hoon:5720` | None | 4 | UI test |
| Shared with other ships | `desk/app/seer/index.hoon:5433` | None | 7 | HTML-only state; see Gaps |
| Clay picker, stack-browse `desk`, `q`, `pick` | `desk/app/seer/index.hoon:5933`, `desk/app/seer.hoon:1922` | None | 7 | HTML-only state; see Gaps |
| Another ship's shared files | `desk/app/seer/index.hoon:6003`, `desk/app/seer.hoon:1325` | None | 7 | HTML-only state; see Gaps |

### Assistant

| Feature | Web source | Native today | Plan | Verified by |
| --- | --- | --- | --- | --- |
| Ask about a card or edit it | `desk/app/seer/index.hoon:6313`, `desk/app/seer.hoon:1376` | None | 4 | Fake ship records fields; UI test |
| Question history, answers, edit before and after | `desk/app/seer/index.hoon:6391` | None | 4 | Decoder tests from `agent-read` |
| Retry, dismiss, cancel a request | `desk/app/seer.hoon:1512`, `:1527`, `:1098` | None | 4 | Fake ship records fields |
| Sources to include, size limits | `desk/app/seer/index.hoon:6361`, `:844` | None | 4 | Unit test of form fields |
| Add a note, ship file or web page source | `desk/app/seer/index.hoon:6076`, `desk/app/seer.hoon:1284` | None | 4 | Fake ship records fields |
| Rename, remove, retry, refresh, sharing permissions | `desk/app/seer/index.hoon:874`, `desk/app/seer.hoon:1086-1323` | None | 4 | Fake ship records fields |
| Inbox: card drafts and proposals | `desk/app/seer/index.hoon:4512`, `:4576` | None | 5 | UI test approves with preview digest |
| Inbox: change requests and previews | `desk/app/seer/index.hoon:4329`, `:4441` | None | 5 | UI test applies with preview digest |
| Draft new cards, request a change | `desk/app/seer/index.hoon:4238`, `:4265` | None | 5 | Fake ship records fields |
| Prepared sources (packet) panel | `desk/app/seer/index.hoon:330` | None | 5 | Decoder test |
| Provider accounts | `desk/app/seer/index.hoon:4890` | None | 6 | Orientation `providers` decoder test |
| Provider sign-in steps | `desk/app/seer/index.hoon:5164`, `:5188` | None | 6 | See Gaps |
| Paste credentials, sign out, refresh models | `desk/app/seer.hoon:1440-1464` | None | 6 | Fake ship records fields |

### Settings, activity, receipts

| Feature | Web source | Native today | Plan | Verified by |
| --- | --- | --- | --- | --- |
| Clear activity history (new epoch) | `desk/app/seer/index.hoon:952`, `desk/app/seer.hoon:1108` | None | 6 | Client refreshes its epoch; unit test |
| Archive unused sources, remove unused copies | `desk/app/seer/index.hoon:983` | None | 6 | Fake ship records fields |
| Delete saved source text | `desk/app/seer/index.hoon:1023` | None | 6 | By reference; list is HTML-only |
| Activity list | `desk/app/seer/index.hoon:513` | None | 6 | See Gaps |
| Find an action by id | `desk/app/seer.hoon:945` | None | 6 | `operation-result` decoder test |
| Outcome text for every receipt | `desk/lib/seer.hoon:93`, `:289`, `:321` | None | 1 | Generated from the desk source; unit test |
| Stale epoch recovery | `desk/lib/seer-effects.hoon:562` | n/a | 1 | Client unit test |
| Outcome unknown after a dropped POST | `desk/lib/seer-effects.hoon:562` | n/a | 1 | Client unit test: retry with the same id |

### RWKV

| Feature | Web source | Native today | Plan | Verified by |
| --- | --- | --- | --- | --- |
| Loader runs while the review page is open | `desk/app/seer/index.hoon:4694`, `desk/lib/web/rwkv-loader.js` | None | 3 | WebKit test: ship loader posts to the fake ship |
| Same manifest, engine and weights hashes | `desk/lib/web/rwkv-loader.js:29` | None | 3 | Same loader bytes from the ship |
| Predictions post and receipt | `desk/app/seer.hoon:1203` | None | 3 | Fake ship records the body |
| Fresh only while head matches the live revlog | `desk/app/seer.hoon:5503` | None | 3 | Ship-side rule; native shows `fresh` |
| Config display | `desk/app/seer.hoon:5569` | None | 3 | Decoder test |

### Guest and auth states

| Feature | Web source | Native today | Plan | Verified by |
| --- | --- | --- | --- | --- |
| Login redirect for guests | `desk/app/seer.hoon:237` | Shell signs in first | n/a | AeroKit re-login on 401 and login redirect |
| `403` from the RWKV store for non-owners | `desk/app/seer.hoon:242` | n/a | 3 | Loader runs with the seeded cookie |

## Gaps that stay on the web for now

These rows read state the ship renders only into HTML. Native reads JSON and nothing else, so each stays on the web until the ship exposes it. A JSON read on the ship closes each gap; those reads are listed so the desk can add them.

| Gap | Why it stays | Ship-side read that would close it |
| --- | --- | --- |
| Activity list | Receipts are listed only by `activity-page`; JSON has lookup by id | A receipts page in `agent-read` |
| Provider sign-in link, code and message | `agent-read` blanks them | Return `auth_url`, `user_code`, `message`, `deadline` in the `login` detail projection |
| Clay desk list, file walk, recent picks | `clay-browse` returns an HTML fragment | A JSON variant of `clay-browse` |
| Shared with other ships | `/shared-context` serves a `%noun` fact | A JSON read of `shared-context` |
| Another ship's shared files | `remote-manifests` is noun state | The same JSON read keyed by ship |
| Staleness badges | `clay-source-stale` runs during render | Include it in the `context` row |
| Saved-copy list for deletion | Rendered into a select | A snapshot listing in `agent-read` |

## RWKV on native

The browser runs `rwkv-loader.js` in the review page. The loader reads `/~/scry/seer/rwkv.json`, fetches the manifest, engine and weights, checks each SHA-256, runs the engine in a Web Worker, and posts the result. The ship accepts it only while `head` names the live revlog and `artifact` is the configured hash.

### Options

| Option | Same loader bytes | Same environment | New code in Aero | Verdict |
| --- | --- | --- | --- | --- |
| A. Hidden `WKWebView` on the ship origin runs `/apps/seer/rwkv-loader.js` | Yes, fetched from the ship | WebKit: `fetch`, `crypto.subtle`, `Worker`, `WebAssembly`, cookies | A runner that loads a two-element shell document and calls the loader's own scheduler | **Pick** |
| B. JavaScriptCore runs the loader with shims | Yes | No. `JSContext` has no `fetch`, `crypto`, `Worker`, `TextEncoder`, `TextDecoder`, `URL` or `URLSearchParams` (measured) | Eight shims that reimplement the browser's fetch and cookie rules | Rejected: the shims are where behaviour would drift |
| C. Native Swift loader with CryptoKit and a wasm runtime | No, a second loader | No | A Swift port of `run()` plus a wasm interpreter dependency | Rejected: two loaders to keep in step |
| D. Server-side predictions | n/a | n/a | n/a | Rejected earlier by Jake; %seer serves many ships |

### Measurements

- **JavaScriptCore has WebAssembly on the iOS 27.2 simulator.** A `JSContext` in a process spawned with `simctl spawn` loaded `iOS 27.2.simruntime/.../JavaScriptCore.framework`, reported `typeof WebAssembly` as `object`, and instantiated a module. With `JSC_useJIT=false` the wasm loop took 1437 ms instead of 94 ms, so the option took effect and WebAssembly still ran. The claim that JavaScriptCore on iOS lacks WebAssembly is NOT VERIFIED on the simulator. A device was not available, so device behaviour is INCONCLUSIVE. Option B still loses because the loader needs seven web APIs `JSContext` does not have.
- **The ship loader runs unmodified in a hidden `WKWebView`.** A test in the app host started a local server that served the real loader from `srrs` `47720e2`, a `rwkv.json`, a manifest, a 273-byte stub engine that implements the engine ABI, and weights. A `WKWebView` with no window, a data store holding the session cookie, and `loadHTMLString(_:baseURL:)` on `<ship>/apps/seer/review` ran the loader. The server saw the config read, the three store reads with the cookie, the Worker fetching the loader, and one POST. The body matched the body Node posts for the same inputs: `operation-id=rwkv-4242-1764000000000`, the head, the artifact hash and the `ppm` rows. Calling `window.seerRwkvRequest` again posted a second time. The page reported `WebAssembly`, `Worker` and `crypto.subtle`, and its origin was the ship. First run 0.69 s. VERIFIED on the simulator.

### Shape

`SeerRwkvRunner` owns one hidden `WKWebView` while the review screen is open. The shell asks for a seeded data store through `NativeContext`, so the runner never sees the cookie value. The document is the review page's own hook: a `data-review` section that contains `<script src="/apps/seer/rwkv-loader.js">`. Loading it runs the loader once, as the browser does when the review view appears. After each answer the runner calls `window.seerRwkvRequest(view)`, the loader's own scheduler, as htmx does when it swaps in the next card. While the queue is empty the review screen refreshes every five seconds, as `review-empty` does, and requests a run each time. The runner starts only when `rwkv.json` says RWKV is enabled with both artifact fields, the rule the page uses to include the script (`desk/app/seer.hoon:1793`). After a run, native reads the queue again. The ship decides freshness.

Over plain `http` to a host that is not loopback, WebKit has no `crypto.subtle` and the loader stops, exactly as a browser at that address would.

## Native shape

### Writes

`SeerAction` lists every web action route with typed fields. `SeerClient.perform` sends one action as a form POST with a fresh operation id and the current epoch, then reads the receipt. A dropped POST is sent again with the same operation id, which the ship applies at most once. A receipt with `operation-epoch-expired` means the epoch moved; the client reads the new epoch and sends once more. The outcome text, state chip and title come from `SeerOutcomeText`, generated from `desk/lib/seer.hoon`.

### Reads

`/seer/stacks.json` gives the library, followed stacks and the queue. `/seer/update-review.json` gives the queue alone after an answer. `/seertile` gives the due count and `/seer-primary` signals library changes. `agent-read` gives AI state; the client encodes its query noun with `jam` and `@uv`.

### Review session

`SeerReviewSession` is a value with no IO. It shows the ship's head card. After a grade it shows the next card it expects at once, but the grade buttons stay off until the ship's queue confirms that card is the head. The first head of a session is stamped with one `GET /apps/seer/review`; each answer's response stamps the next head.

## Decision trail

| When | Decision | Why | Evidence | Result |
| --- | --- | --- | --- | --- |
| 2026-11-23 21:12 | Baseline on `458bf9b` before any change | Compare every gate to the starting point | `swift test`: 265, 226 and 1 tests passed; `AeroTests`: 488 total, 487 passed, 1 skipped; 4 Seer UI tests passed | VERIFIED |
| 2026-11-23 21:15 | Inventory the web from the desk source with three read-only scouts | The matrix must cite source, not guesses | Inventories of review and stacks, assistant and settings, JSON surfaces | Done |
| 2026-11-23 21:20 | Use the browser's form routes for writes, not channel pokes | Eyre pokes lack operator authority | `desk/app/seer.hoon:2512`, `desk/tests/seer.hoon:1488` | VERIFIED from source and desk test |
| 2026-11-23 21:20 | Do not add `poke` to `ShipAccess` | Seer cannot use it, and `request` already posts forms | `Sources/AeroKit/ShipAccess.swift` | Decided |
| 2026-11-23 21:22 | Read %seer state on the moon for fixtures | Realistic fixtures | Lens answered 500 at the `?=(~ job.state)` assertion: another job holds it | NOT DONE. Cancelling would poke lens and could drop another caller's job. Fixtures come from the desk encoders and `srrs/tools/fixtures` |
| 2026-11-23 21:25 | Check whether JavaScriptCore on iOS has WebAssembly | The task asked to check the claim | `simctl spawn` probe, JIT on and off | NOT VERIFIED on the simulator; device INCONCLUSIVE |
| 2026-11-23 21:31 | Run the ship loader in a hidden `WKWebView` | Smallest option with the same loader bytes and browser environment | Probe test: POST body matches Node's | VERIFIED on the simulator |
| 2026-11-23 21:35 | Stamp shown-at with `GET /apps/seer/review` at the start of a session | Without it the revlog's answer times change | `desk/app/seer.hoon:1737`, `:2848` | Decided |

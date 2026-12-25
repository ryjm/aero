# AeroKit session and channel

> Historical design. For the current client API, see [Use AeroKit in your iOS app](../aerokit.md).

## Problem

AeroKit is the Swift client for one Urbit ship. A later iPhone app is the caller. This package is the HTTP client only. Tests run on Linux, so the code uses Foundation and leaves Keychain and WKWebView out.

Eyre is the ship HTTP vane. Login is `POST /~/login` with the form body `password` set to the code. A successful response sets a cookie named `urbauth-~ship`. Eyre gives that same cookie name to any request that arrives with no cookie. The guest value replaces a real session when the HTTP stack stores cookies. The client keeps the cookie and attaches it on every later request.

A channel has a uid. The first `PUT /~/channel/<uid>` carries a JSON list of actions and creates the channel. The actions are poke, subscribe, unsubscribe, ack, and delete. The ship then sends Server-Sent Events. Each frame has an id and a JSON body. The body is a poke ack, a watch ack, a fact, or a kick. On reconnect the client sends `Last-Event-ID`. Eyre may resend events at or below that id, so the client drops ids it has already applied. Eyre reaps a channel 12 hours after the stream closes, and a later GET returns 404. The channel belongs to the identity that opened it. A different identity gets 403. An unknown or expired session cookie gets 401.

Scry is `GET /~/scry/<app><path>.json`. A thread is `POST /spider/<desk>/<inputMark>/<name>/<outputMark>`.

The behavior to follow is the tlon-apps fork of the Urbit HTTP client. It acks once more than 20 events have arrived since the previous ack, drops repeated ids, and opens a new channel when Eyre has reaped the old one or the session no longer owns it. Talon is not a source for this code.

## Usage

```swift
let session = AeroSession(shipURL: shipURL)
try await session.login(code: code)
let path = try ShipPath("/charges")
let charges = try await session.scry(app: try Term("docket"), path: path)
try await session.poke(app: try Term("hood"), mark: try Term("helm-hi"), json: .string("hi"))
let subscription = try await session.subscribe(app: try Term("docket"), path: path)
for try await event in subscription.events {
    print(event)
}
try await session.unsubscribe(subscription)
try await session.close()
```

`login` reads the ship name from the cookie. `scry` and `thread` return `JSONValue`. `poke` returns when the poke ack is ok, and throws when it is not. `subscribe` returns when the watch ack is ok. If the ack does not arrive within 30 seconds, `subscribe` throws `subscribeTimedOut` and the session unsubscribes on the ship. A poke uses the same bound. The stream then yields facts and kicks. App, desk, and mark names are a `Term`.

`ShipPath` rejects an empty knot, including `/a//b`. Eyre's `stap` parser accepts an empty knot in the middle of a path. This client does not. Callers that need that path are out of scope until a real caller shows up. It also rejects `.` and `..`, as `ShipRoute` does, because a proxy or a web view would resolve them to another path.

`JSONValue` encodes a non-finite double as `null`. JSON has no non-finite token, and `jsonText()` does not throw. Callers should not put NaN or infinity in a poke or a thread body.

An object's fields are a `JSONObject`. Swift's `String` calls a composed and a decomposed `é` equal and a ship does not, so `JSONObject` tells keys apart by their UTF-8 bytes.

## Why the lane table failed

Two rounds of fixes kept one actor-owned table of pokes and subscriptions, keyed by the numeric id of the current channel. Recovery allocated a new channel and wrote those same slots with new numbers. A task, a timer, a cancel handler, or a PUT completion that had already captured the old number then ran against whatever the table held for that number.

Generation and epoch checks were added at each resume point. They do not cover a task that reads the id when it starts rather than when it was queued, a cancel handler that closed over the old number, or an unsubscribe response that compared only that number. Each new check protected one resume site and left the next one open. The premise is what failed. Mutable lanes keyed by a renumbered request id cannot be made safe by remembering to check a counter.

## Shape

`AeroSession` is an actor. It owns the cookie, the phase, and the stable operations. It does not own Eyre's request ids.

A poke and a subscription each have a token that never changes. Cancel, timeout, unsubscribe, and close name that token. The numeric id Eyre sees is an attempt on one channel, and it dies with that channel.

A channel incarnation is its own object. It holds the uid, the action-id counter, the map from that id to a token, the in-flight PUTs, and the event stream. The initial ack deadline starts when the session accepts the operation. Each time a watch rebinds, it gets a fresh ack timeout. Until its first ack, the deadline is capped at three ack timeouts from acceptance by default. Recovery builds a new incarnation and retires the old one before the first await that can admit new work. Retire cancels the old stream, waits until the old PUTs finish, then deletes that uid on the ship. A completion closes over the incarnation it was sent on. It writes only there. It has no path to the live incarnation, so there is no generation counter to check.

The phase is an enum.

- `signedOut` has no cookie.
- `ready` holds the ship, the cookie, the in-memory code used for one re-login, and the live incarnation.
- `closing` is the single cleanup shared by every `close` caller.
- `closed` refuses new work.

`Ship` is a parsed `@p`. `ShipPath` is a parsed path. `JSONValue` is JSON decoded at the edge. `ChannelEvent` is a poke ack, a watch ack, a fact, a kick, or an interruption. An acknowledged watch hears `interrupted` once per outage, when the session detects that its stream is down. Its next `.ok` ack is the ack of a subscription the session made after the interruption, and it means the watch is live again. Until then no fact reaches the watch, and facts sent during the outage are not replayed to it, so a consumer treats that ack as "read the whole state again". A channel that must be replaced (a stream 401, 403, 404 or 500, an idle stream, or an unattributable malformed event, such as one over 64 MiB) interrupts its watches at detection, before signing in again or resubscribing, even when the replacement queues behind a recovery already running. Nothing more is read from that channel, so only an ack on the replacement ends the outage. A dropped stream or a retryable stream status that reconnects on the same uid with `Last-Event-ID` also interrupts its watches. A reopened stream is a reopened transport, not a caught-up subscription: its HTTP 200 proves only that the channel still exists. While the stream was down the ship may have ended a subscription, and the replay can still carry that subscription's ack, facts and quit, in any number of chunks. So the session counts each end of a channel's stream, in the turn that decides it, and a subscription proves its watch live only by its own ack and only if it was made since the stream last ended (and, once the stream has ended at all, while it was open). Once the stream is open again the session renews every subscription made before its last end: an interrupted watch, a watch still waiting for its first ack (its `subscribe` call keeps waiting), and a renewal or rebind whose ack the dropped stream never delivered. One PUT unsubscribes the old id and subscribes under a new id; from then on events for the old id are dropped, and only the new subscription's ack ends the outage or completes the `subscribe`. Pokes keep their ids, and their acks still arrive through the replay. `AeroError` is the failure. Initializers reject bad names and bad JSON. After that the actor trusts the values.

The session and channel methods are `login`, `request`, `scry`, `fetchJSON`, `thread`, `poke`, `subscribe`, `unsubscribe`, and `close`. The caller does not open the event stream, pick a channel uid, or send acks. The type owns the cookie, reconnect, dedupe, and the ack cadence.

`fetchJSON(path:)` GETs a ship HTTP route with the session cookie and the same one-time 401/403 re-login as `scry`. It never follows redirects. A 3xx Location resolving to `/~/login` on the same scheme, host, and effective port is treated as `unauthorized` and uses that same single retry; another login redirect after refresh throws `unauthorized`. Other 3xx responses throw `http(status:body:)`. It returns `JSONValue.null` for an empty successful body. A non-empty body that is not JSON throws `AeroError.invalidJSON`; other HTTP failures retain their status and body. Calls after close throw `closed` without sending a request.

Login redirect Locations may be relative, including `/~/login?redirect=/seer/stacks.json`, or absolute. The resolved path and origin determine whether they count as a 401; the query does not change that classification. A refused redirect's body may be empty on FoundationNetworking, so callers should use the HTTP status rather than rely on that body.

`ShipAccess: Sendable` exposes only `request(_:route:)`, `scry(app:path:)`, `fetchJSON(path:)`, `subscribe(app:path:ship:)`, and `unsubscribe(_:)`. `AeroSession` conforms. It does not expose login, credentials, poke, or session shutdown to modules.

`ModuleScope` is an actor implementing `ShipAccess`, initialized with any conforming access. Each subscription gets a forwarding task and a termination-aware consumer stream. The scope records the task by the internal stable token, never the consumer stream. Dropping the returned stream, cancelling its reader, or underlying stream termination removes the record and attempts unsubscribe before cancelling the forwarding task. Internal unsubscribe handles contain the token and an already-finished stream.

`end()` rejects new operations with `closed`, except that a `.postOnce` request is refused with `ShipRequestNotSent` (reason `.refused(.closed)`), so its caller knows the form was never sent. It takes the records and attempts to unsubscribe each one. Successful unsubscribes also cancel their forwarding tasks, finishing the consumer streams. Cleanup is best effort: a failure does not stop other unsubscribes, and session close-time DELETE remains the backstop. A failed end unsubscribe can leave the watch and forwarding task alive until session cleanup. Repeated `end()` calls send nothing; they do not join cleanup already in progress.

Events already buffered in the wrapper stream survive teardown. Iteration may still yield those events after `unsubscribe` or `end`. Consumers that need delivery to stop with the screen's lifetime must also cancel their reading task; finishing a stream does not discard its buffer.

An in-flight subscribe is not awaited by `end()`. If it succeeds later, the scope attempts to unsubscribe it and throws `closed` to its caller. An underlying subscribe error passes through unchanged and records nothing. Reads admitted before end may finish. Explicit unsubscribe of an unowned subscription is a no-op while open; after end it still throws `closed`. For an owned watch, explicit unsubscribe removes the record before awaiting the request. Failure restores ownership only while the scope and consumer remain open. If end or consumer termination ran meanwhile, one best-effort cleanup attempt runs before the original error is rethrown. Ending a scope never closes the underlying session or ends another scope's watches.

A 401 or a 403 signs in once, except on a `.postOnce` request: it reports the 401 or 403 without signing in again or resending, and a later request signs in. On a read (`request`, `scry`, `fetchJSON`, `thread`) the new login only replaces the session's cookie, and the read is retried once with it; the open channel keeps the cookie it was opened with. When the event stream or one of the channel's own PUTs gets the 401 or 403, the session signs in, or reuses a login a read already made with that cookie, and opens a new incarnation. A scry and the event stream that both see the same expired cookie share that login. A second failure of the cookie from that login fails every open subscription with `unauthorized` or `forbidden`. A 404 or a 500 opens a new incarnation without logging in. An open stream that receives no bytes for 45 seconds opens a new incarnation the same way, a closed socket still retries that uid, and a colon comment counts as a byte. A parked poke on that recovery throws `outcomeUnknown`. Any other non-transient status fails the open subscriptions and still deletes the channel.

A `.postOnce` can name a subscription (`whileLive`). The session then sends the form only if, in the turn that would send it, that watch is live by everything the session has read: acknowledged by a subscription made since its stream last ended, on the live channel whose stream is open, not interrupted and not being removed. Otherwise it throws `ShipRequestNotSent` with reason `.watchNotLive` and sends nothing. The watcher may not have read its `interrupted` yet; the session's own state is the fence.

A 408, 429, 502, 503, or 504 permits at most five stream retries on that incarnation. The existing wait doubles and is capped at 5 seconds. Non-empty SSE body bytes, including comments, replenish the allowance; headers alone and error-response bodies do not. Socket drops without bytes preserve the remaining allowance. The next transient failure after the five retries ends subscriptions with `AeroError.http` carrying the last status and an empty body. Parked or in-flight pokes end with `outcomeUnknown` and are not replayed. The incarnation is retired, its stream retries stop, and cleanup drains its PUTs before DELETE. No replacement is created automatically. Authentication remains available: a later poke or subscribe creates a fresh incarnation, while scry and thread can continue using the session.

Each authentication snapshot owns its cookie and refresh allowance. Requests, channel incarnations, queued authentication failures, and shared refreshes retain the snapshot they used. A refreshed snapshot has spent its allowance until a successful request or decoded event using that snapshot proves it works. A late success from an older snapshot cannot restore the replacement's allowance. Rejection of an unproven replacement ends its consumers and retires the channel; it does not log in again.

A poke whose PUT was rejected with 401 or 403 is sent once more after that login. A poke whose PUT already succeeded is not sent again. The ack was on the channel being retired, so `poke` throws `outcomeUnknown`. The ship may already have run the poke.

Poke PUT completion errors use one mapping on both live and retired incarnations. Eyre 4xx responses other than 408 are definite rejections, including 429; 401/403 keep the one-time re-login resend rule. A 408, any 5xx, an unexpected status or response, and uncertain transport failures report `outcomeUnknown` without replay. The transport preserves the underlying network error only for poke PUTs: `cannotConnectToHost`, `cannotFindHost`, and `dnsLookupFailed` are connection-setup failures and remain `http(status: 0, body: "")`; timeouts, lost connections, and other network errors are conservative unknown outcomes. Poke PUTs retain the transport's existing redirect policy. Subscribe, unsubscribe, ack, cleanup, login, and read requests retain their existing HTTP and transport error behavior.

If re-login fails while a poke PUT is still in flight, the poke reports `outcomeUnknown`: the later PUT response cannot establish a safe replay. A PUT already rejected with 401 or 403 instead reports the recovery failure, because that attempt did not execute. Close still reports `closed`.

For a non-auth channel reset (404, 500, idle recovery, or an unattributable malformed event), an in-flight PUT and an accepted poke awaiting its ack both fail with `outcomeUnknown`; neither is replayed. A late PUT completion cannot retroactively change that result. Retirement preserves a definitively auth-rejected attempt's single allowed resend after re-login. An exhausted auth retry rejected on a retired incarnation still fails with `channelReset`. A PUT completion that reaches a still-pending operation uses the mapping above, even if its incarnation has retired. An unsent operation has no retired-channel attempt and can send once on the live incarnation. Completed operations retain their result or definite error. Channel cleanup still waits for in-flight PUTs before DELETE.

The new incarnation sends one PUT so the ship creates the channel, then opens the event stream, then sends the remaining resubscribes. An ack for the first subscription is not stuck behind a later slow PUT. A GET before that first PUT would be a 404, and that 404 would look like a reap.

One recovery task owns its queued failures and clears its ownership before completing. A failure arriving after completion starts another recovery instead of joining already-finished work.

Channel creation is unattempted, attempted, or confirmed. Sending a PUT makes cleanup necessary even if its response is lost or replaced by a proxy error. Only a confirmed successful PUT permits opening SSE.

A malformed event with a usable operation id follows the normal ack cadence. If it names a live subscription or poke, only that operation receives the error; an unknown wire is ignored, just like a late valid event. A missing or unparseable operation id ends that stream read and, subject to the session budget below, enters the same non-auth recovery path as idle or 404. The old incarnation is retired and deleted after its PUTs drain, removing its subscriptions on the ship; live subscriptions are resubscribed on a new uid. Pending pokes use the reset dispositions above. This path deletes the old channel rather than acking the unattributable frame or silently abandoning its watches. The incarnation is lost in the turn that reads the event, before its stream is torn down. The recovery starts after the backoff below, and the lost incarnation stays current until then. A poke or subscribe that starts in that window, the teardown included, waits for the replacement and is sent there once; nothing new is sent on the lost incarnation.

Malformed recovery has a session-owned allowance of five rebuilds, sharing the transient retry limit and capped exponential backoff. The allowance survives incarnation replacement. On exhaustion, all subscriptions end with the last malformed frame's decode error, uncertain pokes fail with `outcomeUnknown`, and unsent or definitively auth-rejected pokes retain their normal admission/retry rules. The current incarnation is retired and its ordered drain-and-DELETE cleanup runs; no subscription is automatically reopened.

Only a well-formed event attributed to a live wire can replenish the malformed allowance: a fact, a poke ack, or a first watch ack completing a pending subscribe. Automatic re-acks of already-established subscriptions, after a rebind or a renewal, do not replenish it, otherwise each rebuild would erase the flood limit. A fact on a live wire whose watch still waits for its resume ack replenishes it but is not delivered. Heartbeats, comments, unknown-wire events, and malformed frames do not replenish it. The session stays logged in, and an explicit later poke or subscribe can open a fresh incarnation without resetting the allowance merely by being called. Its valid attributed reply can replenish the allowance; another malformed reply before such progress fails without further automatic rebuilds.

When a decode error names a live watch, that watch ends with the decode error and unsubscribes on its current incarnation, best effort. If its subscribe PUT is still pending, the existing subscribe-completion path sends the unsubscribe after that PUT settles. A failed unsubscribe does not replace the decode error or affect sibling watches; close-time DELETE remains responsible for removing any watch left on the ship.

Cancel and a watch timeout both unsubscribe on the ship. If the subscribe PUT has not returned yet, the unsubscribe is sent after that PUT, so it cannot arrive first and leave the watch installed.

On an already-open channel, the watch ack can arrive before the subscribe PUT response. Explicit `unsubscribe` sends immediately only after that binding's ack or PUT settlement, recording its send against the channel and watch id. Otherwise it marks the watch dropping and waits for that exact PUT attempt to settle before sending. The pending caller owns cleanup, so subscribe completion does not also send an unsubscribe. Its failure remains visible to the caller and retryable on a live incarnation. Cancellation and stream termination without a pending explicit unsubscribe retain their deferred cleanup. A failed explicit unsubscribe clears its send record so later cleanup remains possible.

If unsubscribe fails after its incarnation was retired, the watch finishes cleanly and unsubscribe succeeds: the retired incarnation's DELETE owns removal on the ship. Dropping watches are not resubscribed or renewed. A failure on a still-live incarnation leaves the watch active and reports the error so unsubscribe can be retried. An error does not show that the ship kept the subscription: Eyre may have applied the leave before its reply was lost, and it drops later signs for that id. So the restored watch's subscription no longer proves it live, even if its ack arrived while the removal was pending. While the removal is pending the watch hears neither `interrupted` nor a resume ack, but its outage state still changes. When the removal fails, the watch is interrupted (it hears `interrupted` unless that is what it last heard) and renewed on its open stream, or at the next reopen or rebind, and it resumes only on that subscription's ack.

`close` finishes each open subscription stream without an error. The caller asked to shut down, and a thrown `closed` on that stream would look like a failed subscription. A poke, or a subscribe that has not returned yet, still throws `closed`, because that call has no result. Cleanup then drains the incarnations' PUTs and deletes their uids. The delete treats a 2xx, a 401, a 403, or a 404 as done. A 401 or a 403 means this cookie can no longer see the channel, and Eyre reaps it. A 5xx is retried once. When every retired channel is done, the session reaches `closed`.

`close() async throws` has a 30-second total caller-wait deadline, shared by concurrent callers of that attempt. It spans PUT drain, all retired channels, DELETE responses, and DELETE retries; neither progress nor another joining caller restarts it. Expiry throws `closeTimedOut` to those callers without cancelling cleanup or sending DELETE ahead of a PUT. The session refuses new work and remains closing until cleanup finishes. Cleanup continues even if nobody calls close again. A later close gets a fresh bounded wait on the same running cleanup; if cleanup has failed, it retries only the outstanding channels. A close after successful cleanup returns immediately.

Successful retired-channel cleanup immediately releases its entry from the pending cleanup collection. Failed cleanup remains available to a later close.

An event id at or below the last applied id is dropped. An ack for an older id is not sent. `close` on a closed session does nothing. A failed `login` leaves the previous cookie in place. A login that finishes after `close` sees `closed` and does not become the session.

Close immediately releases every caller waiting for a shared re-login with `closed`. An in-flight request rejected after close cannot join that login. A late login response cannot restore the session.

Requests admitted during or after close throw `closed`, including scry and thread. A signed-out session still throws `notAuthenticated`.

The HTTP stack is created with no cookie storage. Only `login` reads `Set-Cookie`. Every other request copies the stored cookie into the `Cookie` header, and a missing cookie throws before the request is sent. Cleanup HTTP requests retain their short resource timeout; the separate close deadline bounds callers even when a preceding PUT is still draining.

## Synthesis decision

Two shapes were compared locally. Arena runners were not started. The Task tool refused to spawn them.

The actor is the base because session and channel lifecycle remain behind the methods above.

The reducer sketch contributes the phase enum. Transitions are methods on the actor. A free function that returns a list of effects was not added. It would sit under the same API as a second model, and the tests drive the actor through a fake ship.

The incarnation object is the later correction. It is not a second model. It is the channel, and the session holds at most one live one.

## Tradeoffs accepted

- We accept as many as 20 unacked events and no quiet timer, in exchange for the tlon-apps cadence. Eyre clogs one subscription at 50 unacked facts when the last ack is older than 30 seconds. A gap of 20 does not cross that line by itself.
- We accept that a kick ends that subscription, in exchange for the caller seeing the kick. A reaped channel is not a kick. The session allocates a new incarnation and subscribes again.
- We accept a JSON channel only, in exchange for leaving the noun codec out.
- We accept the code in process memory for a 403 re-login, in exchange for leaving Keychain to the app.
- We accept rejecting `/a//b`, in exchange for a path type that only contains non-empty knots.
- We accept `null` for a non-finite double, in exchange for a `jsonText()` that does not throw.

## Alternatives considered

**Actor-owned state machine.** The session holds the phase enum and each method is a transition. Hidden from the caller are the cookie, the event stream, acks, dedupe, and channel replacement. Visible to the caller are the ship, the path, JSON, and channel events. This is the chosen shape.

**One lane table plus a generation counter.** Recovery rewrites the table and every resume site checks the generation. This is the shape the first two rounds shipped. It lost because a new resume site keeps appearing. The incarnation replaced it.

**Pure reducer and effect runner.** `ChannelState` plus an action produces a new state and a list of effects. A runner performs the HTTP. A public reducer makes the caller learn actions and effects, which is a wider API and hides less. A private reducer is another layer under the same methods. The tests do not need that layer, because they talk to a fake ship. This shape lost on the size of the public API.

A `URLSession` cookie jar was rejected. It would store the guest cookie under the same name as the session cookie.

## Open questions and risks

- A later version may also ack after a quiet stretch. This version does not.
- The live ship test is skipped unless `AERO_SHIP_URL` and `AERO_SHIP_CODE` are set. This change does not run it against a ship.

## Status

The package follows this shape. `swift test` covers login, scry, threads, and the channel against a fake ship. The live test runs only when `AERO_SHIP_URL` and `AERO_SHIP_CODE` are set.

The fake ship prunes acknowledged replay, targets facts by channel and subscription, and enforces authenticated channel ownership. DELETE silences SSE without closing it, including when deletion precedes stream registration. Socket shutdown and owner-close share a lock; registration and header gates expose protocol races deterministically.

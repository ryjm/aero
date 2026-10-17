# AeroKit session and channel

## Problem

AeroKit is the Swift client for one Urbit ship. A later iPhone app is the caller. This package is the HTTP client only. Tests run on Linux, so the code uses Foundation and leaves Keychain and WKWebView out.

Eyre is the ship HTTP vane. Login is `POST /~/login` with the form body `password` set to the code. A successful response sets a cookie named `urbauth-~ship`. Eyre gives that same cookie name to any request that arrives with no cookie. The guest value replaces a real session when the HTTP stack stores cookies. The client keeps the cookie and attaches it on every later request.

A channel has a uid. The first `PUT /~/channel/<uid>` carries a JSON list of actions and creates the channel. The actions are poke, subscribe, unsubscribe, ack, and delete. The ship then sends Server-Sent Events. Each frame has an id and a JSON body. The body is a poke ack, a watch ack, a fact, or a kick. On reconnect the client sends `Last-Event-ID`. Eyre may resend events at or below that id, so the client drops ids it has already applied. Eyre reaps a channel 12 hours after the stream closes, and a later GET returns 404. The channel belongs to the identity that opened it. A different cookie gets 403.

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
await session.close()
```

`login` reads the ship name from the cookie. `scry` and `thread` return `JSONValue`. `poke` returns when the poke ack is ok, and throws when it is not. `subscribe` returns when the watch ack is ok. If the ack does not arrive within 30 seconds, `subscribe` throws `subscribeTimedOut`. A poke uses the same bound. The stream then yields facts and kicks. App, desk, and mark names are a `Term`.

## Shape

`AeroSession` is an actor. It is the only owner of the cookie and the channel phase.

The phase is an enum.

- `signedOut` has no cookie.
- `ready` holds the ship, the cookie, the in-memory code used for one re-login, and an optional channel.
- `closed` refuses new work.

A channel value holds the uid, the last applied event id, the last acked event id, the next action id, poke waiters, and subscriptions. Those fields exist only while a channel exists.

`Ship` is a parsed `@p`. `ShipPath` is a parsed path. `JSONValue` is JSON decoded at the edge. `ChannelEvent` is a poke ack, a watch ack, a fact, or a kick. `AeroError` is the failure. Initializers reject bad names and bad JSON. After that the actor trusts the values.

The public methods are `login`, `scry`, `thread`, `poke`, `subscribe`, `unsubscribe`, and `close`. The caller does not open the event stream, pick a channel uid, or send acks. The caller learns those methods. The type owns the cookie, reconnect, dedupe, and the ack cadence.

An event id at or below the last applied id is dropped. An ack for an older id is not sent. `close` on a closed session does nothing. A failed `login` leaves the previous cookie in place.

The HTTP stack is created with no cookie storage. Only `login` reads `Set-Cookie`. Every other request copies the stored cookie into the `Cookie` header, and a missing cookie throws before the request is sent.

## Synthesis decision

Two shapes were compared locally. Arena runners were not started. The Task tool refused to spawn them.

The actor is the base because the public API stays the seven methods above.

The reducer sketch contributes the phase enum. Transitions are methods on the actor. A free function that returns a list of effects was not added. It would sit under the same API as a second model, and the tests drive the actor through a fake ship.

## Tradeoffs accepted

- We accept as many as 20 unacked events and no quiet timer, in exchange for the tlon-apps cadence. Eyre clogs one subscription at 50 unacked facts when the last ack is older than 30 seconds. A gap of 20 does not cross that line by itself.
- We accept that a kick ends that subscription, in exchange for the caller seeing the kick. A reaped channel is not a kick. The session allocates a new uid and subscribes again.
- We accept a JSON channel only, in exchange for leaving the noun codec out.
- We accept the code in process memory for a 403 re-login, in exchange for leaving Keychain to the app.

## Alternatives considered

**Actor-owned state machine.** The session holds the phase enum and each method is a transition. Hidden from the caller are the cookie, the event stream, acks, dedupe, and channel replacement. Visible to the caller are the ship, the path, JSON, and channel events. This is the chosen shape.

**Pure reducer and effect runner.** `ChannelState` plus an action produces a new state and a list of effects. A runner performs the HTTP. A public reducer makes the caller learn actions and effects, which is a wider API and hides less. A private reducer is another layer under the same methods. The tests do not need that layer, because they talk to a fake ship. This shape lost on the size of the public API.

A `URLSession` cookie jar was rejected. It would store the guest cookie under the same name as the session cookie.

## Open questions and risks

- A later version may also ack after a quiet stretch. This version does not.
- The live ship test is skipped unless `AERO_SHIP_URL` and `AERO_SHIP_CODE` are set. This change does not run it against a ship.

## Status

The package follows this shape. `swift test` covers login, scry, threads, and the channel against a fake ship. The live test runs only when `AERO_SHIP_URL` and `AERO_SHIP_CODE` are set.

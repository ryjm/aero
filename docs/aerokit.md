# Use AeroKit in your iOS app

AeroKit lets your app talk to an Urbit ship without installing [Aero](../README.md). Your app owns the `AeroSession`. If you're writing a native module inside Aero, use the `ShipAccess` that Aero gives you and skip sign-in.

## Add the package

Use Swift 6 and target iOS 17 or later. In Xcode, choose **File > Add Package Dependencies**.

- For a local checkout, choose **Add Local** and select the `aero` folder that contains `Package.swift`. Edits to that checkout affect your build.
- For GitHub, enter `https://github.com/ryjm/aero.git`. There isn't a release tag yet. Choose **Branch** and enter `main` to follow development, or choose **Commit** and enter a tested revision to pin it. Commit your app's `Package.resolved` so teammates and CI use the same revision.

Add the **AeroKit** product to your app target. If your app uses a Swift package manifest instead, add `.package(path: "../aero")` to the package dependencies for a sibling checkout and `.product(name: "AeroKit", package: "aero")` to the target dependencies.

## Sign in and read the desk list

Pass the ship's final HTTPS origin and the code from `+code` in the dojo. Login does not follow redirects. Keep the code and session cookie out of source control and logs. This example reads Docket's `/charges` path and returns the desk names under `initial`. It doesn't require Tally.

```swift
import AeroKit
import Foundation

func deskNames(at origin: URL, code: String) async throws -> [String] {
	let session = AeroSession(shipURL: origin)
	let snapshot: JSONValue
	do {
		try await session.login(code: code)
		snapshot = try await session.scry(app: Term("docket"), path: ShipPath("/charges"))
	} catch {
		try? await session.close()
		throw error
	}
	try await session.close()
	guard case let .object(root) = snapshot, case let .object(desks) = root["initial"] else {
		throw URLError(.cannotParseResponse)
	}
	return desks.keys.sorted()
}
```

A scry is a read from an agent. AeroKit builds `GET /~/scry/docket/charges.json`. Pass the agent path without the prefix or `.json`. For typed desk records, use `try await session.charges()` instead. Docket's `/charges` watch reports changes, not an initial snapshot. Subscribe first, then scry for the list.

`JSONObject` holds the fields of a JSON object. It reads like a dictionary, but two keys match only when their UTF-8 bytes do. Wrap a dictionary of your own with `JSONObject(fields)`.

`Term` takes an agent or mark name without `%`. Start with a lowercase ASCII letter, then use lowercase letters, digits, or hyphens. `ShipPath` takes `/` or a leading slash followed by nonempty segments of lowercase letters, digits, `-`, `.`, `_`, or `~`. A segment can't be `.` or `..`. Both initializers throw before sending a request.

In a running app, keep one session across screens. The session keeps the code in memory to sign in again if authentication expires. Check `AeroError.isCredentialRejection` before asking for a new code. On sign-out, call `try await session.close()`. If cleanup fails, you can retry `close()` but can't reuse the session for another login.

## Watch a value

Install [Tally](../Examples/Tally/README.md) for the remaining examples. Pass your signed-in session or Aero's module access as `any ShipAccess`. With `ship: nil`, the watch targets the signed-in ship.

Tally sends the whole count as a JSON integer, first on subscription and then on every change. `subscribe` waits for acceptance. On `.interrupted`, mark the count stale and keep reading the same stream. AeroKit tries to restore the watch. A new `.watchAck` confirms the watch is live again, but facts may have gone missing. Scry the current count then.

```swift
@MainActor
func watchCount(_ access: any ShipAccess, show: @MainActor (Int64?) -> Void) async throws {
	show(nil)
	let app = try Term("tally")
	let path = try ShipPath("/count")
	let watch = try await access.subscribe(app: app, path: path, ship: nil)
	defer { show(nil) }
	var latest: Int64 = 0
	do {
		for try await event in watch.events {
			let value: JSONValue
			switch event {
			case .interrupted:
				show(nil)
				continue
			case .watchAck(_, .ok):
				value = try await access.scry(app: app, path: path)
			case let .fact(_, json, _):
				value = json
			case .kick:
				return
			case .watchAck(_, .err), .pokeAck:
				continue
			}
			guard case let .int(count) = value, count >= 0 else {
				throw URLError(.cannotParseResponse)
			}
			try Task.checkCancellation()
			latest = max(latest, count)
			show(latest)
		}
	} catch {
		try? await access.unsubscribe(watch)
		throw error
	}
	try await access.unsubscribe(watch)
}
```

`nil` means there's no live count. Tally only increments, so `max` keeps older facts buffered during the scry from moving the count backward. Don't use that rule for values that can decrease.

Cancel the reader task when you leave the screen. A kick ends the stream. Failed recovery can throw. If you break out of a live stream early, call `unsubscribe` with the original subscription, not an event ID.

## Send a poke

```swift
func increment(_ access: any ShipAccess) async throws {
	try await access.poke(app: Term("tally"), mark: Term("json"), json: .string("increment"))
}
```

`poke` waits for an acknowledgment, not a new count. Use the watch for the count. `AeroError.pokeRejected` means the agent refused the poke. With `.outcomeUnknown`, `.pokeTimedOut`, or cancellation after dispatch, the increment may have happened. Don't send it again automatically. Read `/count` to refresh the display. A changed count alone can't tell you who incremented it.

## Call an HTTP endpoint

For a JSON GET, pass the full ship-relative path to `fetchJSON`. Unlike `scry`, it doesn't add a prefix or suffix.

```swift
func tallyManifest(_ access: any ShipAccess) async throws -> JSONValue {
	try await access.fetchJSON(path: ShipPath("/apps/tally/aero.json"))
}
```

For raw bytes or HTTP status, use `request(.get, path:)`. Check `ShipResponse.status` before decoding `body` with `JSONValue.parse` or `JSONDecoder`. Application errors such as 404 can come back as responses. For dynamic segments or a query, build a `ShipRoute` with `appending(_:)` and `adding(query:_:)`, then pass it to `request(_:route:)`. Supply unescaped strings. The route percent-encodes them.

Ordinary requests, including `.postJSON`, `.post`, `.delete`, and `.deleteJSON`, can repeat once after sign-in expires. For a POST that must not repeat, use `.postOnce(data, contentType: type)`. AeroKit reports expired authentication instead of resending the body. `ShipRequestNotSent` means the request never left the client. For an uncertain result, check the server's record before sending another copy.

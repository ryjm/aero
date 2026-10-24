# AeroKit

AeroKit is a Swift client for one Urbit ship. It logs in, scries, runs threads, and uses the Eyre channel.

The session keeps the login cookie and ignores per-response cookie refreshes. Eyre sends a `Set-Cookie` on every response. Ignoring those refreshes is deliberate. A request with no cookie gets a guest cookie of the same name, and storing that value would replace the login.

## Charges and native modules

`charges()` reads the docket scry and returns one `Charge` per desk it can read. A glob app and a site app are different `ChargeHref` cases. A desk with a new chad tag stays in the list. A desk name that is not a term is skipped.

A served app can publish `aero.json` at its web path. A glob app uses `/apps/<base>/aero.json`. A site app uses `<site path>/aero.json`. The file names a module id and a minimum version. `nativeManifest(for:)` returns nil when that file is missing, HTML, a redirect, or not that JSON. A 500 throws. Catch that error per charge so one app does not stop the loop. `resolve` returns the compiled module when its version is at least the minimum, and nil for the web view.

```swift
let charges = try await session.charges()
let registry = try NativeRegistry([try SeerModule()])
for charge in charges {
    do {
        let manifest = try await session.nativeManifest(for: charge)
        if let module = registry.resolve(charge: charge, manifest: manifest) {
            showNative(module)
        } else {
            showWeb(charge)
        }
    } catch {
        showWeb(charge)
    }
}

struct SeerModule: NativeModule {
    let id: ModuleID
    let version: ModuleVersion

    init() throws {
        id = try ModuleID("seer")
        version = try ModuleVersion("1.2.0")
    }
}
```

`AeroSession.fetchJSON(path:)` reads an authenticated ship HTTP route as `JSONValue`; an empty successful body is `.null`. It never follows redirects. A redirect to the same ship's `/~/login`, or a 401/403, permits one re-login and retry. Other redirects throw `http(status:body:)`. `ShipPath` requires slash-separated lowercase ASCII knots using letters, digits, `-`, `.`, `_`, or `~`; queries, percent escapes, spaces, uppercase, Unicode, and empty knots are rejected.

`ShipAccess` exposes only scry, JSON fetch, subscribe, and unsubscribe. `ModuleScope` implements it without retaining the caller's subscription stream. Stream drop, reader cancellation, and stream termination prune its watch records. `end()` rejects new calls and attempts each owned unsubscribe without closing the session or touching other scopes. Cleanup is best effort, not a barrier: pending operations may finish later, and failed watch cleanup relies on session close. Unsubscribing a watch the scope does not own is a no-op while open.

Events already buffered in a scope's wrapper stream survive teardown and may still be yielded after `unsubscribe` or `end`. Cancel the reading task as well when delivery must stop with the screen's lifetime.

## App

`App/` is the iPhone shell. It stores the +code in the Keychain, lists charges, and opens a native screen or a web view. `docs/design/0003-app-shell.md` is the shape. The iOS job in CI builds it for the simulator.

## Tests

Run the tests with Swift 6.

```
swift test
```

## Live ship

The live test logs in, lists charges, fetches each `aero.json`, and subscribes once. It runs only when both variables are set. It does not print the code.

```
AERO_SHIP_URL=http://127.0.0.1:8080 AERO_SHIP_CODE=your-code swift test --filter liveShipRoundTrip
```

The workbench check reads obelisk, graph-viz and heathcliff on `~master-littel-wolfur` from the iOS simulator. It resolves each `aero.json` with the app's registry, browses and loads files, reads the obelisk schema, lists heathcliff desks and trees, and renders a small DOT graph and a short markdown sample. It never saves, runs obelisk scripts, pokes or subscribes. It fails if the code logs in to any other ship.

Put the URL and code in `.aero-ship.env` at the repo root. Git ignores it.

```
AERO_SHIP_URL=https://your-moon-url
AERO_SHIP_CODE=your-code
```

```
xcodebuild test -project App/Aero.xcodeproj -scheme Aero -destination 'platform=iOS Simulator,name=iPhone 16' -only-testing:AeroTests/LiveWorkbenchTests
```

Exported `TEST_RUNNER_AERO_SHIP_URL` and `TEST_RUNNER_AERO_SHIP_CODE` work too and win over the file. Export them; do not pass them as xcodebuild arguments, which xcodebuild prints. Without either, the check is skipped.

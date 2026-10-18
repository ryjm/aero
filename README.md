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

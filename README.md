# AeroKit

AeroKit is a Swift client for one Urbit ship. It logs in, scries, runs threads, and uses the Eyre channel.

The session keeps the login cookie and ignores per-response cookie refreshes. Eyre sends a `Set-Cookie` on every response. Ignoring those refreshes is deliberate. A request with no cookie gets a guest cookie of the same name, and storing that value would replace the login.

## Charges and native modules

`charges()` reads the docket scry and returns one `Charge` per desk. A glob app and a site app are different `ChargeHref` cases.

A served app can publish `aero.json` at its web path. A glob app uses `/apps/<base>/aero.json`. A site app uses `<site path>/aero.json`. The file names a module id and a minimum version. `nativeManifest(for:)` returns nil when that file is missing, HTML, or not that JSON. `NativeRegistry.resolve` returns the compiled module when its version is at least the minimum, and web otherwise.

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

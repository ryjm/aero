# AeroKit

AeroKit is a Swift client for one Urbit ship. It logs in, scries, runs threads, and uses the Eyre channel.

The session keeps the login cookie and ignores per-response cookie refreshes. Eyre sends a `Set-Cookie` on every response. Ignoring those refreshes is deliberate. A request with no cookie gets a guest cookie of the same name, and storing that value would replace the login.

## Tests

Run the tests with Swift 6.

```
swift test
```

## Live ship

The live test logs in, scries docket charges, and subscribes once. It runs only when both variables are set. It does not print the code.

```
AERO_SHIP_URL=http://127.0.0.1:8080 AERO_SHIP_CODE=your-code swift test --filter liveShipRoundTrip
```

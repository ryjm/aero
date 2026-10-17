# AeroKit

AeroKit is a Swift client for one Urbit ship. It logs in, scries, runs threads, and uses the Eyre channel.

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

# Contributing to Aero

Start with the [README](README.md) to run Aero. For a native screen, follow [Build a native module](docs/native-modules.md). You don't need a ship or signing credentials to run the checks below.

## Check your change

From the repository root on a Mac with Xcode 26.6 and Python 3, run:

```sh
bash scripts/check.sh
swift build
swift run --skip-build aero-check tally 1.0.0 Examples/Tally/desk/aero.json
swift test --skip AeroKitLiveTests
```

The macOS job in [CI](.github/workflows/ci.yml) includes these checks and compiles the app and its tests for iOS Simulator. Hosted Actions runners are disabled. Run the tests for the screens you changed locally. For example, to check workbench routing and live configuration without signing in, pick a simulator from `xcrun simctl list devices available`:

```sh
env -u LIBRARY_PATH xcodebuild test -project App/Aero.xcodeproj -scheme Aero \
  -destination 'platform=iOS Simulator,name=iPhone 17' \
  -only-testing:AeroTests/WorkbenchModuleTests \
  -only-testing:AeroTests/LiveShipConfigTests
```

For UI tests, boot the simulator and set `UDID` to its identifier. Pick a new results directory for each run. Replace `WebPageUITests` with the suite you changed.

```sh
bash scripts/gate.sh "$UDID" .aero-results/run-1 AeroUITests/WebPageUITests
```

Run [Tally's integration checks](Examples/Tally/README.md#check-the-integration) locally on a disposable ship with `python3 Examples/Tally/run.py --download --check`. The command creates the ship and shuts it down afterward.

The simulator build needs no Apple development team. To run on a device, select your team under **Signing & Capabilities** and use your own bundle ID. Keep signing changes out of the pull request.

## Fuzz and benchmark

The fuzzers and micro-benchmarks skip unless you ask for them. After changing a parser, a decoder, or a diff, run:

```sh
AERO_FUZZ=1 swift test --filter FuzzTests
```

Each fuzzer prints its seed. `AERO_FUZZ_SEED` picks another, `AERO_FUZZ_SCALE` multiplies the number of cases, and `AERO_FUZZ_CASE` replays one case from a failure. A crash leaves `aero-fuzz-<name>.txt` in the temporary directory with the seed and case that were running. Turn every failure into a test that runs by default.

Benchmarks mean something only in a release build:

```sh
swift build -c release --build-tests -Xswiftc -enable-testing
AERO_BENCH=1 swift test -c release -Xswiftc -enable-testing --skip-build --no-parallel --filter BenchTests
```

## Send a pull request

Describe the behavior you changed and which checks you ran. For a module, include its desk, the served `aero.json`, and the ship requests it makes. Test the native screen with local fixtures and show that the web app still opens without a compatible module. Remove private data from fixtures, logs, and screenshots.

## Run a live check only if needed

Use a ship you control and code you trust. Never pass a `+code` as a command argument or post a test result bundle. Leave `LIVE_GROUPS_*` and `LIVE_CODE_FILE` unset unless you intend to write to a dedicated test channel. [Groups live tests](App/AeroTests/GroupsLiveTests.swift) post, react, and mark messages read.

- The Swift package check reads `AERO_SHIP_URL` and `AERO_SHIP_CODE` from the environment. With both exported, `swift test --filter liveShipRoundTrip` signs in, reads charges and manifests, and watches docket. Unset both afterward.
- The workbench check needs `%obelisk`, `%graph-viz`, and `%heathcliff` installed with native manifests. It reads files and renders samples without saving changes.

For the workbench check, create `.aero-ship.env` at the repository root. Git ignores this file. Run `chmod 600 .aero-ship.env` before adding your settings:

```text
AERO_SHIP_URL=https://ship.example
AERO_SHIP_CODE=your-code
AERO_SHIP_NAME=~zod
```

Alternatively, export all three names with the `TEST_RUNNER_` prefix. A complete environment takes precedence over the file. The test never combines sources.

In the `xcodebuild` command above, replace both `-only-testing` arguments with `-only-testing:AeroTests/LiveWorkbenchTests`. The check skips without a valid configuration and stops before opening any module if the signed-in ship differs. Remove the file or unset the variables afterward.

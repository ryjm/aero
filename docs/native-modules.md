# Build a native module

A native module is a SwiftUI screen compiled into Aero. The ship stays in charge of the data. Its web app serves a small JSON file that tells Aero which screen can open it. Installing a desk never downloads Swift code.

Start with [Tally](../Examples/Tally/README.md). It includes a Gall agent, a web page, and a native counter. Once you can increment the same count from both clients, change one side at a time.

## 1. Find the app's web root

Sign in to your development ship in a browser. Open `/~/scry/docket/charges.json` on that origin. A *charge* is Docket's entry for one installed desk. Under `initial`, look up your desk and compare `href` with `chad` (the install state).

| `href` | `chad` | Manifest URL on the ship |
| --- | --- | --- |
| `{"site":"/apps/tally"}` | `{"site":null}` | `/apps/tally/aero.json` |
| `{"site":"/tools"}` | `{"site":null}` | `/tools/aero.json` |
| `{"glob":{"base":"notes"}}` | `{"glob":null}` | `/apps/notes/aero.json` |

A **site** serves HTTP from an agent. A **glob** serves a bundle of files. The desk, glob base, Gall agent, and native module can have different names. Use the path Docket serves, not a guess based on the desk name. A suspended, installing, or mismatched charge has no launch URL.

## 2. Serve `aero.json`

This is [Tally's entire manifest](../Examples/Tally/desk/aero.json):

```json
{"module":"tally","minVersion":"1.0.0"}
```

- `module` must match the Swift module ID. Use a lowercase ASCII letter followed by lowercase letters, digits, or hyphens. Omit the `%`.
- `minVersion` is the oldest **native module** that understands the web app's current data and actions. It isn't the Docket version or the Aero app version. Use three decimal integers with no leading zeros, prerelease labels, or build metadata. `1.10.0` is newer than `1.9.0`.

For a glob, put the file next to the **built** `index.html` before publishing. For a site, return JSON from an authenticated GET before your catch-all page handler. See how [Tally imports the file and routes the request](../Examples/Tally/desk/app/tally.hoon). Don't add a new clause to `desk.docket-0`.

Check the ID and version against the file before you publish it. Run these commands from the Aero checkout:

```sh
swift run aero-check tally 1.0.0 Examples/Tally/desk/aero.json
```

Change `1.0.0` to `0.9.0` in that command. The check fails because the compiled version is below the minimum. Unknown JSON keys are ignored.

## 3. Add your SwiftUI screen

Open `App/Aero.xcodeproj`. The `Aero` target includes Swift files under `App/Aero/` automatically. Start with [TallyModule.swift](../App/Aero/Tally/TallyModule.swift). The adapter between Aero and the SwiftUI view is small:

```swift
struct TallyModule: NativeScreen {
	let id: ModuleID
	let version: ModuleVersion

	init() throws {
		id = try ModuleID("tally")
		version = try ModuleVersion("1.0.0")
	}

	@MainActor func makeView(_ context: NativeContext) -> AnyView {
		AnyView(TallyScreen(access: context.access, openWeb: context.openWeb).id(context.id))
	}
}
```

`NativeScreen` belongs to the iPhone app, not the Swift package. The shell supplies a fresh [NativeContext](../App/Aero/ShipShell.swift) on each open. Use `context.charge` for the selected desk, `context.ship` for the signed-in identity, and `.id(context.id)` to keep SwiftUI state local to that visit. Keep `makeView` free of network requests. SwiftUI can call it more than once.

To adapt Tally to your app:

1. Copy the file into a new folder under `App/Aero/`. Rename the module, screen, and counter types. Change `ModuleID` to match your manifest. Leave the original Tally example in place.
2. Replace the watch, JSON decoding, and poke with your agent's contract. Remove the example's preview if the data no longer fits. Start with a read if your app doesn't need writes.
3. Register one instance in [`aeroRegistry()`](../App/Aero/AeroApp.swift). For a development-only screen, add `modules.append(try YourModule())` beside Tally inside `#if DEBUG`. For release builds, remove the debug guard around **your** types and move the initializer into the main list. IDs must be unique.
4. Rebuild and run the **Aero** scheme. Connect to your development ship and open the desk. A change to `aero.json` alone cannot add the screen to an existing binary.

To maintain the view in your own Swift package, accept `any ShipAccess` and a ship identity. Link the package to the app target and keep the `NativeScreen` adapter in Aero. A standalone app can instead [own its own session](aerokit.md).

The launcher normally uses the title from Docket. Set the module's optional `title` only to rename a desk whose name equals the module ID. [Forge](../App/Aero/Forge/ForgeModule.swift) does this for `%urgit`.

## 4. Connect the view to Gall

Tally's [agent](../Examples/Tally/desk/app/tally.hoon) owns the count. Each call goes through `context.access`, scoped to this open. The shell owns login, the Keychain, the Eyre channel, and teardown.

| In Swift | On the ship | Meaning |
| --- | --- | --- |
| `scry(app:path:)` | `+on-peek` at `/x/count` | Read a snapshot. Pass `ShipPath("/count")`, not the full `/~/scry/tally/count.json`. |
| `subscribe(app:path:ship:)` | `+on-watch` at `/count` | With `ship: nil`, watch the local agent. Tally sends the current count and then a fact on each increment. |
| `poke(app:mark:json:)` | `+on-poke` with `%json` | `.string("increment")` asks the agent to add one. The acknowledgment isn't a new count. |
| `fetchJSON(path:)` or `request(_:route:)` | The app's HTTP handler | Read JSON or send an HTTP request and inspect the response status and bytes. |

Drive the watch from `.task`. When you leave, SwiftUI cancels the reader and the shell ends its `ModuleScope`. In-flight work can finish and events can already be buffered. Respect cancellation before publishing changes. If you stop watching while the screen stays open, unsubscribe with the original `Subscription`.

An interruption makes the count stale. On a new successful watch acknowledgment, Tally reads a snapshot because a fact could have been missed. Its counter only increases, so an older queued fact can't replace a larger snapshot. For data that can decrease, use your agent's revision or snapshot rules instead.

Never retry an unconfirmed write automatically. The ship may already have applied it. See [AeroKit's write and recovery examples](aerokit.md#send-a-poke).

## 5. Verify the web path

In Tally's Swift initializer, temporarily change the module version to `0.9.0`. Rebuild and reopen Tally with the same ship. The web form should open and show the existing count. Restore `1.0.0`, rebuild, and check the native screen again.

Aero also opens the web app for a missing, redirected, HTML, or malformed manifest, an unregistered ID, or a failed manifest fetch. A glob can return `200` and its index page for a missing file. Inspect the body, not just the status. A screen can call `await context.openWeb()` when it can't read the agent's data. Users can choose **More > Open on web** at any time.

There is one built-in exception. After a manifest fails to resolve, Aero can still open [Groups](../App/Aero/Groups/GroupsModule.swift) for the `%groups` desk at Docket version `12.2.0` or newer. New modules should use a manifest.

### Diagnose the installed desk

For a read-only check, export `AERO_SHIP_URL` and `AERO_SHIP_CODE` in a trusted shell. Use an HTTPS origin, or HTTP on loopback for a disposable ship. Read the code without echoing it or putting it in shell history. In Bash:

```bash
read -r -p 'Ship URL: ' AERO_SHIP_URL
read -r -s -p 'Access code: ' AERO_SHIP_CODE; echo
export AERO_SHIP_URL AERO_SHIP_CODE
swift run aero-check tally 1.0.0 --desk tally
unset AERO_SHIP_URL AERO_SHIP_CODE
```

The checker looks up the desk, prints the manifest path, and compares the served file with the ID and version you passed. It doesn't inspect your installed binary or apply built-in bindings. If the check passes but the app opens on the web, check target membership, build configuration, registration, and calls to `openWeb()`.

When you change a wire format, ship a reader that understands both formats first. Raise `minVersion` when the old reader is no longer safe. Keep the web app usable for older builds.

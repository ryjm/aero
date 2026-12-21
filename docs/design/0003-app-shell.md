# App shell

> Historical design. For current build instructions, see the [README](../../README.md).

## Problem

Aero is an iPhone app that logs into one Urbit ship and opens that ship's docket apps. AeroKit already logs in, lists charges, and resolves a native module or nil. The app draws the screen. This document is that app.

The cookie is the hard part. Eyre gives any request with no cookie a guest cookie named `urbauth-~ship`. That guest value replaces a real session. AeroKit keeps the cookie inside `AeroSession` and sends it on its own requests. `WKWebView` uses a different store, `WKHTTPCookieStore`. A cookieless first load writes the guest cookie into that store. The app has to seed the real cookie before the first load. AeroKit cannot import WebKit, because the Linux package job would stop compiling.

The +code is stored in the Keychain. There is no push and no Tlon-hosted login. The minimum system is iOS 17.

## Usage

The app target links the local AeroKit package. Views talk to `ShipShell`. They do not see `AeroSession`, the +code, or the cookie.

```swift
@main
struct AeroApp: App {
    @State private var shell = ShipShell(
        registry: try! NativeRegistry([]),
        codes: KeychainCodeStore(),
        addresses: DefaultsAddressStore()
    )

    var body: some Scene {
        WindowGroup {
            ShellView(shell: shell)
                .task { await shell.restore() }
        }
    }
}
```

`restore` reads the ship URL from `UserDefaults` and the +code from the Keychain, then calls `login` again. The actor starts signed out. The package will not accept a saved cookie.

The connect form validates the ship URL and code before starting login. Invalid input shows an error symbol and correction beside its field, moves keyboard focus there, and announces the error. The field's accessibility hint retains the correction. Return advances from the URL to the code, then submits. Rejection restores code focus; an unreachable ship restores URL focus. Fields and submission are disabled while connecting. The access-code field explains where to find `+code`.

The form preserves the code through validation and connection failures. Closing the form after success or cancellation clears the secure draft. Saved-ship connection updates cannot rewrite a separate Add ship draft. The form displays a connection failure only when its address matches the draft URL.

The list shows `charges()`. A tap calls `open`. A module that conforms to `NativeScreen` shows that module's view. Nil opens the web view at `charge.pageURL(on:)`. A glob page uses the glob base, not the desk. A site page uses the site path. Install, suspend, hung, unknown, and a mismatched href do not open.

```swift
let manifest = try? await session.nativeManifest(for: charge)
let module = registry.resolve(charge: charge, manifest: manifest)
opened = Destination.choose(charge: charge, module: module, ship: shipURL)
```

`try?` turns a thrown manifest fetch, including a 500, into nil. Nil is the web view when the charge has a page. The error is not logged.

The shipping registry is empty. `AeroTests` registers `ProbeScreen` and calls the same `Destination.choose`. The app target does not compile `ProbeScreen`.

## Shape

`Connection` is the connection state. It has no booleans and no code.

- `signedOut` means the form is empty of a session.
- `connecting(ShipAddress)` means one login is in flight for that address.
- `ready(ShipAddress, Ship, ChargeList)` means login succeeded.
- `failed(ShipAddress, ConnectionFailure)` identifies the failed ship and reason. First-run and add-ship failures stay in the form. A saved ship stays on its home screen so switching and removal remain available.

`ChargeList` is `loading`, `loaded([Charge])`, or `failed`. It lives inside `ready` because a list failure is not a signed-out ship. `ConnectionFailure` is `rejected`, `unreachable`, or `storage`. It stores no string. `AeroError.invalidShip` carries the raw `Set-Cookie`, and that string must not reach the UI or a log.

`transition(_:_:)` is a pure function. It returns the next `Connection` and no effect list. An effect list would restate `login` and `charges()` as cases the shell immediately turns back into those calls.

- `submit` from `signedOut` or `failed` becomes `connecting`. From `connecting` or `ready` it returns the same value.
- `restore` from `signedOut` becomes `connecting`. From any other phase it returns the same value, so a second launch task does not log in again.
- `accepted` from `connecting` becomes `ready` with `ChargeList.loading`. Any other phase ignores it.
- `rejected` from `connecting` becomes `failed`. Any other phase ignores it.
- `listed` from `ready` replaces the charge list with `loaded`. A second `listed` replaces the rows.
- `listFailed` from `ready` while `loading` becomes `failed` on the list. The phase stays `ready`.
- `disconnect` from `ready` or `failed` becomes `signedOut`. From `connecting` it returns the same value, so one in-flight login is allowed to finish.

`ShipShell` is a `@MainActor` `@Observable` class. It owns the one `AeroSession`, the `Connection`, the optional `Opened`, the registry, the Keychain, and the address store. Views read `connection` and `opened` and call `connect`, `restore`, `open`, and `disconnect`.

`connect` parses a `ShipAddress` first. A string that is not `http` or `https`, that has no host, or that has userinfo does not change the phase and does not touch the Keychain. The +code must not travel in the URL. When `transition` returns the same value, `connect` returns before `login`. Otherwise it stores `connecting` and logs in. The address and the code are written only after `AeroSession.login` succeeds. A rejected code is not stored. `loginRejected` is a credential rejection only for status 400, 401, or 403, and that becomes `rejected`. A 429, a 5xx, and `invalidShip` become `unreachable`. Every other error becomes `unreachable`. A Keychain error becomes `storage`. The `AeroError` value is dropped.

`restore` reads the active ship from the saved fleet and its code from the Keychain. Missing credentials produce `rejected`. A credential rejection during restore deletes the saved code and marks the ship as needing a code. A Keychain failure produces `storage`. An unreachable ship keeps its credentials. The home screen offers **Enter code** for rejection or storage failure and **Try again** for an unreachable ship. Code entry preloads the saved URL. Cancel returns to the home screen without hiding the ship switcher. The logbook shows the age of saved data; the dock shows the failure.

The session is created when a login starts and replaced when the address changes. The same address reuses the actor. A failed `login` leaves any previous cookie in place inside AeroKit, and this shell does not call `login` again while `ready`. Disconnect drops the actor.

Opening a charge is not a connection state. `Opened` is `native(any NativeScreen)` or `web(WebSeed)`. Each `open` takes a token and replaces the previous one. `closeOpened` and `disconnect` clear it. After every await, `open` returns without writing `opened` when the token no longer matches. `Destination.choose` is pure. No page URL returns nil, even when a module resolved. A `NativeScreen` returns `.native`. Any other result with a page returns `.web` only after the shell has built a `WebSeed`. The list view renders `opened`. It does not resolve again.

`NativeScreen` refines `NativeModule` with `makeView() -> AnyView`. The cast is the view lookup. There is no second id-to-view map. `NativeModule` stays free of SwiftUI.

`ShipAddress` is the canonical ship URL. The host is lowercased. The path, query, and fragment are removed. A default port is removed. The Keychain account and the saved string are that URL. `AccessCode` is the +code. Its description is `AccessCode(redacted)`. Its mirror has no children, so `dump` does not print the code. The raw string stays in the file that writes the Keychain. The Keychain item is `kSecAttrAccessibleWhenUnlockedThisDeviceOnly`.

Image and color are display only. A color string is a swatch when a leading `0x` and the dots come off and six hex digits remain, as in `0xd9.7706`. Anything else draws no swatch. An image is shown when it is an absolute `http` or `https` URL, or a relative path joined to the ship, and the path does not end in `.svg`. `AsyncImage` does not send the session cookie. An icon that requires auth can fail. The title still shows. A relative icon request uses the shared `URLSession`, which is not AeroKit's session and not the web view's store, so a guest cookie there does not replace the login.

## Page URL

`Charge.pageURL(on:)` is public. `manifestPath` stays internal. Both read one private served pair.

| Charge | Page |
| --- | --- |
| Glob href and glob chad | `/apps/<base>/` with the trailing slash. The base is the glob base, not the desk. |
| Site href and site chad | `ShipPath.wire`, with no slash added. |
| Unknown href, install, suspend, hung, unknown chad, or a mismatched pair | Nil. |
| Ship URL that is not `http` or `https`, or that has no host | Nil. Query and fragment on a valid ship are dropped. |

A desk `landscape` whose glob base is `groups` opens `https://<ship>/apps/groups/`. The manifest for that charge stays `/apps/groups/aero.json`.

The join is one internal function. `pageURL(on:)` and `EyreTransport.makeRequest` both use it. `makeRequest` still sets the method, the cookie header, and the timeouts. The function only builds the URL.

## Cookie

`Urbauth` is the cookie name and the cookie value. `AeroSession.urbauth()` returns it when the phase is `ready`, and nil otherwise. The name is `urbauth-~ship`. The initializer is internal. `description` prints the name only. `customMirror` exposes the name and not the value, so `dump` does not print the cookie. `AeroError.invalidShip` is unchanged.

`SessionCookie` stays internal. `urbauth()` splits the stored `name=value` header on the first `=`. It does not parse `Set-Cookie` again.

The app builds one `HTTPCookie` with that pair, the ship host as the domain, path `/`, and `isSecure` only for `https`. `WebHarbor.seed` writes it into the ship's `WKWebsiteDataStore` and returns only inside the `setCookie` completion. `ShipWebView` accepts a `WebSeed` and loads that URL in that store. It has no initializer that takes a bare URL. Each saved ship has one persistent store, named by a UUID hashed from the ship URL, so its cookies, local storage, and HTTP cache survive closing an app and relaunching Aero, and another ship never sees them. Disconnecting a ship or forgetting it removes every kind of data from its store before it deletes the ship's code and saved entry, and no ship can board until that finishes. A kill during the wipe leaves the ship listed, so its leftover data never outlives the entry that the same URL would reuse. A fresh non-persistent store per open took a median 257 ms on the simulator and threw away every cached script; setting the cookie on the kept store takes about 2 ms. The first open after a relaunch still takes about 300 ms from tap to push, as it did with the non-persistent store. Every open sets the cookie again before it loads, so a refreshed login, or a page that cleared or replaced its cookie with Eyre's guest value, still loads with the session's cookie. A crash before the completion returns no seed, so nothing loads.

This getter exists because the web view's store is not the jar AeroKit refuses. The session is the only object that already holds the login cookie. Returning the pair keeps WebKit, the domain, and the path out of the package.

## Project

The app is an Xcode target under `App/`. `Package.swift` stays the AeroKit library. The checked-in project uses synchronized root groups for `App/Aero`, `App/AeroTests`, and `App/AeroUITests`, so a new Swift file does not edit the project. The shared scheme is `Aero`. It runs `AeroTests` and `AeroUITests`. It does not run `AeroKitTests`.

The bundle id is `ryjm.aero`. The deployment target is iOS 17.0. The language mode is Swift 6. Signing is manual. There is no team and no App Store setup. Device builds stay unsigned. Simulator builds use an ad-hoc signature, so the process has an application identifier and the Keychain accepts the code. `Info.plist` sets an empty launch screen and `NSAllowsArbitraryLoads`, because the user can type an `http` ship URL.

The Keychain service is `ryjm.aero.code`. The account is the canonical ship URL. The item is `kSecAttrAccessibleWhenUnlockedThisDeviceOnly`, so it is readable while the device is unlocked and it stays on this device. `write` updates an existing item or adds one. It does not delete first.

The `ios` job sits beside the existing `linux` and `macos` jobs. Those two jobs stay `swift build` and `swift test` on Swift 6.2.1. The new job runs on `macos-26`, selects `/Applications/Xcode_26.6.app`, and runs `xcodebuild test` for the `Aero` scheme. `xcodebuild -showdestinations` on that image lists only the simulator placeholder. The image ships the iOS 26.5 runtime, including iPhone 17, and the job takes that device id from `xcrun simctl list devices available`. The UI test launches the app and checks that the ship URL field and the code field exist. It does not type a code.

### Project setup

| Shape | What a reviewer reads | CI | Outcome |
| --- | --- | --- | --- |
| Checked-in `.xcodeproj` with synchronized groups | Swift files, `Info.plist`, the shared scheme. The project file is settings and the package link. | `xcode-select` to Xcode 26.6, then `xcodebuild test`. No new installer. | Pick. One app scheme. The package jobs stay `swift test`. |
| XcodeGen or Tuist | A short spec. CI builds a generated project that is not the reviewed file. | The job installs a generator and pins it next to Xcode. | Loses. A second project tool is a second package manager, and the two pins can drift. |
| SwiftPM-only app | `Package.swift` only. | `swift test` stays one tool. | Loses. This package has no app product, so there is no bundle, no Keychain entitlement path, no `WKWebView` host, and no `XCUIApplication` launch. |

### Navigation and state ownership

| Shape | Who owns `AeroSession` | What is pure | How an app opens |
| --- | --- | --- | --- |
| `ShipShell` plus `transition` | `ShipShell` holds the one actor. Views never receive it. | `transition` returns the next `Connection`. `Destination.choose` returns native, web, or nil. | `open` sets one `Opened` after choose. The host view renders that value. This is the pick. |
| View-owned session and flags | Whichever view created the actor. | None. Loading, signed-in, and error are separate fields. | Each view calls `charges`, `nativeManifest`, and `resolve` itself. Loses. The phase rules are not testable without the actor, and two screens can each create a session. |
| A reducer that returns an effect list | The store owns the session and a command queue. | The reducer returns `login`, `saveCode`, and `loadCharges`. | Open is another case on the same enum. Loses. The shell switches on the effect and calls the method of the same name. The enum is a second copy of the shell. |

### Cookie handoff

| Shape | AeroKit surface | Who orders the first load | Outcome |
| --- | --- | --- | --- |
| `urbauth()` name and value, then `WebSeed` | One optional value. Nil unless ready. Description prints the name only. | `WebSeed.make` returns after `setCookie`. `ShipWebView` cannot take a bare URL. | Pick. The session already parsed the cookie. The app owns WebKit. The unseeded load is not a value the view can hold. |
| A WebKit-free cookie-store protocol on AeroKit | A write method the app implements. | Still the app. The protocol does not know `WKHTTPCookieStore` completion order. | Loses. The protocol is the WebKit call with the type names removed, and it is a second way to apply the cookie next to the `Cookie` header the session already sends. |
| A `WKURLSchemeHandler` proxy | No cookie API. The handler fetches the page. | The handler, if every request uses the custom scheme. | Loses. `setURLSchemeHandler` cannot claim `http` or `https`. A custom scheme changes the page origin, so the ship's scripts no longer share the ship. The handler would be a second HTTP client. |

## Synthesis

Two sketches were compared. Both picked the synchronized Xcode project and a name-and-value cookie read. The base is `ShipShell` with `transition` returning only the next phase.

The other sketch contributed four pieces. `Charge.pageURL(on:)` shares the URL join with `makeRequest`, so the app does not keep a second copy of the glob-base rule. `WebSeed` is constructable only after `setCookie` returns, on a non-persistent store. `ChargeList` sits inside `ready`, so a failed list is not an empty list and not a signed-out ship. The `ios` job pins `macos-26` and Xcode 26.6. The simulator build is ad-hoc signed.

The effect list, the per-attempt actor, and a login attempt token were not taken. One in-flight login and a `disconnect` that waits until that login finishes make a login token unnecessary. An open still has its own token, because two opens share one session. A custom image loader was not taken. `AsyncImage` does not write the web view's cookie store.

The cookie-store protocol and the scheme-handler proxy were rejected in both sketches.

## Tradeoffs accepted

- We accept a checked-in project file, in exchange for a CI job that does not install a generator. Synchronized groups keep new Swift files out of that project file.
- We accept a public cookie name and value, in exchange for AeroKit never importing WebKit. Description and mirror redaction are the guard against a stray print or `dump`. Callers must still not print `value` or the `HTTPCookie`, because the cookie's own description includes the value.
- We accept that app unit tests run on the iOS job and not on Linux, in exchange for keeping SwiftUI and WebKit out of AeroKit. `pageURL(on:)` and `urbauth()` run in `AeroKitTests` on Linux.
- We accept that the app job compiles AeroKit with Xcode 26.6's Swift while the package jobs pin Swift 6.2.1, in exchange for the simulator, the Keychain, and `WKWebView`.
- We accept `NSAllowsArbitraryLoads`, in exchange for a ship URL the user typed as `http`.
- The saved fleet retains ships that need a new code. Disconnect deletes the active ship's code and fleet entry, then restores the next active ship if one remains. A failed Keychain delete keeps the entry and shows a storage failure on its home screen.
- One login runs at a time. The form keeps its submitted draft until success or cancellation, and the user can correct it after failure.
- We accept that a web view already on screen is not reseeded after AeroKit's silent re-login, in exchange for seeding at each open. The next open reads `urbauth()` again.
- We accept that SVG icons and auth-only icons may not appear, in exchange for not adding an image parser or a second HTTP client.
- We accept an empty production registry, in exchange for proving the native path in the unit-test bundle.
- We accept `try! NativeRegistry([])` at the app entry, in exchange for an empty registry that cannot throw `duplicate`.

## Alternatives considered

`Charge.pagePath` plus a join in the app keeps the ship URL off the docket type. It also leaves the path-replace rule in two places. `pageURL(on:)` hides that rule next to `makeRequest`. The charge still does not attach a cookie.

A `#if DEBUG` probe in the app registry makes the native path visible on a device. The shipping registry and the debug registry would be two lists. `ProbeScreen` in `AeroTests` calls `Destination.choose` and renders `makeView()`. That is the function the shell uses.

A long-lived session that stays across a failed login to a new URL would keep the previous cookie. This shell replaces the actor when the address changes, and it does not start a new login while `ready`.

## Decisions

- The connection state is `Connection`. `transition` returns that value and nothing else.
- The cookie API is `Urbauth` and `AeroSession.urbauth()`.
- The page helper is `Charge.pageURL(on:)`.
- The project is a checked-in synchronized `.xcodeproj`. Xcode 26.6 is the pin.
- The example module is `ProbeScreen` in the test target only.

## What a real ship still has to prove

Linux tests can prove `pageURL(on:)`, `urbauth()`, and the phase function once the iOS job exists for the phase function. They cannot prove that a `WKWebView` stayed logged in. A device is not part of this change. The ship at `~master-littel-wolfur` needs a manual pass for login, the charge list, a glob page, a site page, and a reload that does not pick up a guest cookie.

## Home appearance

`AeroTheme.swift` owns the adaptive `Color.shore` and `Color.tide` colors, fixed-light `Color.shoreLight`, and the Dynamic Type roles in `AeroTypography`. The ship panel and dock share `HomeSurface`. The ship identity uses the pale shore color with black text in both appearances, retaining a distinct high-contrast control over the ocean. Connection metadata uses the system subheadline style; logbook counts retain the serif title style.

Harbor uses opaque sea-green surfaces. The dock and ship panel adapt to dark appearance and share a 28-point expanded-panel radius. A 0.12-opacity primary-color hairline separates these surfaces from the ocean. Increase Contrast makes the outline fully opaque. At accessibility text sizes, the ship pill becomes a rounded rectangle so multiline names stay inside its surface. All logbook icon columns scale with text and use the same width and font weight. The dock retains its original transition transaction so row reordering uses stable geometry.

`LookShotTests` is an opt-in capture suite. Set `LOOK_SHOT=1` in the test runner environment to capture home, expanded apps, ship panels, and completed ship switches in light and dark appearances. Its largest-text case checks that the last app remains reachable and captures the long ship name. Normal test runs skip both capture cases.

## Connection audit captures

`ConnectionFormTests` runs the behavioral regressions in the normal UI suite. `ConnectionAuditTests` captures light, dark, and AX5 journeys only when `AUDIT_SHOTS=1`. The shared scheme passes that build setting into the test environment. To capture the journeys, pass `AUDIT_SHOTS=1 -only-testing:AeroUITests/ConnectionAuditTests` to `xcodebuild test` or `test-without-building`. Without the setting, all three capture tests skip.

`TaskLookShotTests` uses the same gate. It shoots every task look only when `AUDIT_SHOTS=1`; pass `-only-testing:AeroUITests/TaskLookShotTests` to capture them. `TaskLookAuditTests` runs in the normal UI suite.

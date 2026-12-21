# Native modules

> Historical design. See [Build a native module](../native-modules.md) for the current manifest rules, including built-in bindings.

## Problem

Aero is a web-first shell. An installed docket app stays in the web view unless that app names a native module the binary already contains. Docket has no field for this. `desk/mar/docket-0.hoon` rejects an unknown clause, so a new clause would break desks on ships that have not updated. The hint has to live at the app's own web path.

Docket serves a glob from `/apps/<base>/`. If the exact file is missing, `payload-from-glob` answers 200 with `/index/html`. A missing hint must mean web. It must not mean the ship failed. Site apps are served by their own agent at the `href` path, and that agent can answer 404.

`AeroSession.scry` returns `/~/scry/docket/charges.json` as `JSONValue`. `charges()` parses that document at the boundary.

The iOS app, `WKWebView`, Keychain, and push are out of scope. This package decides whether a charge opens native code or the web view.

## Usage

The caller lists charges, asks the ship for each hint, and resolves that pair against modules compiled into the binary. One failed fetch opens that app on the web and the loop continues.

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

`showWeb` and `showNative` belong to the app. AeroKit does not import SwiftUI.

A glob app such as groups is fetched at `/apps/groups/aero.json`. A site app whose `href` is `/apps/seer` is fetched at `/apps/seer/aero.json`. The file is this object.

```json
{"module":"seer","minVersion":"1.0.0"}
```

`charges()` and `nativeManifest(for:)` use the session cookie and the same one-time re-login as `scry`. `resolve` does not use the network.

## Shape

A charge is one desk. `charges()` returns the desks from the `%initial` map, sorted by desk. A desk name that is not a term is skipped. A charge with no title is skipped. Every other desk stays in the list.

`ChargeHref` is a glob base, a site path, or unknown. A glob carries a `Term` base. A site carries a `ShipPath`. The glob download hash and location are not part of the charge. The session only needs the base to build `/apps/<base>/aero.json`. `Chad` is separate, because docket tracks install state independently of where the files live. The JSON encoder in `desk/lib/docket.hoon` writes `null` for `glob`, `site`, `install`, and `suspend`, and a string for `hung`. A new tag, or a payload that does not match that encoder, is `Chad.unknown`. The desk stays in the list.

`DocketVersion` is the docket version string when it is `major.minor.patch` with no leading zeros. The components stay decimal text, so a value larger than `Int` still parses. A version that does not match that grammar is nil, and the charge stays. Color is the string docket sent. A module id is a `ModuleID`, not a `Term` and not a desk name. A module version is a `ModuleVersion`, not a `DocketVersion`. The grammars match. The types do not. A module version that does not fit in `Int` is no manifest.

The hint is `NativeManifest`, with `module` and `minVersion`. Unknown keys are ignored. A missing key, a wrong type, or a version that is not `major.minor.patch` means there is no manifest. HTML and bad JSON return nil. They do not throw.

`Charge.manifestPath` is internal. It returns a path only when the href and the chad agree that the app is served. Glob plus glob chad is `/apps/<base>/aero.json`. Site plus site chad is the site path with `aero.json` added. Install, suspend, hung, unknown, and a mismatched pair return nil. The session then sends no GET.

`NativeModule` is the protocol an app author compiles in. It exposes an id and a version. It does not expose a view. `NativeRegistry` owns the set of modules and rejects a duplicate id at init. `resolve(charge:manifest:)` returns the module, or nil for the web view.

- No manifest, or the charge is not served, returns nil.
- An unknown module id returns nil.
- A registered version lower than `minVersion` returns nil.
- An equal or higher version returns that module.

The public methods are `charges()`, `nativeManifest(for:)`, and `NativeRegistry.resolve`. The session hides the scry path, the cookie, the content type check, and the redirect. The registry hides the version comparison. The caller still sees charges, manifests, and the module or nil, because those are the decision.

There is no cache. The charge version is already on `Charge`. A caller that wants to skip a repeat GET can keep the last manifest next to that version. A cache inside the session would be a second copy of the same fact.

## Manifest designs

| Design | Hint | Missing file | Author edits | Depth |
|---|---|---|---|---|
| `aero.json` next to the app | `module`, `minVersion` | Web. 200 HTML from the glob fallback is not JSON, so it is also web | One new file | The session hides the path and the fallback |
| `related_applications` inside `manifest.json` | PWA platform `urbit-ios`, id, `min_version` | Web, but only when that file is absent or has no matching platform | The existing web manifest, which many apps do not have | The caller must know which PWA fields are the hint and which belong to the browser |
| `<meta>` in `index.html` | attributes on the page | Web, because the page is HTML the client already expected | The app's HTML | A new HTML parser, and the hint is mixed into the page |

The pick is `aero.json`. The file is the whole hint, so a browser never has to accept an unknown platform value. Tlon's groups manifest is a PWA file with `start_url` `/apps/groups/`. Leaving that file alone means an app opts in by adding one file, which is the architecture A rule. A `<meta>` tag loses because the client would parse HTML, and the hint would live in the page.

`aero.json` still pays for one GET per served charge. The response is small. The session does not cache it. That GET does not follow redirects. A 307 to login is web.

## Registry designs

| Design | Version rule | What the app keeps | What resolve returns |
|---|---|---|---|
| `NativeModule` protocol and `NativeRegistry` | One function in the registry | The module values it registers | The module, or nil |
| Map from module id to `ModuleVersion` | The same function | A second map from id to the UI type | The id, or nil |
| Closure the app passes in | Whatever the closure does | The closure | Whatever the closure returns |

The pick is the protocol and the registry. The binary is the source of truth, and the ship file is only a hint. Returning the module means the app does not keep a second table that can drift from the versions. A bare map hides less and forces that second table. A closure hides the version rule from the SDK, so two apps can disagree about what "below the minimum" means.

`resolve` takes the charge and the manifest. The charge decides whether the app is served. The manifest names the hint. Neither input is fetched inside `resolve`, so tests pass a value and read the result.

A module may carry a `title`, the name its native screen uses for itself. `NativeRegistry.labeled` gives that title to every charge whose desk equals a module id, and the shell applies it when the charge list loads, before any manifest is fetched, so the dock, the app list, the island and the opening cover all use the screen's name. `ForgeModule` is `urgit` and titles its desk "Forge"; the other modules carry no title and keep the docket's. A desk whose manifest names a module with another id keeps its docket title, since the match runs before any manifest arrives.

## Synthesis

`aero.json` is the base for the hint. Nothing was grafted from the PWA shape. Its platform list would matter if one file had to name iOS and another client. This package is the iOS client, and a second platform can be a later key that old parsers ignore.

The protocol registry is the base. The map design contributed the plain version compare, which the registry uses and does not leave to the caller. The closure was rejected.

## Tradeoffs accepted

- We accept a GET for every served charge, in exchange for leaving the cache out.
- We accept that 404, HTML, bad JSON, and a redirect are web, in exchange for the glob fallback and a login redirect never becoming a ship error.
- We accept that a 5xx throws, in exchange for a 500 not looking like "this app has no native interface". The caller catches that error for one charge and continues.
- We accept term-shaped module ids, in exchange for reusing the name check `Term` already has. An id with a dot is no manifest. A wider alphabet can be added later.
- We accept no view type on `NativeModule`, in exchange for tests on Linux and no SwiftUI in this package.
- We accept a null chad payload for every tag except `hung`, in exchange for matching the docket encoder. A payload that does not match is `Chad.unknown`, and the other desks stay.
- We accept an opaque docket version, in exchange for a Hoon atom that does not fit in `Int` still naming a real app.

## Alternatives considered

A docket clause was rejected before this package. It fails `!<` on today's ships. A clay scry for a desk file was rejected because `/_~_/` was not tested and because a glob-only desk may have no agent. Both sit outside architecture A.

Putting `prefer_related_applications` in the manifest was rejected. That flag asks a browser to prefer a native app. This contract does the opposite when the module is missing or old. It opens the web view.

## Decisions

- The file name is `aero.json`.
- A 500 throws. The example catches that error per charge.
- Module ids stay within the characters `Term` already accepts.

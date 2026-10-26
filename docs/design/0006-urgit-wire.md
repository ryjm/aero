# Urgit wire

## Problem

%urgit is a git host that runs on the ship. Its JSON API lives under `/apps/urgit/api`. Repository names, file paths, ref names and search text appear in the URL, and most routes take a query. `ShipPath` cannot carry any of that: a knot is lowercase letters, digits, `-`, `.`, `_` and `~`, and a `ShipPath` has no query. Nothing in AeroKit could send a DELETE either.

The App reads urgit through the same `ShipAccess` handle every native module uses. The decoding of urgit's replies has to run on Linux, under `swift test`, against fixtures written from the Hoon encoders. That rules out the App target for the client.

## Usage

```swift
import AeroKit
import UrgitKit

let urgit = UrgitClient(context.access)
let repos = try await urgit.repositories()
let name = repos[0].name
let listing = try await urgit.files(name, at: .ref(RefName.branch("main")))
let page = try await urgit.commits(name)
let more = try await urgit.commits(page.next)
let sync = try await urgit.deskSync(name)
for try await snapshot in try await urgit.activity() {
    show(snapshot)
}
```

A module that needs a raw route builds a `ShipRoute` and passes it to `request(_:route:)`.

```swift
let route = try ShipRoute(try ShipPath("/apps/urgit/api"))
    .appending(contentsOf: ["repository", "My Repo", "file", "Read Me.md"])
    .adding(query: "ref", "refs/heads/main")
let reply = try await access.request(.get, route: route)
```

`route.target` is `/apps/urgit/api/repository/My%20Repo/file/Read%20Me.md?ref=refs%2Fheads%2Fmain`.

## ShipRoute

`ShipRoute` is an ordered list of decoded segments plus an ordered list of decoded query items. It starts from a `ShipPath`, so every route begins with a validated base, and it grows by `appending(_:)`, `appending(contentsOf:)` and `adding(query:_:)`. Those methods throw `AeroError.invalidPath` for an empty segment, `.`, `..`, a segment containing `/` or NUL, or an empty query name. A query value may be empty.

Encoding happens once, in `target`. It works on UTF-8 bytes. The RFC 3986 unreserved set, `A-Z a-z 0-9 - . _ ~`, stays literal. Every other byte becomes `%XX` with uppercase hex, in segments, names and values alike. So `+` is `%2B`, `/` inside a segment or value is `%2F`, and space is `%20`. Equality and hashing are on the decoded parts, so `ShipRoute(ShipPath("/a/b"))` equals `ShipRoute(ShipPath("/a")).appending("b")`.

`ShipPath` is unchanged. It still means a Clay-shaped path of knots, which is what scry, subscribe and `fetchJSON` take, and what Eyre's `stap` parses. Widening it would have let a space or an uppercase letter into every scry and watch path in the SDK, and the App's existing callers and test fakes record `ShipPath` values. `ShipRoute.shipPath` returns the same `ShipPath` when every segment is a knot and the query is empty, and nil otherwise, so a fake that only expects plain paths can keep asserting on them.

`ShipAccess` now requires `request(_:route:)`. A protocol extension keeps `request(_:path:)` and forwards through `ShipRoute(path)`, so no existing caller changed. `AeroSession` and `ModuleScope` conform; the scope still calls `admit()` first.

`shipRequestURL(_:target:)` treats its argument as an already-encoded target. It splits at the first `?`, checks that the path starts with `/` and that both halves contain only unreserved characters, `/`, `=`, `&` and well-formed `%XX` escapes, and then sets `percentEncodedPath` and `percentEncodedQuery`. A bad target returns nil, which becomes `AeroError.invalidURL`, rather than tripping the Darwin trap on an invalid percent-encoded component. An empty query after a `?` is also nil. Every existing path in the SDK is made of knots and terms, so its URL is byte-identical to before.

## DELETE

`ShipRequest` gains `.delete` and `.deleteJSON(JSONValue)`. The first sends no body and no content type. The second sends the JSON as `application/json`. They mirror `.get` and `.postJSON`. The PR1 sketch wrote `case delete(JSONValue?)`; the synthesis replaced the optional with two cases, and the code follows the synthesis.

A DELETE goes through the same path as a POST: one re-login and retry after a 401, a 403 or a redirect to `/~/login`. A transport failure becomes `http(status: 0)` and is not retried, so a DELETE that may already have run is never sent twice.

## UrgitKit

`UrgitKit` is a second library product in the package. It depends on AeroKit and nothing else. `UrgitKitTests` runs on Linux against fixtures under `Tests/UrgitKitTests/Fixtures`, each written by hand from the encoder arm named in that directory's README.

`UrgitClient` takes any `ShipAccess`. Its methods are `repositories`, `repository`, `files`, `file`, `fileHistory`, `blame`, `commits` with and without a cursor, `commit`, `compare`, `search`, `deskSync` and `activity`. Every HTTP method builds a `ShipRoute` under `/apps/urgit/api` and GETs it. Pull and issue detail wait for the screens that show them.

Names are parsed at the boundary and trusted afterwards. `RepositoryName`, `RefName`, `GitOID`, `ClayRevision`, `FilePath`, `ItemNumber` and `SearchQuery` have failable initializers. `GitRevision` is a ref or a commit. `Revision` is a git revision or a clay revision. `CommitID` is an oid or a clay revision.

Three repository names in replies stay plain strings, because the server never validates them: `PeerActivity.repository` is whatever a remote peer put in its offer (`peer-offer` logs it at `urgit.hoon:1445-1453` before looking the repository up), `PullSource.repository` is the peer's own name for the branch it pushed (`:1438`, `:685`), and `ForgeNotification.repository` is a key of the local `repositories` map (`:697-699`, `:1235-1237`, `:1377-1379`, through `repository-notification` at `:2939`), which `%create` fills without validation. A `RepositoryName` on any of them would let one peer, or one issue opened on a dojo-made repository, break the activity feed or the repository list for everyone. `PeerOrigin.repository` is the upstream repository on the peer, validated when the fork is requested (`:3513-3514`), so it stays typed.

`repositories()` skips an entry whose `name` is not a valid `RepositoryName` and decodes the rest strictly; the `%create` poke does not call `valid-repository-name` (`urgit.hoon:2291-2304`, only the HTTP route at `:4727` does), so a repository made from the dojo can carry a name the client cannot route to. `repository(_:)` stays strict, because the caller already holds a valid name.

`commit(_:_:)` compares the id in the reply with the id it asked for and throws `UrgitError.wrongCommit` when they differ, so a reply for another revision is never shown.

`CommitPage.next` is nil once the next offset would pass 10,000, because `get-repository-commits` rejects a larger offset with a 422 (`urgit.hoon:4852`). The page still reports `total`, so a screen can say how much history is unreachable.

`activity()` subscribes to `/peer/activity` and yields one `ActivitySnapshot` per fact. A kick finishes the stream. The client never unsubscribes; `ModuleScope` owns that when the screen ends. A fact with a mark other than `json` is a malformed reply.

### Error model

`AeroError` passes through untouched: `unauthorized`, `closed`, `http(status:body:)` and the rest mean the same thing they mean for every other module. `CancellationError` passes through too.

`UrgitError` covers what urgit itself says.

- `rejected(status:message:)` is a non-2xx reply whose body is `{"error": "..."}`, which is what `api-error` in `git-http.hoon` writes. The message is urgit's.
- `unexpectedStatus(_:)` is any other non-2xx reply, such as Eyre's HTML 500 page.
- `malformed(status:path:reason:)` is a 2xx body that does not match the encoder. The path is a JSON path such as `$.changes[3].oldContent`, pointing at the field that failed.
- `wrongCommit(requested:received:)` is a well-formed commit detail for a commit other than the one requested.

Decoders throw `UrgitError` as a typed error. Every fixture is swept field by field: removing a field or changing its type must fail at exactly that path.

### Request numbers

urgit parses numbers in a request with `slaw %ud`. `get-repository-commits` reads `offset` and `limit` that way at `urgit.hoon:4849` and `:4851`, and `get-repository-issues` reads the issue number the same way at `:5069`. `slaw %ud` only accepts Hoon's dotted form: digits in groups of three from the right, no leading zero. `1000` is rejected and `1.000` is accepted.

So every number the client puts in a path or a query is formatted with dot grouping. Offsets go out as `0`, `50`, `999`, `1.000` and `10.000`. A clay revision in a `ref` query goes out as `r12` or `r1.234`. The same rule does not apply to replies: most numbers there are plain JSON numbers or plain digit strings, and the decoder accepts the dotted form only where the Hoon renders with `scot %ud`.

A clay revision in the commit path needs one more character. Eyre parses the request line with `apat:de-purl` and `deft` (`zuse.hoon:5465-5488`), which looks at the last path segment reversed, takes a run of alphanumerics up to a dot as the file extension, and leaves the rest as the segment. `/commit/r1.234` therefore reaches urgit as segment `r1` with extension `234`, and `get-repository-commit` reads only the segment (`urgit.hoon:4897`; the public route at `:3271` does the same), so the reply is revision 1. `get-repository` already joins the extension back with `api-terminal-name` at `:4785`; the two commit routes do not, which is the upstream fix. Until then the client sends `/commit/r1.234.`: the trailing dot makes the extension empty, which `sand %ta` accepts, and the segment stays `r1.234`. The dot is added only when the rendered id already contains one, so `r12` goes out as `r12`, which reaches urgit whole under any reading of `deft`, and only revisions from 1000 up depend on the trailing-dot behaviour. The plain form `r1234` is not an option, because `clay-revision-number` parses with `slaw %ud` (`git-repository.hoon:166-171`). Git oids have no dot and go out unchanged.

### Refs

A `ref` query carries the full ref name, `refs/heads/main` or `refs/tags/v1`, never the short form. `revision-oid` in `git-repository.hoon:64` looks the text up in the repository's ref map as given, then tries it as a 40-hex oid, then as a unique oid prefix of at least four characters. It never prepends `refs/heads/`. `RefName` therefore stores the full name and derives `short` and `kind` from it. `RefName.branch(_:)` builds the full name from a short one. Commit oids are sent as 40 lowercase hex characters. A nil revision omits `ref`, and the ship uses the repository head.

## Where the Hoon disagreed with the sketch

The Hoon wins in every case.

- `binding.lastClay` is rendered with `scot %ud` in `git-format.hoon:16`, so it arrives dotted, `"1.234"`. The sketch said all reply numbers are plain digits. The decoder parses strict dotted `@ud` for that field.
- Clay identifiers in requests go through `slaw %ud`, so the client sends `r1.000` for revision 1000 while replies carry `r1000`. The sketch wrote `r<N>` for both directions.
- Reply file paths come from `spat`, which adds a leading slash and does not escape. The sketch had no slash. `FilePath` accepts an optional leading slash.
- Git file-history entries carry no identity. The sketch gave them an author. `FileRevision.author` is nil for git and populated only for clay.
- `clay-link` direction is the closed set `clay-to-git` and `git-to-clay`. The sketch had a `String`. `ClayCommit.Mapped.direction` is an enum.
- `scot %da` renders month and day unpadded and hours, minutes and seconds padded to two digits, `~2026.10.1..09.05.00`, and omits the time at midnight (`hoon.hoon:13933-13945`). `HoonDate` accepts the padded and unpadded forms; the fixtures use the padded one.
- `clayRevision` and `mappedRevision` in clay status are JSON numbers, never the string `"0"`. The string none cases apply only to `lastClay`, `branchCommit` and `mappedCommit`.
- Beyond the sketch, `PullState` and `IssueState` are enums, issue `labels` and `assignees` are sets because the Hoon holds sets, and repositories, refs and releases are sorted by name or tag because they come out of Hoon maps.

## Where the routes differ from api.js

The spec said the routes match `fe/src/api.js` byte for byte. They match in shape and differ in these places, each on purpose.

- `commits`: api.js always sends `ref=`, empty when it has no ref, and plain `offset=1000`. UrgitKit omits `ref` when the revision is nil and sends `offset=1.000`, which is what `slaw %ud` accepts; a plain `1000` is a 422.
- `commit`: api.js sends the id it was given, which for a clay revision is the reply form `r1234`. UrgitKit sends `r12` as is and `r1.234.` for the reasons above.
- Encoding: api.js uses `encodeURIComponent`, which leaves `! ' ( ) *` literal. `ShipRoute` escapes everything outside `A-Z a-z 0-9 - . _ ~`. Eyre decodes both to the same segments.
- File paths: api.js drops empty segments with `filter(Boolean)`. `FilePath` rejects them, along with `.`, `..`, NUL, `/` and segments over 255 bytes.
- Activity: api.js GETs `/peer/activity` for one snapshot. UrgitKit subscribes to the `/peer/activity` watch path (`peer-ui-path`, `git-peer-transfer.hoon:227`) and gets the same JSON as a fact.

## Review B

- B1: `String(validating:as:)` is iOS 18 and macOS 15 in the Apple stdlib; the package declares iOS 17 and macOS 14, and Linux has no availability gating, so it only built here. `Blob` now decodes with `String(decoding:as:)` and keeps the text only if its UTF-8 bytes equal the input. Nothing else in `Sources/` is newer than the declared platforms; the `UInt128` in `Ship.swift` is a private struct, not the iOS 18 stdlib type.
- B2: trailing dot on the commit path plus the `wrongCommit` guard, both above.
- B3 and B4: plain strings, above. Review C extended the same treatment to `ForgeNotification.repository` and narrowed the trailing dot to ids that contain one.
- S1: `next` stops at offset 10,000, above.
- S2: the list skips invalid names, above.
- S3: `FilePath` stays strict for replies. Every reply path is built by `append-segment` (`git-tree.hoon:25-29`, used by `walk-tree-index` at `:90`, which feeds the files, search and blame routes) or `leaf-path` and `directory-path` (`git-clay.hoon:198-221`), and each checks `safe-segment` (`git-tree.hoon:13-23`, `git-clay.hoon:186-196`): not empty, not `.`, not `..`, at most 255 bytes, no NUL, no `/`. That is the same rule as `FilePath`. A tree entry that fails it makes the git walk return nothing (`git-tree.hoon:51`) and is skipped by the clay projection (`git-clay.hoon:253`), so no reply carries such a path and a crafted push cannot fail a screen through the path decoder.
- S4: `UrgitClient` never unsubscribes; the tests now wrap `FakeAccess` in a real `ModuleScope` and show that a kick and a consumer cancel each cause exactly one unsubscribe, with none left for `end()` to do.
- Fixture times are padded as `scot %da` writes them, `commit-clay.json` carries twelve rich entries before its first placeholder with Clay-shaped paths, `@uv` values are base32, the active pull-request activity says `update offered`, `writers` include the owner, and the search preview is cut the way `git-json.hoon:269-281` cuts it. `SearchMatch` names its offsets `byteColumn` and `previewByteOffset`, because urgit counts bytes.
- Not taken: requiring a `refs/` prefix on `RefName`, and a binary search in `Blame.source(ofLine:)`.

## Tradeoffs accepted

- We accept a second route type, in exchange for leaving `ShipPath` and every scry and watch path as strict as before.
- We accept rejecting `.` and `..` as segments, in exchange for a target that URL normalization cannot rewrite.
- We accept that `shipRequestURL` returns nil for a target it did not build, in exchange for no trap on Darwin.
- We accept dotted numbers on the wire, read from the Hoon and not yet observed against a ship, in exchange for sending what `slaw %ud` accepts.
- We accept hand-written fixtures over captured ones, in exchange for a citation per field and tests that run on Linux.
- We accept a trailing dot on clay commit paths from revision 1000 up, read from Eyre's parser and not yet observed against a ship, in exchange for reaching those revisions before the upstream fix lands. Some reverse proxies in front of a ship rewrite a path segment that ends in a dot. If one does, the ship answers with a 404 or with another revision, and the `wrongCommit` guard turns the second into an error, so the failure is loud rather than a silently wrong commit. Revisions below 1000 carry no dot and are not affected.

## Status

`swift test` on Linux covers `ShipRoute`, `shipRequestURL`, DELETE through `AeroSession` and `ModuleScope`, the route table per client method, every fixture, the field sweep, the activity stream through `ModuleScope` and the error mapping. No Mac build and no live ship run were part of this change. The dotted request form, the trailing dot on clay commit paths, the placeholder shapes and the leading-slash paths are read from the Hoon, not observed.

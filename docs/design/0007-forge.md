# Forge

## Problem

UrgitKit can read a ship's repositories, file listings and file bodies, and the shell can open a charge natively when the ship serves `aero.json`. Nothing in the app draws any of it. Opening urgit still lands on its web page, which is laid out for a desktop browser and reloads on every tap.

A native repository screen needs three things the app does not have.

- A tree. `/files` returns one flat list of every path in the repository with its newest commit. Showing a folder means grouping that list, and showing a folder's age means rolling the newest commit up from its descendants. Neither belongs in a view body, and both have to agree between Linux tests and the phone.
- A place to stand. Seer and the Workbench are one screen deep. A repository is three: the list of repositories, one repository's tree, and one file. The app toolbar owns the outer navigation stack and the back button, so a nested stack would fight it.
- A stage. A screen with a loading, loaded, empty, failed and refreshing state cannot be reviewed from a live ship, which has one state at a time and no way to fail on request.

## Usage

The module registers like every other native screen and reads the ship only through `UrgitClient` over the scope the shell hands it.

    func aeroRegistry() throws -> NativeRegistry {
        try NativeRegistry([try SeerModule(), try ObeliskModule(), try GraphVizModule(), try HeathcliffModule(), try ForgeModule()])
    }

    struct ForgeModule: NativeScreen {
        @MainActor func makeView(_ context: NativeContext) -> AnyView {
            AnyView(ForgeScreen(access: context.access, ship: context.ship, openWeb: context.openWeb).id(context.id))
        }
    }

A listing becomes a tree in UrgitKit, so the Linux tests own the grouping and the roll-up.

    let listing = try await urgit.files(name, at: .ref(head))
    let tree = FileTree(listing)
    if let app = DirectoryPath("Sources/App"), let sources = DirectoryPath("Sources") {
        tree.children(at: app)
        tree.directory(at: sources)?.lastCommit
    }

The DEBUG stage opens the screen on fixtures at any level.

    xcrun simctl launch booted ryjm.aero -ryjm.aero.ship "" -ryjm.aero.fleet "" -ryjm.aero.forge-stage file

Scenes are `repos`, `repo`, `file`, `binary`, `empty`, `failed`, `too-large` and `not-loaded`.

## Shape

### FileTree

`FileTree(_ listing: FileListing)` builds a trie from every path's parent segments in one pass and freezes it in a second. Every `FileEntry` appears exactly once as a `.file` leaf under its `path.parent`. Every prefix of every path exists exactly once as a `Directory`, even when no file sits directly in it. `fileCount` at the root equals the listing's count and every directory's `fileCount` equals the leaves under it.

Order at every level is directories first, then names compared byte by byte after folding ASCII upper case to lower, with the raw bytes as the tie-break. `Src` sorts before `src` and `B` before `b`. There is no `Locale` and no `String.compare`, so Linux and iOS agree.

`Directory.lastCommit` is the descendant commit with the greatest committer time, ties broken by author time and then by the lower oid. A commit with no time loses to any commit with a time, but a directory whose only commits are timeless still reports one of them. A directory whose descendants all have `lastCommit == nil` has `nil`. The root carries the same roll-up as `FileTree.lastCommit`, which is where a repository card gets its newest subject.

`directory(at: [])` is nil and `children(at: [])` is the root. A path that names a file, or that does not exist, is nil for both. Ten thousand paths at depth six build in well under 50 ms on the Linux job, asserted with `ContinuousClock`.

Subjects that clay and urgit write carry whole `@uv` hashes, such as `import from ~dister-littel-wolfur %fuel at 0vj.vgd0c.gnv8f.…`. `CommitSubject.shortened` in UrgitKit cuts each such hash to `0v`, its leading group and the first full group, then `…`, so the line reads `… %fuel at 0vj.vgd0c…`. It only touches a `0v` token standing on its own with at least three dot-separated base-32 groups, every group after the first exactly five characters; `0v2b` and ordinary words stay as they are. The repository card, branch rows, history rows, tree rows and the desk sheet's pending rows use it for the line and its VoiceOver label. The commit screen, blame and the file's last change show the whole subject.

### State

Every piece of screen state is a `Sendable`, `Equatable` value with no boolean standing in for a phase.

- `ForgeProblem` maps errors to six cases. `UrgitError.rejected` with 404 is `.gone`, any other rejection is `.rejected`, `.unexpectedStatus` is `.notUrgit`, `.malformed` and `.wrongCommit` are `.malformed`, `AeroError.unauthorized` is `.signedOut`, everything else is `.transport`. Every case offers Retry; `.notUrgit` and `.malformed` also offer Open on web, because those are the two where the ship is answering and the app is the problem.
- `Loadable<Value>` is `.loading`, `.loaded`, `.failed` or `.refreshing`. A refresh keeps the old value on screen, so pull to refresh never blanks a list.
- `RepoCard` is built from a `Repository` and starts `pending`. `/repositories` carries no commit subject, so the Repos screen fetches `/files` for each repository's head after the list lands, three at a time, and upgrades cards in place. A reply makes the card `landed`; a 404 rejection makes it `unavailable`, which leaves that card without a subject rather than failing the list; any other failure leaves it `pending`. A return to the list resumes only the `pending` cards, so a repository whose head does not resolve is asked once per list load, a card lost to a transport error is asked again on the next return, and pull to refresh rebuilds every card as `pending`.
- `ForgePath` holds the route stack and the directory the user is standing in. `push(.repo)` resets the directory, `enter` appends a segment, and `pop` removes a segment before it removes a route. `backTitle` names the place `pop` would land: `Forge`, the repository, or the parent folder. The file route keeps the folder it was opened from, so backing out of a file lands in that folder.
- `FileDisplay.text(lines:omitted:)` is split once on `0x0A` at load, with a trailing `0x0D` dropped per line and the final empty line dropped when the file ends in a newline, so the gutter and the rows share one count. A file over 20 000 lines keeps the first 20 000 and reports how many were cut. `.binary`, `.tooLarge` and `.notLoaded` each get a sentence and a byte count instead of a blank page. `/file` never produces the last two today; they are here because PR3 reuses this view for diff sides, and the stage shows both so the copy exists now.
- `Age.describe(_:from:)` is a pure function with `now` injected: `now`, `5 min`, `3 h`, `2 d`, `6 wk`, `14 mo`, `3 yr`. Output is ASCII with no locale, so screenshots are stable and tests can assert strings.

`ForgeLoader` wraps the client in four `@MainActor` functions. `repos` returns the next list state; `upgrade`, `tree` and `file` report through a callback and check cancellation before every report, so a cancelled load never reaches state. `ForgeReposFlow` holds the list's transitions over bindings to the list state and an attempt counter, so a test can drive them without a view. The list view runs `repos` and `upgrade` from one `.task` keyed by the counter: Retry and pull to refresh bump it, which cancels the previous upgrade before the next one starts, and pull to refresh returns as soon as the list lands rather than after every card. An upgrade also checks the counter before each write, because SwiftUI cancels the old task on its next update rather than at the bump, so a result that arrives in between is dropped instead of overwriting the fresh list. A refresh cancelled by leaving the list puts the old cards back as `.loaded`, and resume treats a `.refreshing` list the same way, so the next upgrade can land. The screen runs `tree` and `file` from one `.task` keyed by the route on top of the path and the same kind of counter, and writes a result only if that route, and the revision it was asked for, is still on top. A load that lands while the user is backing out of a screen is dropped.

### Screen

`ForgeScreen` renders one `ForgePath`. Level 0 is the list of repository cards over the ocean, with pull to refresh and a `Refresh` accessibility action. Level 1 is a shore sheet with the repository name, the branch, the current folder and the tree rows for that folder. Level 2 is a shore sheet with the file name, its folder and the numbered lines. Pushing and popping slide horizontally through `ChromeMotion.morph`, or cross-fade under Reduce Motion through `OceanSpring.fade`. Folders change in place with the same slide.

On every path change the screen sets `chrome.inner` to an `InnerBack` whose title is `backTitle` and whose action pops. The toolbar back button and the edge swipe both go through it. With no chrome, in previews and unit tests, the screen draws its own toolbar back and Open on web, as Seer does.

Every tree row carries the name, the newest commit subject and its age, for folders as well as files, computed from the one listing the ship already sent. Rows are keyed by kind and name, and `FileListing.decode` rejects a listing in which one path is both a file and a directory, so two rows never share an identity. Rows are 44 pt or taller and stack their text at accessibility sizes. The file view sets code in a monospaced face scaled from the body text style, and each row draws its own line number in that face over a hidden template of the widest number, so the gutter is exactly as wide as the largest number needs at every Dynamic Type size and never truncates. Lines do not wrap by default: the code scrolls sideways under a gutter (and, with blame on, a band column) pinned by a `visualEffect` offset, and the scroll view starts 16 pt in from the sheet edge so the island's edge swipe still begins outside it. A code options menu holds Wrap lines; pinch previews the new size as a scale effect and sets the code size, between 0.7x and 2x of the Dynamic Type size, when the fingers lift, so a pinch never lays rows out again mid-gesture; both persist in `AppStorage`. Blame at accessibility sizes always wraps, because its band headers sit between lines. `Syntax` in UrgitKit tokenizes one line at a time from the state the previous line left (block comments, multi-line strings, Hoon triple quotes, Markdown fences); the screen tokenizes the whole file once in a detached task after the body lands, stores the result on `FileState` as `ForgeHighlight`, and rows color only themselves when they appear, through an equatable view that ignores the font, so scrolling never waits on highlighting and a size change never colors a row again. Each kind has a light and a dark ink in `ForgeCodePalette`, tested at 7:1 or better on the shore, because thin glyphs such as `::` and `}` lose contrast to antialiasing. VoiceOver reads a row as its whole line without its indentation and its number, never as token fragments, and a line of only whitespace as Blank line. The code text and each blame-column caption carry their own identifiers, so the accessibility audit can measure their pixels. The header shows the file name in the serif face, the folder path in monospace and, when the listing named the file's last commit, a row with its subject, author and age that opens the commit. At accessibility sizes the header scrolls away with the code, so a long subject or path never leaves the code without room.

History, Pulls and Issues are not drawn. `ForgeTab` has one case and the strip renders only when a second case exists, so adding a tab is a compile-time to-do rather than a greyed segment on screen. The branch is a label, not a button, until the branch sheet lands with history.

### Stage and fake ship

`ForgeStageAccess` answers `/apps/urgit/api/...` routes with JSON literals from `ForgeFixtures` and feeds the real `UrgitClient`, so the stage exercises `Routes`, the decoders and the screens in one path. An unknown route answers 404 with `{"error":"not found"}` so a wrong route fails loudly in the simulator. The `failed` scene answers `/repositories` with Eyre's crash page; `empty` answers an empty list. Fixtures hold three repositories, two listings and two file bodies in the shapes the wire tests already pin.

`ForgeStage` builds its starting state through the client, so a scene that opens a repository decodes that repository from the same fixture the list shows. `FakeSeerShip(urgitRoutes: true)` serves `/apps/urgit/aero.json` and `/apps/urgit/api/repositories`, which lets one UI test prove registration, manifest resolution and the package link end to end.

## Tradeoffs accepted

- We accept one `/files` request per repository after the list lands, three at a time and cancelled on leave, in exchange for cards that say what changed last. A ship with many repositories will feel this; the fallback is to show the subject only on the Repo screen, and `RepoCard` already allows nil.
- We accept a 20 000 line cut and no byte budget on `/file`, in exchange for a view that stays alive on a large file today. PR3 revisits with a byte budget.
- We accept that the inner path is not the system navigation stack, so pushes slide inside the screen and the back button and edge swipe are the app toolbar's own, driven through `InnerBack` rather than by `UINavigationController`, in exchange for leaving the app toolbar untouched. Seer made the same trade.
- We accept one column on iPad and in landscape, in exchange for not teaching the app toolbar about split views before the branch sheet needs it.
- We accept that the shipping app opens urgit on the web until the ship serves `aero.json`, which is correct by the 0002 contract.
- We accept building a whole `FileTree` to find a card's newest commit, in exchange for one roll-up rule tested in one place.

## Follow-ups

- The branch pill is a label and can be shorter than 44 pt. When PR4 makes it a button for the branch sheet, give it `.frame(minHeight: 44)`.

## Status

`swift test` on Linux covers `FileTree` and the listing decoder's rejection of a path that is both a file and a directory. `xcodebuild test` covers module registration and destination, the state types, the loader against the stage access including cancellation before the reply for the card upgrade, the tree and the file, the list flow across a cancelled refresh and a stale attempt, path and age, the error mapping and every fixture through the real decoders. UI tests connect to the fake ship and open Forge natively, walk the stage from the list to a file and back, check row heights at the largest text size, and run the accessibility audit on each level. Screenshot captures are gated on `WB_SHOT_DIR` and write to that directory only.

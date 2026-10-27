# Forge history, commits, diffs and blame

## Problem

The Forge screen shows a repository's tree and one file at a time. It says who touched a folder last, but nothing about the commits themselves: no history, no commit message, no way to see what a commit changed, and no way to learn who wrote a line. Opening urgit on the web for any of that means leaving the native screen.

Four things stand in the way.

- The ship sends whole bodies, not diffs. `/commit/<id>` carries the old and new content of every changed file as base64 blobs and no patch. A diff has to be computed on the phone, in a place the Linux tests can reach, with a budget that keeps a tangled change from freezing the screen.
- One rule for splitting lines. The file view, the blame bands and the diff gutters count lines independently today; if any one of them splits differently, bands and gutters drift from the numbers the user sees.
- More screens than `ForgePath` can hold. A commit reached from history and a commit reached from a blame band are the same screen in two places, with a diff under each. A list of routes with one shared folder cannot keep per-screen state, and it cannot stop a stale load from writing into a screen the user has already left.
- History has an end the ship names. `/commits` says whether more pages exist, and it rejects offsets past 10 000. A screen that infers the end from a row count will spin forever on a capped history or stop early on a page that happened to be short.

## Usage

History is a second tab on the repository screen. Tapping a row opens the commit; tapping a changed file opens its diff. Blame is a toggle in the file header; tapping a band opens that commit, and Back returns to the file with blame still on.

Paths into the tree are branded. `DirectoryPath` applies the same segment rule as `FilePath` and adds the empty root.

    let folder = DirectoryPath("Sources/App")
    tree.children(at: folder ?? .root)
    FilePath("Sources/App/Main.swift")?.parent == folder

A diff is a pure function in UrgitKit over two strings.

    switch LineDiff.compare(old: before, new: after) {
    case let .identical(lineCount): ...
    case let .endingsOnly(lineCount): ...
    case let .changed(patch): patch.hunks, patch.added, patch.deleted
    case let .exceeded(reason): ...
    }

The screen stack only admits legal moves; each transition returns whether it happened.

    var stack = ForgeStack()
    stack.openRepo(repository, at: .ref(head))
    stack.openFile(path)
    stack.openCommit(id)
    stack.openDiff(changedPath)
    stack.pop()

The DEBUG stage opens any level on fixtures.

    xcrun simctl launch booted ryjm.aero -ryjm.aero.ship "" -ryjm.aero.fleet "" -ryjm.aero.forge-stage blame

New scenes are `history`, `history-clay`, `history-empty`, `history-failed`, `history-more-failed`, `history-capped`, `commit`, `commit-pending`, `commit-merge`, `commit-clay`, `commit-gone`, `diff`, `diff-added`, `diff-endings`, `diff-exceeded`, `diff-withheld`, `blame`, `blame-truncated`, `blame-mismatched` and `blame-failed`.

## Shape

### DirectoryPath

`DirectoryPath(segments:)` accepts what `FilePath` accepts per segment, through one shared `PathSegment.isValid`: not empty, not `.` or `..`, at most 255 bytes, no NUL, no `/`. Unlike `FilePath`, the empty list is valid and is `.root`. `DirectoryPath(_:)` takes a slashed string and drops a leading and a trailing slash, so `""`, `"/"`, `"a/b"` and `"/a/b/"` all parse and `"a/b/"` equals `"a/b"`. `root.name` and `root.parent` are nil; for every other path, `parent?.appending(name)` is the path again. `isAncestor(of:)` is true for the root and every proper prefix of a file's folders. Ordering is segment by segment with the byte comparison `FileTree` already uses, shorter first, so the tree keeps its sort.

`FilePath.parent` returns a `DirectoryPath`, and `FileTree.directory(at:)` and `children(at:)` take one. `directory(at: .root)` is nil and `children(at: .root)` is the root, unchanged. This closes the 0007 follow-up that let arbitrary strings into the lookup.

### TextLines

`TextLines(_ text: String)` splits on `0x0A`. A `0x0D` before the newline makes the ending `.crlf`; text after the last newline is a line with ending `.none`; `""` has no lines and `"\n"` has one empty `.lf` line. A lone trailing `\r` is text, so `"a\r"` is one line `"a\r"`. PR2's `FileDisplay.split` stripped that `\r`; the change is deliberate and pinned in `ForgeStateTests`. `FileDisplay` now builds from `TextLines`, and `LineDiff` splits with it, so the file gutter, the blame bands and the diff gutters count the same lines.

### LineDiff

`LineDiff.compare(old:new:context:limits:shouldStop:)` returns an `Outcome`.

- `.identical(lineCount:)` when the two strings are byte-equal, checked before anything else.
- `.exceeded(.lines)` or `.exceeded(.bytes)` when the larger side is over `Limits.maxLines` or `maxBytes`, checked before any splitting. `Limits.standard` is 20 000 lines, 2 MiB and 20 million steps.
- `.endingsOnly(lineCount:)` when every line's text matches and only LF against CRLF differs. Lines are interned to `Int32` ids by text plus whether the final newline is missing, so LF and CRLF compare equal and a lost final newline does not. `"a\n"` against `"a"` is therefore `.changed`, with one `.deleted` and one `.added` of the same text and `missingNewline` set on the side without the newline.
- `.changed(Patch)` otherwise.
- `.exceeded(.steps(n))` or `.exceeded(.stopped)` when the search runs out of budget.

The search is the linear-space Myers middle-snake recursion over the id arrays, after stripping the common prefix and suffix at every level so each recursion makes progress. Memory is two `V` arrays plus two boolean arrays, O(N+M); there is no per-D copy. One global counter spends a step on every `V` probe and every snake comparison across the whole recursion, and the search halts with `.steps(n)` the moment it reaches `maxSteps`, so `n` is never above the budget. Every 4 096 steps it polls `shouldStop`; the loader passes `{ Task.isCancelled }`, so popping the screen stops the work at the next poll rather than at the end.

`Patch` holds `hunks`, `oldLineCount`, `newLineCount` and `endingsChanged`; `added` and `deleted` are computed from the hunks so they cannot disagree with them. Each `Hunk` carries up to `context` lines on either side of a change block; blocks whose context would touch or overlap merge into one hunk, so the gap between two separate hunks is always more than twice `context`. A negative `context` is treated as zero. `oldRange` and `newRange` are half-open over 1-based line numbers, so an empty side is `n..<n`, and `header` prints the `@@ -a,b +c,d @@` form with `-0,0` for an empty old side. `endingsChanged` is true when any matched pair of lines differs in ending, in which case the patch is computed on texts and the screen says so once instead of painting every line.

Inside one change block the i-th `.deleted` pairs with the i-th `.added` for a highlight: the UTF-8 byte span left after the longest common prefix and suffix, widened outward to Unicode scalar boundaries. The range is nil when the pair shares nothing or the texts are identical, and empty when one side is a pure insertion. The tests check the edit script against brute force on random pairs up to 12 lines, replay 500 random pairs through context plus deleted and context plus added lines, and pin the step count on a 20 000-line file against its reverse. Timing bounds are asserted only in release builds, because checked arithmetic under `swift test` makes them meaningless.

### CommitPage.Next

`CommitPage.next` is `.cursor(CommitCursor)` when `hasMore` is true and the next offset is within the ship's 10 000 limit, `.end` when `hasMore` is false, and `.capped` when more exists beyond the limit. A screen never infers the end from a count comparison.

### State

Every level of the screen is one `ForgeLevel` carrying its own state: `.repo(RepoState)`, `.file(FileState)`, `.commit(CommitState)` or `.diff(DiffState)`. `ForgeStack` is the list of levels, built only through transitions that check their predecessor. `openRepo` needs an empty stack; `openFile` needs `.repo` on top; `openCommit` needs `.repo` or `.file`; `openDiff` needs a `.commit` whose detail holds a row at that path. Each returns false and changes nothing otherwise, so the only reachable stacks are repo, repo→file, repo→commit, repo→commit→diff, repo→file→commit and repo→file→commit→diff. `enter` moves the repo level's folder. `pop` on a repo level showing the Code tab inside a folder moves to the parent folder; on the History tab, or at the root, it removes the level. `backTitle` names where `pop` lands.

Every loader result goes through `update(route:_:)`, which finds the level whose route equals the argument and applies the change, or returns false and writes nothing. A load that lands after the user popped and opened a different commit is dropped, because no level has its route any more. `CommitCursor` names the repository, so a page that arrives after pop and re-open of another repository is dropped the same way. `FileState`, `CommitState` and `DiffState` carry their repository name so that each level's route is computable from the level alone.

`RepoState` gains `tab` and `history`. `HistoryState` is `.idle` until the tab is first selected, then `.loading`, `.empty`, `.failed` or `.loaded(rows:total:more:)`. `More` maps `CommitPage.Next` one to one: `.available(cursor)`, `.end` or `.capped(beyond:)`, with `.loading(cursor)` and `.failed(cursor, problem)` for a page in flight or lost. Appending a page drops rows whose id is already present, because history can shift between pages and duplicate ids in a `ForEach` are undefined. A result is applied only while `More` is `.loading` for an equal cursor. A failed page keeps every row above it and offers Retry in place.

`CommitRow` is a `CommitSummary` reduced to what a row shows: subject, author, `when` as the committer time else the author time else nil, `label` as the short oid or `r<N>` for clay, `isMerge`, and the clay `mapped` link. `CommitDisplay` adds the message body with its first paragraph removed when that paragraph equals the subject, after normalising CRLF, the parents, the file rows and `missing`, the count of changes the ship withheld.

`FileChangeRow` classifies each change as added, modified or deleted and sets `diff` without any diff work: `.notLoaded` if either side was not sent, `.tooLarge` of the larger count if either side was withheld, `.binary` with both byte counts if either side is binary, else `.pending`. `DiffDisplay` later becomes `.patch`, `.identical`, `.endingsOnly` or `.exceeded`, the last carrying both line counts so the screen never re-splits two bodies to describe a failure.

`FileState` gains `blame`: `.off`, `.loading`, `.loaded(BlameDisplay)` or `.failed`. Blame can be turned on only while the body is loaded text. `BlameDisplay` builds one `Band` per run with the run's commit, clipped to the lines on screen, and ranks each source commit newest first, nil time last, ties by source index. `isComplete` is the decoder's flag. `shown` is `.all`, `.clippedAtCap(blamed:)` when the file was cut at 20 000 lines and the blame covers the rest, or `.mismatched(blamed:shown:)` when the ship's line count disagrees with the body in either direction. The two facts are independent, so a truncated and mismatched blame draws both sentences in one notice.

### Loading

`ForgeLoader` gains `history`, `more`, `commit`, `diffs` and `blame`. Each checks cancellation before it reports, as the PR2 loaders do. `diffs` is `nonisolated async`, so it runs off the main actor in Swift 6 language mode; it walks the rows in order, skips any that are not `.pending`, checks `Task.isCancelled` between files, passes it as `shouldStop`, and hops to the main actor once per file to publish that file's `DiffDisplay`. `commit` only fetches and publishes the display with its rows `.pending`; the screen then runs the diffs through an injected `ForgeDiffWork`, so a test can hold every diff and the `commit-pending` scene can show the redacted counts indefinitely.

The repository screen's task is keyed on the top route and the retry counter only, and loads the tree. History runs from its own task inside the history view, keyed on route, attempt, history phase and the loading cursor, so a page turn never cancels the tree. Paging is triggered from the loading row's geometry in the scroll view's named coordinate space: when the row's top comes within the viewport, `.available` becomes `.loading`, the key changes and the task fetches the page. The trigger is geometry rather than `onAppear` because the rows render in a plain `VStack`, where `onAppear` fires at once. Blame runs the same way inside the file view, keyed on route, lens phase and attempt, beside the screen task that loads the body.

The commit screen's task fetches the detail, then resumes diffs for every pending row. Pushing a diff changes the screen task's key, which cancels the remaining diffs; the diff screen's own task resumes them with the open file first, so a diff opened on a pending row fills in as soon as that file is compared. Popping back to the commit restarts the same way, so the counts always arrive. The diff level has no state of its own beyond its route; the view reads its row from the commit level beneath.

### Screens

History rows show the subject, then one footnote line of author, age, label and the word "merge" on a merge; at accessibility sizes the facts stack. Rows render in a `VStack` up to 1 000 rows and lazily beyond, mirroring the file view; PR2 found that every "Dynamic Type partially unsupported" audit issue came from lazy stacks. The footer is a redacted row while loading, the exact or at-least total at the end, a problem card with Retry after a failed page, and on a capped history the shown-of-total line, "The ship pages 10 000 commits; open on web for the rest." and Open on web.

The commit screen is the subject as a serif title, the body with its paragraphs kept, the facts as footnotes with the parents and, for a mapped clay commit, "Mapped to <oid>", then one row per changed file: path in monospace, the kind word, and `+n −m` right-aligned in monospaced digits. A pending row draws a scaled placeholder shape, not redacted text, so the audit does not see clipped text; a row the ship withheld shows its word. Below the rows, "N more changed files are not listed." and Open on web when the ship cut the list.

The diff screen is the file name, its folder, the kind and the counts, then an optional "Line endings also changed" footnote, then hunk headers as a quiet rule and the rows. Each row has an old and a new gutter and a sign column, `+`, `−` or blank, so colour is never the only cue. Added and deleted rows carry `Color.green` or `Color.red` at 0.14 behind the row and 0.3 behind each changed span, applied with an `AttributedString`. A line without a final newline is followed by the footnote "No newline at end of file", and VoiceOver hears it on the row. Over 1 000 lines the rows go lazy. Identical, endings-only, binary, withheld, not-sent and budget-exceeded diffs each get a title, a sentence with the counts the screen knows, and Open on web where the web can show more.

Blame at regular sizes is a column to the left of the gutter, one cell per run, with the subject and "author · age" for runs of two lines or more and the label alone for shorter runs. A rule on the cell's left is `Color.tide` at an opacity set by the commit's rank, newest strongest. The lines are chunked in segments of 100 so a run's cell and its button span the right rows; the button sits in an overlay and is sorted first in its segment, so VoiceOver hears the band before the lines it describes. At accessibility sizes there is no column: each band is a full-width header row above its run with the same rule on its left, so the code keeps the whole line. A failed blame draws a problem card with Retry under the header while the lines stay; an incomplete or mismatched blame draws a notice above the first band.

Forge v2 extends both screens. `WordDiff` in UrgitKit pairs the deleted and added lines of each change block by token similarity (a monotone alignment for blocks up to 400 pairs, in order beyond) and marks the changed tokens of each pair in UTF-16 offsets. Tokens are runs of word characters, runs of whitespace, runs of ASCII operator characters such as `->` or `?.`, and single brackets, quotes, commas, semicolons and other symbols, so a grapheme is never split; changed tokens separated only by whitespace join into one span with the whitespace at its ends trimmed, and changed whitespace on its own (indentation, doubled or trailing spaces) is a span of its own. A line over 1 000 UTF-16 units, a pair whose search runs past 50 000 steps, a patch past 2 million steps in total, or a pair with no word in common falls back to the whole line, which draws no extra emphasis. The marks and the per-hunk syntax tokens are computed off the main actor when the diff screen appears. Row and span backgrounds are solid colours in `ForgeDiffPalette`: the shore blended 14% toward the row tint, and that blended a further 20% for a changed span, with deeper red and green in dark mode; a test keeps every syntax ink at 4.5:1 or more on both. A marked span also gets an underline, so it does not rely on colour.

When the opened file has a patch, the diff screen shows every compared file of the commit in commit order and scrolls to the opened one; files above it that were not compared on arrival stay out so the content never jumps. Each file's header (name, folder, kind and counts) stays pinned while its lines scroll, through a `visualEffect` offset in the plain `VStack` and pinned section headers once the rows go lazy; at accessibility sizes the headers scroll away. Identifiers of the opened file are unchanged; other files insert `f<position>` after the prefix, as in `forge-diff-line-f2-1-4`. A bar above the rows reads "Hunk 2 of 5" and carries Previous and Next hunk buttons that scroll the hunk header to just under the pinned header and move VoiceOver focus to it; the position follows the last hunk header that reached the top. Space after the last file lets the final hunk header reach the top, so Next and the position work through the last hunk. At regular width the rows split into old and new columns, deleted and added lines paired in order, each line still one element with its own identifier.

Blame can collapse to a strip from the code options menu ("Collapse blame", stored in `ryjm.aero.forge.blame-collapsed`). The strip is a 4 pt bar in `Color.tide` at the same rank opacity, in a 12 pt column, so the code gets its width back; it keeps the band's identifier, label and value but is not a button. Collapsed blame uses the strip at accessibility sizes too, instead of header rows.

Every row is one VoiceOver element. A commit row reads subject, author, age, label, merge and its refs; a change row reads path, kind and counts in words; a diff row reads added or deleted, the text, and the missing-newline sentence, with the line numbers as its value; a band reads the commit and its lines as the value. The tab strip, the Blame toggle and every footer carry identifiers the tests use.

### Graph

`CommitGraph` in UrgitKit lays out a page of commits, newest first, into lanes. A commit takes the lane its child reserved for it, or the first free lane; its first parent continues in that lane, and each further parent either joins the lane already waiting for it (a merge-in curve) or opens the next free lane to the right (a branch-out curve). Each row records its lane, whether a line enters it from above, the lines passing through it, the lines leaving it, and the frontier of commits still awaited, so a parent outside the loaded page keeps its lane open past the last row. Lanes beyond six collapse into one dashed overflow lane, and the row counts how many it hides. Layout depends only on the rows above, and a graph resumed from the last row's frontier lays out the next page exactly as one graph over both, so `HistoryState` appends a page in time proportional to the page and earlier rows never move.

The history view draws each row's cell in a leading gutter with a `Canvas` behind the row: lane 0 in `Color.tide`, other lanes in muted tide, a hollow ring for a merge or the HEAD commit and a filled dot otherwise. Lanes are opaque tide tones blended over the shore, each at least 3:1 against it in light and dark. The gutter is a fixed four lanes wide, three lanes and a dashed overflow lane that stands for every lane beyond them, so a later page with more lanes never shifts the rows above it. The layout keeps its open lanes in a frontier stored once beside the rows, not in every row, so thousands of unresolved parents cost linear time. Day headers ("Today", "Yesterday", the weekday within the week, then the date, with the year outside the current year) come from the injected `now` and the environment calendar, and draw the lanes that cross them. Rows carry the refs that point at them as chips (HEAD outlined, branches filled, tags with a tag glyph), a deterministic 5×5 author tile hidden from VoiceOver because the author name follows it, and a context menu and VoiceOver action to copy the full SHA, or the revision for clay.

### Stage

`ForgeStageAccess` serves the new routes from `ForgeFixtures` through the real `UrgitClient`. The history fixture is built by a helper that gives every commit a unique 7-character label, since row ids depend on them, with a merge in row 3 whose second parent is the `feat/x` tip two rows below, a side branch that rejoins main at row 8, and the `main`, `docs`, `feat/x`, `v1.0.0` and `v0.9.0` refs on visible rows; the stage calendar is fixed to en_US in Pacific time so day headers are stable; the `history-more-failed` scene answers every request two seconds late so the retry gap is observable. `commit` serves seven changes with five items: a modified Swift file with six paired lines and its final newline lost, an added file, a deleted file, a withheld file and a binary file. `ForgeStage.initialState` presets each scene's stack through the transitions, so a scene that opens a diff decodes the same commit the commit scene shows. `ForgeFixturesTests` decodes every served body through the client, so a fixture that drifts from a decoder fails on `xcodebuild test`.

## Tradeoffs accepted

- We accept computing diffs on the phone from whole bodies, in exchange for a diff that tests on Linux and needs no ship change. The step budget, the line and byte limits and the cancellation poll bound the cost; a change that exceeds them shows its counts and Open on web rather than finishing late.
- We accept diffing lazily, one file at a time under the screen's task, in exchange for a commit screen that lists its files at once. The counts trickle in on a large commit; the open file goes first.
- We accept rows in a plain `VStack` up to 1 000 commits, in exchange for Dynamic Type that the audit accepts. Beyond that the list goes lazy and the audit is not run on it.
- We accept a geometry-driven paging trigger over `onAppear`, which fires at once in a plain stack, and over the scroll-target APIs, which need iOS 18.
- We accept a stack whose levels each carry their repository name, in exchange for routes computable from a level alone and late results that can be matched without consulting the stack.
- We accept blame requested at the file's revision and bands clipped to the shown lines, with a notice when the ship's count disagrees, in exchange for never drawing a band past the code it belongs to.
- We accept that the meaning of urgit's `truncated` blame flag is read from the decoder and not yet observed; the notice is honest about the uncertainty rather than specific.

## Follow-ups

- File history, the `/file-history` route, its level, scene and tests, is deferred to PR4. The file header gains only the Blame toggle here.
- The gate on 06a1e02 traced the three diff code lines the audit flagged over the green row tint, and seven history-row flags, to elements that were off screen when the audit started, pixel-checked at 14 to 19:1, and the audit now judges visibility from a snapshot taken before it runs. An element counts as shown only when its snapshot frame lies fully inside the pane before the audit starts: a row clipped at the pane edge, such as a commit subject under the header or a blame line at the bottom on 725fcb4, draws part of its text while the audit measures the whole frame. A shown element is never exempted by its frame after the audit, so a real contrast failure on a visible row fails the gate.
- The audit scrolls lists while it measures, so only elements missing from the pre-audit snapshot, such as the accessibility-hidden `·` separators, may be exempted by their post-audit frame lying outside the pane. The separators have their own reason, pixel-checked at 11.85:1 light against the same `primary.opacity(0.8)` as the captions beside them. The cost of the shown rule is that one-off elements at the pane edge, `forge-diff-no-newline` and `forge-blame-band-51`, go unchecked in the scenes where they sit at the edge; the pre-audit screenshots are pixel-checked instead, 14 to 19:1 for visible subject and diff text.
- The gate on 006ac92 left about twenty contrast flags on elements the pre-audit snapshot showed fully inside the pane: capped history subject rows, id-less blame captions, id-less code lines and the diff sign glyphs, all pixel-checked at 19:1. The audit scrolls the pane itself while it measures, so its verdict on a scrolled pane does not describe the pixels that were on screen. The test now takes the snapshot, then the screenshot, and exempts a shown element only after measuring it there: every frame the snapshot recorded under the element's key, its identifier or, for id-less elements, its label, is scaled to pixels, shrunk by one pixel on each side so a hairline divider or a neighbouring glyph at the rounded edge cannot carry the crop, and cropped from the screenshot; the most common colour is taken as the background, and the WCAG ratio between that background and the twelfth furthest pixel by count must reach 4.5:1, so a stray pixel cannot pass a muted label and a crop with fewer than twelve foreground pixels is never exempted. The screenshot's scale is taken from the app width and must agree with its height, so a landscape run measures nothing. The reason records the lowest ratio and the frame count. Rows render eagerly, so a `}` line or a blame caption that was off screen before the audit is still in the snapshot; the exemption therefore applies only when every instance under the key was shown and measured, counted against the snapshot, and a key with any unmeasured instance falls through to the other rules. A label-keyed element has to pass at every frame carrying that label, so one `}` line over a tint that fails keeps the flag.
- Paging relies on the loading row's geometry callback firing once on appear; `WorkbenchPanel` relies on the same behaviour. `Dock` and `WorkbenchPager` still use `coordinateSpace(name:)`, which may warn as deprecated on newer SDKs; the history list uses `coordinateSpace(_:)`.
- Rows stay eager up to 1 000 because a `LazyVStack` trips the audit's "Dynamic Type partially unsupported" issue, so the switch to a lazy stack past 1 000 rows changes the list's identity and can reset the scroll position on that page turn.
- Which refs answer `historyKind: clay` is read from the decoder, not observed; the `history-clay` scene keeps the row code honest either way.

## Status

`swift test` on Linux covers `DirectoryPath` and the branded `FileTree` lookups, `TextLines`, `LineDiff` including the brute-force oracle, the replay, the step budget, the stop hook and release-only timing, and `CommitPage.Next`. `xcodebuild test` covers every stack transition and refusal, both four-deep journeys and their back titles, one-step back from the History tab, late updates for an absent route, history paging to the end with duplicate ids dropped and a cursor mismatch ignored, the commit loader with pending rows and diffs run separately, cancellation between files, blame bands, ranks and the three `shown` cases, and every new fixture through the real decoders. UI tests page history to the end and back, retry a failed page across an observable gap, walk from a commit to its diff and back, walk from a blame band to its commit and back with blame kept, check history rows and blame bands at the largest text size, and run the accessibility audit on every scene, bounded by the clipped scroll content where the scene scrolls, with the four PR2 exemptions unchanged. Screenshot captures of every new scene, in both appearances plus history at the largest text size, are gated on `WB_SHOT_DIR` and write to that directory only.

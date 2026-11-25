# 0009: Groups as a native module

Status: accepted Nov 24, 2026. Visual direction: Lantern Rooms (native lists, unread as warm light, author runs on lit surfaces) with Harbour Commons' channel sectioning (Entrance, Commons, Quiet Rooms). Built as a stack of read-only PRs first.

Goal (Jake, Nov 24, relayed word for word): "the urbit groups app is unusable on duo. use ambitious mode and fix it! make it look aesthetic and beautiful. as if christopher alexander himself built it. deploy it on aero as a native swift app."

## 1. What the ships run (read-only scries, Nov 24)

| ship | %groups docket | groups | notes |
|---|---|---|---|
| ~dister-littel-wolfur | 12.5.0 (glob) | none (`/v3/groups` → `{}`) | no DMs; heads empty |
| ~master-littel-wolfur | 11.4.0 (glob) | 1, `~master-littel-wolfur/v2h4ggls`, one chat channel "General" with one post | `/v3/groups` scry fails; `/v2/groups` works; `/v4` and `/v5` posts both work |

Captured responses live in `App/AeroTests/Fixtures/Groups/`.

Consequence: the client must be version-aware from day one. tlon-apps already models this: every request carries a `since` desk version and some carry a guard (`packages/api/src/client/requests/*.ts`). Its floor is 12.2.0, so ~master (11.4.0) is below the floor of the current Tlon client too.

## 2. The protocol surface we need (from tlon-apps, read at abdc264, Nov 24)

All JSON over Eyre: scry `GET /~/scry/<agent><path>.json`, subscribe and poke over the existing `/~/channel` (AeroKit `ShipAccess`). Read in order of the PR stack.

| need | kind | agent | path / mark | since | source |
|---|---|---|---|---|---|
| groups list | scry | %groups | `/v3/groups` (`/v2/groups` below 12.2) | 12.2.0 | requests/groups.ts:4 |
| one group (ui shape, member count) | scry | %groups | `/v3/ui/groups/{flag}` | 12.2.0 | requests/groups.ts:10 |
| bootstrap everything | scry | %groups-ui | `/v10/init`, `/v11/init` (buckets) | 12.2.0 / 12.3.0 | requests/groups-ui.ts:11,17 |
| latest post per channel | scry | %groups-ui | `/v4/heads` | 12.2.0 | requests/groups-ui.ts:37 |
| group updates | subscribe | %groups | `/v3/groups` | 12.2.0 | requests/groups.ts:60 |
| posts page | scry | %channels | `/v5/{nest}/posts/newest/{count}/{mode}`, `older`, `newer`, `around` | 12.2.0 | requests/channels.ts:11-29 |
| one post with replies | scry | %channels | `/v5/{nest}/posts/post/{id}` | 12.2.0 | requests/channels.ts:41 |
| channel updates | subscribe | %channels | `/v4` | 12.2.0 | requests/channels.ts:65 |
| post, reply, react | poke | %channels | `channel-action-2` | 12.2.0 | requests/channels.ts:96 |
| DM list | scry | %chat | `/dm` | n/a | chatApi.ts:284 |
| DM page | scry | %chat | `/v4/dm/{ship}/writs/newest/{count}/{mode}` | 12.2.0 | requests/chat.ts:11 |
| DM updates | subscribe | %chat | `/v4` | 12.2.0 | requests/chat.ts:112 |
| send DM | poke | %chat | `chat-dm-action-2` | 12.2.0 | requests/chat.ts:119 |
| unreads | scry | %activity | `/v6/activity` (`/v4` fallback) | 12.2.0 | requests/activity.ts:7,13 |
| unread updates | subscribe | %activity | `/v6` | 12.2.0 | requests/activity.ts:91 |
| mark read | poke | %activity | `activity-action-2` | 12.2.0 | requests/activity.ts:109 |
| contacts (nicknames, avatars) | scry | %contacts | `/v1/book` | 12.2.0 | requests/contacts.ts:4 |

Wire shapes: group `GroupV11` (meta, seats, roles, channels, active-channels, sections, section-order; `packages/api/src/urbit/groups.ts:521`), post `{seal, essay}` with `essay.content: Story = [Verse]`, verse is `{inline:[Inline]}` or `{block: Block}` (`packages/api/src/urbit/channel.ts:57-140`), paged posts `{posts, newer, older, total, newest}` (`channel.ts:139`), activity summary `{recency, count, notify-count, notify, unread}` (`activity.ts:300`). Post ids are `@da` as dotted decimals (`170.141.184.508...`, seen live on ~master).

## 3. How the native module is selected

Tlon's %groups ships as a glob. Docket serves `/apps/groups/` from the glob, so `/apps/groups/aero.json` 404s and nobody can add a file there without forking Tlon's glob. Today `NativeRegistry.resolve(charge:manifest:)` needs that manifest.

Option 1, a built-in binding in the registry (pick). `NativeRegistry` gains a small table of bindings that the binary itself vouches for: desk `%groups`, publisher-independent, minimum docket version 12.2.0 (the protocol floor in section 2), module `groups`. `resolve` returns the module when either the ship serves a valid aero.json or a built-in binding matches the charge's desk and version. A ship running an older %groups (~master's 11.4.0) falls back to the web app, which is what it gets today. The "Open on web" button stays on every native screen, so the web app is always one tap away.

- For: works on every ship today with no ship or Tlon change; one table, one test per row; the version gate is the same idea Tlon's own client uses; deleting the binding later is one line.
- Against: the binary claims a desk it does not own. If Tlon changes the protocol above our floor, the native module may break until we ship; mitigated by the version gate (also an upper bound once we see a breaking bump) and the web fallback.

Option 2, a ship-side manifest from a companion desk. Install a tiny `%aero` desk on the ship that binds `/apps/aero/manifests/groups.json`, and teach the registry to look there for glob desks.

- For: the ship stays the source of truth; no desk name is hard-coded in the binary.
- Against: every user installs a desk before Groups works natively; a Gall agent bind for a static file; a second network round trip on open; and it is still the binary that holds the Swift code (App Store rule 2.5.2), so the ship file can only ever say "yes, use what you already have".

Pick: Option 1. It is the smallest change that makes Groups native on every ship that can run it, and it fails safe to web. Option 2 can come later as an additional source of the same `NativeManifest` without changing the contract.

Shape of the change (PR 1): `NativeRegistry(_ modules:, builtIns: [BuiltInBinding])`, `struct BuiltInBinding { desk: Term; module: ModuleID; minDocket: DocketVersion }`, and `resolve` checks the manifest first, then the built-ins. Tests: a %groups charge at 12.5.0 with no manifest resolves to the Groups module; at 11.4.0 it does not; a served aero.json still wins.

## 4. Data shape (Swift types first)

Branded ids, parsed once at the JSON boundary, trusted inside:

- `Ship` (exists in AeroKit, validates @p phonemes).
- `GroupFlag { host: Ship; name: Term }`, wire `~host/name`.
- `ChannelNest { kind: ChannelKind; host: Ship; name: Term }`, `ChannelKind = chat | diary | heap`, wire `kind/~host/name`. Unknown kinds (notes, buckets) are dropped at the boundary with a count, not crashed on.
- `PostID { digits }` from `@ud`/`@da` with or without dots, `Comparable` numerically.
- `GroupSummary { flag, meta, memberCount, sections: [GroupSection], channels: [ChannelNest: GroupChannel], unread, lastActivity }`.
- `Post { id, author: Ship, sent: Date, content: [Verse], reactions, replies: ReplySummary, title? }`, `Verse = inline([Inline]) | image | code | quote`, `Inline = text | bold | italic | code | mention(Ship) | link | lineBreak`. Unknown verse and inline tags become `.unsupported(kind)` and render as "can't show this yet", so a new Tlon block never blanks a thread.
- `DMSummary { ship, nickname?, preview, unread, lastActivity }`.
- `Unread { count, notify }`.

They live in `App/Aero/Groups/` with `GroupsClient` (async, `ShipAccess`-backed) and the JSON parsers, tested against captured ship responses. They move to a package target only if a second app needs them.

State: one `GroupsSelection { group: GroupFlag?; channel: ChannelNest?; thread: PostID? }` owned by `GroupsScreen` above both layouts. Native screens already render inside the shell's `NavigationStack`, and SwiftUI does not support a second stack or a split view nested in it, so Groups lays out its own columns: folded (compact, or narrower than 600pt) it shows one column and swaps pages in place, with the shell's back button returning to the list; open it shows the rail and the columns side by side in an `HStack`. Folding or unfolding only changes how many columns show, so the selection survives either way. A real `NavigationSplitView` would need the shell to host native screens outside its stack, which is a separate change.

Read-only first. Posting is PR 4 and pokes only test moons and a test channel.

## 5. Duo layout rules (from #64 and the HIG note)

- The shell's system `NavigationStack` and `.toolbar` only. Folded, iOS moves the toolbar into the vertical column under the status on the right edge, so icon-only items, at most three per screen, and no custom top bars.
- Folded outer display 466x678pt: one column, push navigation.
- Open inner display 669x951pt: two columns plus a group rail. Measured in the stage-1 prototypes: at 669pt a three-column `NavigationSplitView` hides its first column behind the sidebar button. So the open Duo shows a 72pt rail of group glyphs, then the group's column (300 to 380pt: header and channel bands, or the home list when the rail's Home item is selected), then the detail column (the channel page, later the thread, at least 260pt). The rail lights the selected group.
- Three-column rule (`GroupsLayout`): split only when the width fits rail 72 + group 300 + detail 260 + two dividers (634pt) and the size class is not compact; otherwise stack. 669pt and 744pt split; 600pt and the folded 466pt stack. `GroupsPages.visible(selection:layout:)` maps one selection to the visible pages, so folding shows the deepest page (channel, else group, else home) and unfolding shows rail, group, and channel together.
- Channel bands (`ChannelRooms.arrange`, patterns 110, 112, 127, 129): a channel restricted to some roles, silent for more than 30 days, or headless while its siblings have heads is a Quiet Room. Otherwise, with two or more sections holding channels, the first such section is the Entrance; with one section, its notebooks are the Entrance when other kinds exist. The rest is the Commons, which keeps section order and shows section sub-headers when the group has more than one. Empty bands are omitted; a lone band is untitled.
- No word breaks mid-word in narrow columns: titles wrap at word boundaries or truncate; columns keep a minimum width.
- At most three toolbar items per screen when folded.
- Composer in `safeAreaInset(edge: .bottom)` so the keyboard never covers it.
- Thread (PR 3, read-only: scries only, no pokes or subscriptions). `GroupsThreads`, owned by `GroupsScreen` next to the selection, caches each channel's posts and each reply thread; pages ask it for what they show on appear, and a cached page never scries again, so folding and unfolding keep the same posts. Chat opens at the newest post (50 per page, older pages by the dotted `@ud` cursor as the top comes into view, scroll position kept). Consecutive posts by one author within 5 minutes share one author line on a lit surface; a day divider starts each day (Today, Yesterday, weekday within a week, else the date). Notebooks are cards, newest first; galleries are a two-column grid open and one column folded or at accessibility sizes. Unknown inline or block kinds render a quiet "Can't show this yet" chip and never fail the page.
- Replies: `GroupsSelection.thread` is the open reply thread. Folded, the reply view replaces the thread and the shell's back returns to it; open, it replaces the detail column with a back button inside the column, so there is never a fourth column. A note opens as an essay (cover, title, author and date, body) with its comments below and the comment composer; chat threads keep the reply composer. Galleries keep the read-only bar ("Read-only for now", "Open in Groups web").
- Writes (PR 4, chat channels and chat replies only). Every write is one JSON poke through `ShipAccess.poke` (eyre, our ship); `GroupsWrites` builds them and `GroupsClient` sends them; after a post or reply is acked its page is rescried. Post and reply: `%channels` `channel-action-2`, `add` with a `Story` made from the composer text (one inline verse, lines joined by `{"break": null}`, trailing whitespace trimmed; empty or whitespace-only text is never sent), our ship as author and `sent` in ms. React: `add-react`/`del-react` with the emoji character itself, never a shortcode; on a reply the action is wrapped in `reply` under the parent id. Ids in actions are dotted `@ud`. A sent message shows at once as pending ("Sending…", dimmed) and is replaced when a refreshed page has a post with our ship and the same `sent`; a failed one stays with "Couldn't send", Retry and Delete draft, so the text is never lost. Reactions toggle optimistically, roll back on failure, and are not rescried.
- Mark read: opening any channel with unread > 0 pokes `%activity` once per visit with `read` / `all` (`deep: false`) for that channel and zeroes its unread locally (home, rail and bands). Before the poke the channel summary's `unread.id` (the oldest unread top-level post) is remembered, so notes at or after it show "New" for that visit. A notebook also scries `/v6/activity/threads/<group>/<nest>`; a note with unread comments shows "N new comments". Opening a note or chat thread pokes a `thread` read (`key.id` is `~author/<dotted id>`, `key.time` the dotted id) when its count is above zero or unknown, once per visit, then clears the mark and lowers channel and group totals by that count; totals follow the server on the next activity load. A failed read changes nothing on screen. The mark depends on the ship's %groups: newer ships take `activity-action-2`, 11.4 only `activity-action-1`. The client tries 2, then 1, and remembers the working mark for the session.
- Notebook posting: "New note" (`square.and.pencil`) sits in the toolbar when standalone and in the shell menu when hosted, so a folded screen keeps three icons. The editor is a sheet with its own stack: icon-only Cancel and Post, a Write / Preview segmented picker, a title field, an "Add cover" row that expands to a link field with a 16:9 thumbnail, and a body in light markdown with a formatting strip above the keyboard (iOS 18 wraps the selection, iOS 17 appends). `GroupsNoteMarkdown.story` turns the body into a `Story`; Preview renders that same story through the reader's views, so what is previewed is what is sent. The post is `channel-action-2` `add` with `kind: "/diary"` and `meta {title, description: "", image: <cover or "">, cover: ""}`. A draft needs a title, a body and an empty or http(s) cover, and the reason shows under the toolbar. Posting locks the fields; failure keeps the draft and offers Retry; success dismisses, refreshes the notebook and announces "Note posted". Drafts live per notebook for the screen's life; Cancel on a non-empty draft asks Discard or Keep Editing, and a swipe down keeps it.
- Composer: in `safeAreaInset(edge: .bottom)` on a `.bar` background, so it stays above the keyboard and the folded toolbar column; a vertical text field (1 to 5 lines, Return inserts a newline) and an icon-only send button clamped at xxxLarge type. Context menus on posts and replies react with 👍 ❤️ 😂 🔥 👀 🙏; our own reaction pills are lit.

## 6. Proposed PR stack (after Jake picks a direction)

Each PR: tests committed before the feature, a gate on a Mac (build, unit, UI, shots on the Duo folded and open plus iPhone 17 Pro, light, dark, ax5), shots in the PR body, no merge without Jake's yes.

1. Shell and groups list, read-only. Types, parsers tested on captured fixtures, `GroupsClient`, the built-in %groups binding in `NativeRegistry` with the 12.2.0 floor, `GroupsSelection`, the stack/split container, and the home screen (groups by recency plus DMs, unreads from `%activity /v6/activity`), with a fixture stage for shots.
2. Channels. Group screen in the picked direction: sections in `section-order`, channel kinds, reader-restricted marker, member count, `%groups-ui /v4/heads` previews, `%groups /v3/groups` subscription for live changes.
3. Chat thread, read-only. Posts paging (`newest`, `older` with the cursor), verse and inline rendering with `.unsupported` fallback, author runs, day dividers, reactions, reply summaries, reply thread view, `%channels /v4` subscription for live posts. Fold and unfold keep the open thread (UI test).
4. Posting and replies. Composer (`safeAreaInset`), `channel-action-2` post, reply, react, mark read (`activity-action-2`). Live tests only on a test moon and a test channel created for it with Jake's yes; never ~littel-wolfur.
5. DMs. List, DM thread, send (`chat-dm-action-2`), unreads.
6. Notebook and gallery. `diary` reading view with titles and covers, `heap` grid; everything else links to the web app.

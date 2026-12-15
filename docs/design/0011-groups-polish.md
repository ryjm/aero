# Groups polish

Status: proposed Dec 14, 2026.

Goal (Jake, Dec 14, word for word): "use pstack and gpt 6.3 astra to polish the aero groups app. it's not as but there are a lot of ui/ux design flaws that could be remediated. make it 100x better, like someone from linear or stripe designed it. be ambitious!!"

This refines the Lantern Rooms direction accepted in 0009. It keeps the identity: warm lantern light, rooms, author runs. It removes the drift that crept in while the module shipped read-only first.

## Evidence

Screens come from the `-ryjm.aero.groups-stage` fixtures, captured on an iPhone 17 Pro simulator in light, dark, and Accessibility Large. That is 23 scenes and 69 shots. A raw-literal count over `App/Aero/Groups` (about 8,800 lines) found:

- about 30 distinct `padding` values and 10 distinct `spacing` values, all literals
- 6 corner radii (22, 20, 16, 14, 12, 1.5)
- no `@ScaledMetric`, and avatars and glyphs use fixed frames (44, 64)
- no `sensoryFeedback` and two animations in the whole module
- `Lantern.wash` gradients in 9 places, at 9 different opacities

## Flaws, ranked

| # | Flaw | Shot | Where |
|---|------|------|-------|
| 1 | Every chat post sits in its own rounded card with a warm gradient. About four posts fit on a screen. The chrome outweighs the words. | channel-light, thread-light | `GroupsPosts.swift`, `GroupsThreadView.swift` |
| 2 | Posts scroll visibly under the floating nav title and the composer. The title "Workshop" collides with post text. A post shows through below the composer pill. | channel-light, thread-dark | `GroupsThreadView.swift` (`safeAreaInset(edge: .bottom) { bottomBar }` has no material) |
| 3 | Unread is signalled three ways: a gradient wash, a red system badge, and a bold title. The wash tracks recency (`Lantern.warmth`), not unread, so read rows glow too. | home-light | `GroupsHomeView.swift` 116, 390; `GroupGlyph.swift` 131 |
| 4 | Two count styles with no legend: red "12" and gray "27". Nothing says which one means mentions. | home-light, group-light | `GroupsHomeView.swift` |
| 5 | In dark mode the wash turns into muddy brown panels. | home-dark, group-dark | `Lantern.wash` call sites |
| 6 | Images load as a fixed gray box with a glyph. There is no aspect ratio and no shimmer. The layout jumps when the image arrives. | channel-light | `GroupsPosts.swift` |
| 7 | Loading is a centered spinner with a caption. There are no skeletons, so the first paint jumps. | slow-loading-light | `GroupsScreen.swift` 267, `GroupsThreadView.swift` 20, 212 |
| 8 | At Accessibility sizes, text grows but avatars, glyphs, and icons stay fixed. Small glyphs sit beside large names. Quiet-room dates wrap under misaligned icons. | home-ax, group-ax, quiet-ax | fixed `frame(width:height:)` sites |
| 9 | The group screen has three heading levels (Entrance, Commons, Making). The Quiet Rooms card is inset narrower than Commons, so left edges don't line up. | group-light | `GroupsRoomsView.swift` |
| 10 | Home repeats "Groups" (large title, then a section header). It truncates pinned names ("Pattern Lang…"). | home-light | `GroupsHomeView.swift` 21 |
| 11 | Rooms in a quiet group render gray, like disabled controls. | quiet-light | `GroupsRoomsView.swift` |
| 12 | Times mix "3m" and "8:10 AM" in one list. Digits are not tabular, so columns wobble. | home-light, channel-light | `GroupsTime` |
| 13 | Sending, reacting, and failing give no haptic. | none | whole module |

Out of scope for this stack: the shell's floating back button and pane menu. Both come from `ShipShell`, not Groups.

## Directions

### A. Lantern, refined (pick)

Linear-grade density on native lists. Light only marks state.

- Type: system text styles only, one role each. `largeTitle` for the screen title. `headline` for unread row titles and `body` for read ones. `subheadline` for previews. `body` for post text. `footnote` for authors and meta. `caption` with `monospacedDigit` for times and counts.
- Spacing: a 4 pt scale, `2, 4, 8, 12, 16, 24, 32`. Screen inset 16. Row padding 12 vertical.
- Radius: 6 for badges and chips, 10 for avatars and thumbnails, 14 for grouped surfaces, capsules for pills. Always `.continuous`.
- Color: semantic system backgrounds and separators. `Lantern.color` is the only accent. Unread is a lantern dot plus a `headline` title. Mentions get a filled lantern capsule. System red goes away. The wash stays in two places only: the selected row and the "new since you left" divider.
- Motion: three springs. `snappy` (0.25 s, no bounce) for state flips, `smooth` (0.35 s, 0.1 bounce) for layout, `gentle` (0.5 s) for empty-state ambience. Reduce Motion swaps each one for a 0.2 s opacity fade.
- Haptics: `.sensoryFeedback` for send (light impact), reaction (selection), failure (error), and pull to refresh.
- Per screen: Home becomes one list, with pinned groups as a compact horizontal row. The group screen gets two heading levels and one left edge. Chat drops per-post cards for flat author runs with hairline gaps and hanging avatars. The composer sits on a bar material and hides what's beneath it. Notes get an article measure and type.

### B. Harbour glass

Stripe-style depth. A cooler ocean palette, layered materials, and soft shadows. Cards stay but get tighter. Empty and loading states use a slow water shimmer.

- Wins: the most striking screenshots, and the closest match to Jake's ocean references.
- Costs: cards stay, so density barely improves (flaw 1 remains). Layered translucency is the dark-mode risk that already failed (flaw 5). It clashes with 0009's warm lantern identity.

### C. Paper

Editorial. Serif titles (`AeroTypography.sectionTitle` already uses `.serif`), wide margins, notebook-first.

- Wins: notes and notebooks would look beautiful.
- Costs: chat is the most-used surface and needs density. Wide margins work against it. It also moves further from the shell's look.

### Why A

People spend their time in chat and home. Both fail on density and signal (flaws 1 to 4). A fixes those directly and keeps the identity Jake already accepted. A also borrows a small dose of B's ambience in PR 1: the `gentle` spring and a slow lantern shimmer on empty and loading states.

## PR sequence

Each PR builds and passes `swift test` and AeroTests. Each ships before and after shots of the scenes it touches in light, dark, and Accessibility Large.

1. Tokens and primitives. `GroupsStyle` (type roles, spacing, radius, motion, haptics), a scaled `GroupsAvatar`, `GroupsCountBadge` (unread vs mention), `GroupsSectionHeader`, and `GroupsStateView` (skeleton loading, empty, error). Adopt them in the home, thread, and reply loading, empty, and error states only. Add `scripts/groups-style-report.py`. It counts raw literals in the module so later PRs can show the number falling.
2. Home. One list, one unread signal, mention badges, a compact pinned row, no repeated title, tabular times.
3. Group and rooms. Two heading levels, one left edge, legible quiet rooms, rows that reflow at Accessibility sizes.
4. Chat. Flat author runs, hanging avatars, day dividers, image placeholders with aspect ratio and shimmer, a scroll-edge material under the nav title.
5. Composer. A bar material, send button states, a reply and quote chip, keyboard follow, and haptics on send and failure.
6. Replies, notebook, and notes. Article measure, comment list, editor toolbar.
7. Motion and dark-mode sweep. Springs everywhere state changes, a Reduce Motion check, and a dark contrast pass.
8. Shot regression. Extend `LookShotTests` over every stage scene so drift shows up in review.

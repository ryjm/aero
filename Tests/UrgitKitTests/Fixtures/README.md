# UrgitKit fixtures

Every file is hand-written from the urgit encoder arm named below (urgit source at 7834a4e). Field names and JSON types are copied from the Hoon; values are invented but shaped the way the Hoon renders them: `@da` as `scot %da` writes it (`~2026.10.26..21.03.05..8000`, with hours, minutes and seconds padded to two digits and the time omitted at midnight), `@uv` in base32 (`0-9a-v`), peer activity messages from the literals in urgit.hoon, and `writers` seeded with the owner because `%create` puts `our.bowl` there (urgit.hoon:2291-2304). Base64 blobs: `aGVsbG8K` is `hello\n` (6 bytes), `IyBBZXJvCg==` is `# Aero\n` (7), `bm90ZXMK` is `notes\n` (6), `LmJ1aWxkLwo=` is `.build/\n` (8), `iVBORw0KGgo=` is the 8-byte PNG signature.

| Fixture | Encoder arm | Notes |
|---|---|---|
| `repositories.json` | `repositories-json` git-json.hoon:130, `repository-json-up-to` :7, `refs-json` :84, `pulls-json` :98 | `binding-json` git-format.hoon:6 (`lastClay` is `scot %ud`, so it is dotted), `native-issue-json` :94 with `%.n`, `release-json` :115 with `%.n`. First repo is bound with an annotated tag, dotted `clayRevision`, pulls, an issue and a release; second repo is empty with `refs: []`. |
| `files.json` | `repository-files-at-json-up-to` git-json.hoon:175 | Paths come from `spat`, so they carry a leading slash. Nested, uppercase, space, unicode and dot-file paths; two `lastCommit: null`. `commit-summary-json` :350 for the rest. |
| `file-text.json`, `file-binary.json` | `repository-file-json` git-json.hoon:287 | |
| `commits-git.json`, `commits-git-end.json` | `repository-commits-json-up-to` git-json.hoon:364, `commit-summary-json` :350, `commit-identity-json` :339 | End page has `hasMore: false`, a root commit with `parent: ""` and null identities. |
| `commits-clay.json` | `repository-history-json` git-clay-view.hoon:129, `clay-revision-summary-json` :106, `clay-identity-json` :95 | `oid` is `clay-revision-ref` (git-repository.hoon:161), plain digits. |
| `commit-git.json` | `repository-commit-json` git-json.hoon:434 | Merge with two parents; added, modified, deleted, too-large new side, binary added. No `changesTruncated` field. |
| `commit-clay.json` | `clay-revision-detail-json` git-clay-view.hoon:339, `clay-change-json` :310, `clay-change-placeholder-json` :326 | Twelve rich changed entries (`scag 12`), one placeholder for the thirteenth changed file, then one rich deleted entry, in the order the Hoon welds them. Paths are Clay paths through `spat`, so the mark is the last segment (`/sur/git/hoon`). One rich entry has a new side over 256 KiB and is withheld. |
| `compare.json` | `repository-diff-json` git-json.hoon:603 | |
| `file-history-git.json` | `repository-file-history-json` git-json.hoon:299 | Entries carry no identity. One `present: false`. |
| `file-history-clay.json` | `clay-file-history-json` git-clay-view.hoon:185 | Summary fields plus `present` and `size`; includes `r1` with `parents: []`. |
| `blame-git.json`, `blame-clay.json` | `file-blame-result-json` git-json.hoon:537, `blame-lines-json` :522, via `git-file-blame-json` :560 and `clay-file-blame-json` git-clay-view.hoon:241 | |
| `search.json` | `repository-search-json` git-json.hoon:224 | `column` is the 1-based byte of the hit; `previewOffset` is `hit - 80` when the hit is past byte 80, else 0; `preview` is the line from that byte, at most 240 bytes (:269-281). The second match sits at byte 89 of a 122-byte line. |
| `activity-fact.json` (B3) | `peer-offer` urgit.hoon:1445-1453 | `activity[].repository` is whatever the peer sent and is never validated; the decoder keeps it as a string. `sourceRepository` on a pull request comes from the same offer (:1438, :685). |
| `clay-status-unbound.json`, `clay-status-in-sync.json`, `clay-status-git-ahead.json`, `clay-status-diverged-unmapped-zeros.json` | `clay-bridge-status-json` git-clay-view.hoon:503 | Zeros fixture has `clayRevision: 0`, `mappedRevision: 0` and empty strings for the none cases. |
| `activity-fact.json` | `peer-ui-json` git-peer-transfer.hoon:318, `peer-ui-activity-json` :229, `peer-ui-transfers-json` :257 | Closed sets from git-peer-transfer.hoon:126-137. `transfers` is ignored by the decoder. |
| `error-404.json` | `api-error` git-http.hoon:137 | Message from `get-repository` urgit.hoon. |
| `eyre-500.html` | Eyre crash page | Not urgit output. |

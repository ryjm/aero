# 0012 Live Groups

One Groups session owns four watches on the AeroKit channel. Start them when
Groups opens. Cancel them when Groups closes. Navigation does not change them.

| Watch | Data |
| --- | --- |
| channels `/v4` | Post, reply and checkpoint changes by channel |
| chat `/v4` | DM status, club changes and writ updates for both kinds of conversation |
| activity `/v6` | Unread counts, first unread IDs and activity times by source |
| groups `/v1/groups` | Membership, channel, section and metadata changes |

Decode facts at the boundary. Ignore unknown variants. An activity add gives
a time. The next summary gives the count, which includes the agent's volume
rules. Never increment a count for an add. For structural changes, read
`/v3/groups` once per batch.

Collect changes for 16 ms. On the main actor, update each affected store once.
Channels, reply threads and home rows have separate observation scopes. Keep
posts in ID order. Append at the end or use a binary search. Activity updates
do not load channels.

Coalesce writ changes by conversation and parent writ ID. For a conversation
that has never been opened, fetch one light writ for the inbox preview. For a
loaded conversation, refresh the newest heavy page so replies and reactions
stay together. If a changed parent is in an older loaded page, read around its
`seal.id`. Page cursors and unread boundaries use local receive time. Refresh
the club roster once for a batch of membership or metadata changes.

After a connection gap, wait for the watches to recover. After a kick, retry
the watch with backoff. When the app returns from the background, use the
same recovery path. Read home and the newest page of each loaded channel
and active conversation.
A reply thread that no newest page
covers is read again if it is on screen or has a reply on its way, and when next
opened otherwise. Keep older pages, page boundaries and pending messages. Replay changes that
arrived during the reads.

## Alternatives

* A watch per open channel adds a network round trip to navigation and misses
  changes elsewhere. A watch for every channel scales with membership.
* Polling or reading a page for each fact repeats work during bursts and can
  replace a recent change with an older response.

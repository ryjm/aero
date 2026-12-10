# Watch timers during channel recovery

## Problem

#112 bounds how long a watch waits for an ack once it is rebound: the first rebind after an ack opens a cap window (three ack timeouts by default), and later rebinds share it. Two paths still leave an acknowledged watch with no timer at all.

1. Recovery binds watches one at a time. `runRecover` retires the old channel and calls `interrupt` on every watch bound to it. `interrupt` only marks the watch and tells its subscriber; it arms nothing. The plan loop then binds each watch and awaits its subscribe `PUT` before moving to the next. Each `PUT` can take up to its 30 s request timeout. Until its turn, an acknowledged watch has `awaiting == false` and no timer, so watch k in the plan waits up to about k x 30 s with no deadline.
2. The loop returns early when a queued failure arrives (`if queuedFailure != nil ... { return }`), for example a 401 or 403 from a `PUT`. The next step retires the new channel and starts a fresh plan. If that keeps happening, watches late in the plan are interrupted again and again and never bound, so no cap window ever opens for them. The subscriber keeps an `.interrupted` that never ends and never hears `subscribeTimedOut`.

This comes from reading the code, not a reproduced failure. A test would hold `PUT`s in `FakeEyre` (`holdNextPuts`) with two acknowledged watches and check that the second still times out within the cap.

`streamPaused` and `channelLost` also interrupt without a timer, but they are followed by a reopen (`streamReopened` renews, which binds) or a recovery, so they fall under the two cases above.

## Option 1: start the wait when recovery takes the watch

Move the cap-window logic out of `bind` into a helper, for example `beginAwaiting(_ watch:)`: if the watch is not awaiting, open a window at `now + cap`; set `awaiting`; arm `min(now + ackTimeout, window)`. `bind` calls it as it does today. `runRecover` calls it for every watch in the plan before the loop starts, and `interrupt` could too.

- The cap then measures from the moment the session knows the watch's subscription is gone, not from when it reaches the front of the queue.
- Bounded: every interrupted watch gets `subscribeTimedOut` within the cap unless an ack arrives.
- Small: one helper plus one loop, with no change to the wire protocol.
- Cost: with a large plan and slow `PUT`s, a watch near the end can time out before its subscribe is even sent. That outcome is honest, because the watch really has been dead for longer than the cap.

## Option 2: subscribe the whole plan in one PUT

Eyre takes a list of actions per `PUT`. Send every planned subscribe in one request, bind all watches before it, and settle them together.

- Removes the serial latency and the starvation from early returns: all watches are bound, and so timed, at once.
- Larger change: one failed `PUT` now fails or retries every watch together. `pendingSubscribeAttempts`, `settleSubscribePUT` and `finishSubscribeAttempt` are per watch today. Error attribution per watch gets weaker. Body size grows with the number of watches.

## Pick

Option 1. It closes both gaps with the same rule #112 already uses, it stays inside the session's timer code, and it can be tested deterministically with the manual ack clock from the channel-test-clock branch (advance past the cap while the first `PUT` is held). Option 2 is worth considering later as a latency improvement for sessions with many watches, but it is not needed for correctness.

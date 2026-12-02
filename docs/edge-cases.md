# Edge cases and known risks (device sync, group runtime, network layer)

Living inventory of the edge cases we know about, collected from a full read of
the code (audit: 2026-12-02, after `0cc0145`). This is a *risk list*, not a bug
list: every row says what happens today, not only what is broken.

**Priority**
- **P1** — data loss or a permanently stuck sync; needs a fix before 1.0.0.
- **P2** — degraded behaviour the user notices but that self-heals or has a
  manual workaround ("Sync history", app restart).
- **P3** — cosmetic / resource / long-tail.

**Test column** — which existing test covers the row today.
`—` means: no automated coverage, only the real three devices (iPhone,
Windows, Android) or reasoning.

| ID | Area | Edge case | Trigger | Impact | Handling today (and the gap) | Test | Prio |
|----|------|-----------|---------|--------|------------------------------|------|------|
| E1 | Presence | One device's clock is far from the group median | Bad/missing NTP, manual clock change, a VM | `electAnnouncer` excludes the outlier; if the outlier is the only TCP device the group goes silent or hands over to a LoRa-only device | Clock median exclusion (30 s tolerance) is deterministic: with 2 devices the behind-clock one wins, with 3 the median decides. Nothing *repairs* a skewed clock, and a device that flips between eligible/ineligible flaps its role | `group_election_test.dart` (pure) | P2 |
| E2 | Presence | Promotion grace is measured from `_startedAt`, which is never reset | A long-running session loses its path for > `deadAfter` (25 s) while the real announcer is still alive | Both devices believe they are the announcer → G announce conflict, path flapping until the stale one hears the winner's announce (one `presenceAnnounceRetry` ≈ 8 s + transport delay) | `nudge()` + staggered promotion fix the *startup* case; a mid-session conflict is only resolved by the `betterHeardRecently` step-down rule | `group_announcer_test.dart` (startup) | P2 |
| E3 | Presence | `_setRole` sets `_announcing` **before** awaiting `onRole` | `onRole`/`setAnnouncer` throws (router teardown race, DB error) | The flag says "announcer" while the router is silent (or vice versa) — the device thinks it announces G, nobody hears G | No rollback, no retry of the role change; only an app restart or a later `evaluate()` clears it | — | ✅ fixed (was P2) |
| E4 | Presence | `stop()` sends an offline ("bye") presence with a 500 ms timeout, iterating siblings sequentially | App teardown with 3+ siblings, a slow transport, or iOS/Android killing the process before the future completes | The "bye" is dropped → siblings keep this device marked alive for `deadAfter` (25 s) → a phantom online device, one wasted handover | Best-effort by design; the timeout is the only guard | — | P3 |
| E5 | Presence | `_seen` map is never pruned | Devices removed and re-added many times | Unbounded map growth (a few hundred bytes per device id) — memory only, no correctness issue | `alive` filters by `isActive`, so stale entries never influence the election | — | P3 |
| E6 | Presence | Startup announce burst: `announceDevice()` (t+2 s) + presence announce (t+3 s) + `announceHead` + the G announce on promotion | Fresh install or a cold start on a "young" TCP interface | Transport ingress control holds announces (RNS: several announces within a second stay unseen for ~1 min) → presence converges later than the timer says | The 2 s/3 s spacing and the stamp cache reduce it; the first announce of each destination still pays a cost-25 stamp (tens of seconds on a phone) | `device_group_test.dart` (spacing) | P2 |
| E7 | Presence | Timers are frozen while the app is suspended (Android Doze, iOS background) | Screen off / app backgrounded for > `deadAfter` | Siblings mark us dead; if we were the announcer they take over; on wake our `_announcing` is still true → two announcers until the loser hears the winner (≈10–20 s) | `nudge()` on interface state change; **no** `AppLifecycleListener.onResume/onRestart` nudges the group runtime, and the TCP interface usually reports `online` before and after (no state change → no nudge) | — | P2 |
| E8 | Presence | `_presenceOwners()` recomputes every sibling's destination hashes on every announce event | Busy network, a sibling announcing every 8–15 s | Extra SHA-256 work per event; negligible on phones, pure overhead | Functional, no cache | — | ✅ fixed (was P3) |
| E9 | Presence | A presence **data** packet is sent even when the path is known only from a cached/replayed announce | Path exists but is stale (expired on the transport side, or learned from a path response) | The packet silently goes nowhere; liveness then depends only on the 15 s announce cadence | `_onAnnounce` ignores `isPathResponse` and re-requests the path; `sendPresence` re-requests it when `viaAnnounce` is true | `group_announcer_test.dart` | P3 |
| E10 | Sync | Gap cap skips permanently missing seqs | Sibling pruned/incomplete records, or the sibling lost storage | **Records are silently dropped** — messages vanish on this device forever (until a manual backfill). The cap keeps real-time sync alive but converts a healable gap into permanent loss | `setSeen(dev, lowest-1)` + apply the next; the `applied/total` line and journal show nothing about it | `device_sync_e2e_test.dart` (cap path) | ✅ fixed (was **P1**) |
| E11 | Sync | `_pending` entries other than the skipped one stay in the map | The cap path in E10 fires | Slow memory growth; a later correct gap request is answered from the record log anyway | Only `lowest` is removed | — | P3 |
| E12 | Sync | `_gapAttempts` is not reset when a sibling comes back online after a long absence | Sibling offline for hours while 3 gap retries accumulate | The cap (5 attempts) fires much faster than intended on the next genuine gap | Reset only in `_applySequenced` | — | ✅ fixed (was P2) |
| E13 | Sync | `publish()` bumps `_ownSeq` and persists **before** the send | App killed between save and send | The sibling never learns that seq → a permanent gap on the sibling → gap request → E10 cap or a successful resend later | The record log makes a later gap request answerable; the sibling only suffers if the record was also pruned | `device_sync_e2e_test.dart` | P2 |
| E14 | Sync | `publishTargeted` (seq 0 = backfill, rekey) has no `(origin, seq)` dedupe | The same targeted record delivered twice (LXMF retry + propagation fallback) | Applied twice. Backfill is safe (`applySyncedMessage` dedupes by LXMF hash, and sink is documented idempotent), a `rekey`/`identity` record applied twice is idempotent too | Contract by documentation only; no envelope-level dedupe for seq 0 | `backfill_test.dart` | P2 |
| E15 | Sync | `_tail` is a single serialized queue for inbound handling *and* periodic heads/acks | A huge backfill apply or a slow `onRecord` blocks the queue | Head announces, acks and gap requests are delayed behind it; with a persistent thrower the chain dies silently (`catchError((_) {})`) | Errors are swallowed per task, so one bad record never kills the chain, but it is never retried either | — | P2 |
| E16 | Sync | `_pruneSafe` drops the log to `ownSeq - 200` when a sibling never acks | Sibling offline for a long time while this device keeps publishing | When the sibling returns, its gap requests for the pruned window hit `record() == null` → the gap can never be answered → E10 cap → data loss | Keeps a 50-record margin below the ack watermark; the offline sibling is the losing side | — | P2 |
| E17 | Sync | `_send` swallows every error | Destination revoked, storage full, router stopped | No diagnostics at all: the user sees nothing in the UI, only a gap that appears later | Comment says the router queue + gap healing covers it | — | P2 |
| E18 | Sync | One storage write per sync record (`sync/log/$seq` on `JsonFileStorage` = one JSON file per record) | Long-lived group with thousands of records | Thousands of small files: slow enumerations, inode/disk pressure on phones, no transactional batch write | `pruneRecords` deletes them below a watermark; no compaction | — | P3 |
| E19 | Backfill | Retry cap (6 × 20 s ≈ 2 min) stops the backfill **permanently** | Sibling reachable but slow (large history, propagation node delays, phone asleep) | `noResponse`, `_active = false` — it does not resume on the next app start; the user must press "Sync history" again | Manual restart; `_onSiblingOnline` restarts only when the last issue was `noSibling` | `backfill_test.dart` | ✅ fixed (was **P1**) |
| E20 | Backfill | `_nextSibling` returns null when no sibling is *online* | All siblings offline | `noSibling`, `_active = false`, backfill dead until a sibling comes online or the user pulls | `_onSiblingOnline` restarts it if the issue is still `noSibling` | `backfill_test.dart` | P2 |
| E21 | Backfill | `_receive` ignores an answer whose `(rp, rc)` does not match the current position | Serving sibling restarted and its source ordering differs; a stale answer for an already-passed position | The answer is dropped, `_tries` increments, and the run dies at the cap (E19) even though the sibling answered | Position echo in the payload; no mismatch-triggered resync | `backfill_test.dart` | P2 |
| E22 | Backfill | One malformed item in a batch rolls the whole transaction back | An old app version wrote a record that no longer parses (`applySyncedMessage` cast error) | `applyFailed` → the same batch is re-requested → same failure → **the entire history sync is blocked forever** | Transaction + `applyFailed` + retry; no per-item skip | `history_backfill_test.dart` (happy path) | ✅ fixed (was **P1**) |
| E23 | Backfill | `restart()` resets `applied`/`total` to 0 | The user re-pulls | The UI jumps back to `0/0` and re-applies everything (deduped by hash) — progress looks broken | Cosmetic, no data damage | `history_backfill_test.dart` | P3 |
| E24 | Backfill | `cancel()` does not stop an in-flight `_receive` | The user cancels while a batch is being applied | Up to one batch (≤ 200 items) is applied after the cancel | Cosmetic | — | P3 |
| E25 | Backfill | Serving side has no rate limit or size cap per request | A looping/buggy sibling (or two paired devices both stuck in a request loop) | Repeated full reads of the history; one record per request keeps the size bounded | Per-targeted records only | — | P3 |
| E26 | Runtime | `_announceTimer` period is chosen once at start from `internet()` | Device moves from TCP to LoRa-only (or back) after startup | Announce cadence stays 3 min over LoRa (airtime, battery) or 10 min over TCP (slow sibling discovery) | Presence announces (8–15 s) are independent of it, so the impact is limited to LXMF path discovery | — | ✅ fixed (was P2) |
| E27 | Runtime | `announceDevice()` is debounced 45 s | Two siblings pair (or come online) within 45 s | The second one gets no immediate sync-destination announce and must wait for the periodic timer | Debounce flag `_announcingDevice` also drops concurrent calls | — | P3 |
| E28 | Runtime | `_onSiblingOnline` calls `announceDevice(force: false)` | Sibling heard right after another announce | The debounce can skip it → the sibling's path to us is learned only by its own path request | The sibling requests our path when it hears our presence, so it converges anyway | — | P3 |
| E29 | Runtime | `pumpBrowser()` publishes all pending browser ops as one record | A large browsing backlog (200 ops, history, bookmarks) | One big record; if the send fails, nothing is marked and the same batch is retried (correct, but it never splits) | Retry on the next 20 s round; no chunking | `browser_sync_test.dart` | P2 |
| E30 | Runtime | `_apply` swallows every record error with a comment | A new record kind the build does not understand, or a malformed field | **Silent data loss** — no log, no UI signal, no counter | Comment "one bad record never stops the sync" | `group_test.dart` (malformed refused) | P2 |
| E31 | Runtime | `ensureSiblingPaths()` awaits up to 8 s **per** sibling | User presses "Sync history" with 3–5 siblings and no paths | The pull blocks ~40 s worst case; the UI has to show a spinner the whole time | Correct ordering (paths before the request) but no total budget | `node_service_test.dart` | P2 |
| E32 | Runtime | Backfill finished/abandoned with `noResponse` is not restarted when the sibling appears | E19 happened, then the sibling comes online | The user must press "Sync history" manually — nothing resumes automatically | Only `noSibling` restarts | — | ✅ fixed (was P2) |
| E33 | Runtime | UI shows `applied/total` with `total == 0` | A phase whose source does not report a total | The user reads "History sync: 17/0" and cannot tell whether it is done | `fraction` is null; no "unknown" wording | — | P3 |
| E34 | Network | Timers/announces stop while the process is suspended, and a first-ever announce pays a cost-25 stamp | Cold start, Doze, iOS background | Presence and the first sync-destination path take tens of seconds to appear on a fresh install | Stamp cache, periodic re-announce, `nudge()` on interface changes | `device_group_test.dart` (stamp copy) | P2 |
| E35 | Network | The presence destination is announced every 15 s per device (8 s while no sibling is heard) and presence packets go to every sibling every 8 s, on every transport | Two or more paired devices on the public network or on LoRa | Announces are flooded network-wide: transport nodes may rate-limit or drop the destination's announces, and on LoRa the 2 % announce cap and airtime are consumed by presence alone (data delayed, battery). Two devices = 8 network-wide announces per minute | Fixed intervals, independent of `internet()`; no back-off once siblings are alive | `group_announcer_test.dart` (cadence) | ✅ fixed (back-off, rare re-announce, LoRa cadence, throttled path requests) |
| E36 | App | `Repo.watch` re-ran its query once per database change for each of ~140 watchers, queued with `await for`; SQLite without WAL fsynced every write | A sync/backfill burst after the app sat idle (inbox catch-up), or startup | Minutes of one core at 100 %, the UI and the tray stop responding ("frozen in the tray") | Fixed: changes are coalesced (one run per burst, one follow-up run while a query is in flight, unchanged scalars not re-emitted), `setSetting` skips unchanged values, WAL + `synchronous = NORMAL` | measured with the profile build: main isolate ~6× fewer samples, SQLite isolate ~1000× fewer | ✅ fixed |
| E37 | Sync | Device-sync control messages (heads, gap requests, acks) to an offline sibling fell back to the propagation node, each with its own PoW stamp generated in parallel | A sibling is offline for a while | Dozens of stamp isolates at once (19 observed) use every core; the UI and the tray freeze while the main isolate idles | Fixed: control messages are sent with `fallback: false`; propagation stamps are generated one at a time | `propagation_test.dart` (fallback: false) | ✅ fixed |

## Suggested order of work

**P1 (data loss / stuck sync)**
1. **E22** — skip malformed items instead of rolling back the whole backfill batch
   (log and count them, apply the rest). One broken legacy record must never
   block a whole history.
2. **E10** — make the gap cap visible instead of silent: a skipped range becomes
   a journal/UI note ("N messages were not recoverable"), so E16's pruning and
   E10's cap are never invisible.
3. **E19** — resume the backfill when the device comes online (not only on
   `noSibling`): keep `_active` and rotate siblings instead of giving up.
4. **E35** — back the presence announce off once siblings are alive (minutes,
   not seconds; announces only for discovery, data packets for liveness), and
   use a much slower cadence when the only transport is LoRa.

**P2 (user-visible, self-healing)** — E3 role flag rollback, E7 `nudge()` on app
resume, E17 send failure diagnostics, E30 apply failure logging, E31 total path
budget, E32 automatic backfill resume, E26 dynamic announce cadence.

**P3** — E18 record storage compaction (SQLite for `sync/log`), E23/E33 backfill
progress wording, E5/E11 memory hygiene.

## How to verify a row

`packages/kestrel_core/test/group_announcer_test.dart` (announces-only link) and
`test/device_sync_e2e_test.dart` are the hooks for presence/sync rows; the app
rows are covered by `app/test/history_backfill_test.dart`,
`app/test/group_test.dart` and `app/test/node_service_test.dart`. Anything marked
`—` needs either a real three-device session or a new test — say the word and I
write the test first (TDD) before the fix.
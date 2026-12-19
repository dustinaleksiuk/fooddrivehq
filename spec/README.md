# Quint specs

The specs define how Food Drive HQ must behave. **Change the spec (and re-run it) before
changing code; never edit a spec to match broken code.**

| File | What it is |
|---|---|
| `pickups.qnt` | Late-pickup lifecycle and the food drive's phases for the new system (decisions 0002, 0004, 0005 D16, 0011) |
| `pickups_test.qnt` | Scenario tests for `pickups.qnt` |
| `access.qnt` | Roles, scopes, isolation, drivers and their links, carry-over (decisions 0001, 0005, 0010) |
| `access_test.qnt` | Scenario tests for `access.qnt` |
| `signin.qnt` | Signing in: emailed codes, Google and Microsoft, sessions (decision 0017) |
| `signin_test.qnt` | Scenario tests for `signin.qnt` |
| `messaging.qnt` | Outgoing messages: the outbox, workers, retries, expiry (decisions 0007 D4, 0012) |
| `messaging_test.qnt` | Scenario tests for `messaging.qnt` |
| `legacy/` | Model of the current Rails app, kept as a reference baseline (see its README) |

Planned: `routes.qnt` (routes and missed-food notifications). The phase model is in
`pickups.qnt` (0011 D7); it may move to a shared module when routes need it.

## Running

```bash
cd spec
quint typecheck pickups.qnt
quint test pickups_test.qnt --main=pickups_test
quint run pickups.qnt --main=pickups_small --max-samples=5000 --max-steps=40 \
  --invariants validationsHold driverOnlyOnActionablePickups driverMatchesArea awaitingHasNoArea \
               noLostUpdates createdOnlyWhenAllowed phaseMatchesEvent datesInOrder datesAlwaysWin \
               endedEventsPurged noPurgeWhileRunning purgedStayFrozen noAreaOnlyConfirmed \
  --witnesses wCall wText wStaffCreate wStaffCreateUpcoming wSave wDelete wClaim wUnclaim wComplete \
              wPickedUp wWillNot wIgnored wAssignedToStaff wNoAreaConfirmed wCreateEvent wSecondEvent \
              wSetPhase wSetDates wOpenByDate wClosedByDate wOffSeasonByDate wOffSeasonByHand \
              wPurgeByHand wReopenedAfterPurge
```

```bash
quint typecheck access.qnt
quint test access_test.qnt --main=access_test
quint run access.qnt --main=access_small --max-samples=10000 --max-steps=50 \
  --invariants assignmentsWellFormed oneFoodDrivePerUser platformAdminExists structureConsistent \
               linkOnlyForLiveDrivers noLinksInOffSeason linksUnique revokedLinkSeesNothing \
               confirmedHasLink confirmedOnCurrentLink coordinatorsInOwnFoodDrive isolation \
               readOnlyRolesStayReadOnly noEscalation noSelfLockout areaCoordConfined \
               regionCoordConfined refusedChangesNothing platformAdminNeverForbidden \
               otherFoodDrivesOnlyForbidden revokedLinkRefused onlyInvitedSignIn \
               onlyPlatformAdminsCreateFoodDrives \
  --witnesses wCreateFoodDrive wAssign wUnassign wSetStaffActive wCreateRegion wDeleteRegion wCreateArea \
              wDeleteArea wMoveArea wAddDriver wUseAgain wDeleteDriver wReplaceLink \
              wSendConfirmations wResendConfirmation wViewArea wViewStats wUseCallCentre \
              wStartEvent wEnterOffSeason wOffSeasonByDate wDriverConfirms wOpenLink wSignIn \
              wAreaCoordAddsDriver wAreaCoordDeletesDriver wAreaCoordViewsStats \
              wRegionCoordAssigns wRegionCoordViewsStats wFoodDriveAdminActs wViewerViewsAreaStats \
              wStaffUsesCallCentre wCoordinatorCarriedOver wOffSeasonRevokes wRevokedLink \
              wForbidden wNotFound wLastPlatformAdmin wLastFoodDriveAdmin wRegionHasAreas \
              wInOffSeason wNotTakingPart wOtherFoodDrive wLinkInvalid wNotInvited \
              wEventAlreadyStarted wNoEventRunning wForbiddenOtherFoodDrive wForbiddenNoRole wRevokedLinkRefused wRepeat
```

```bash
quint typecheck signin.qnt
quint test signin_test.qnt --main=signin_test
quint run signin.qnt --main=signin_small --max-samples=10000 --max-steps=40 \
  --invariants oneWaitingCodePerEmail triesBounded codesLimited messagesExpireWithCode \
               sameAnswerForEveryone codesOnlyToInvited codeSignInSound \
               sessionsOnlyForProvenInvited sessionUseSound signedOutStaysOut \
               wrongTryCounted sessionRenewed \
  --witnesses wCodeSent wUninvitedAsks wTooManyRequests wCancelsOldCode wCodeSignIn wWrongCode \
              wCodeDies wOldCodeRefused wExpiredCodeRefused wCodeNotInvited wProviderSignIn \
              wEmailNotVerified wProviderNotInvited wUseSession wSessionIdledOut wSignOut \
              wSignedOutRefused
```

```bash
quint typecheck messaging.qnt
quint test messaging_test.qnt --main=messaging_test
quint run messaging.qnt --main=messaging_small --max-samples=10000 --max-steps=40 \
  --invariants noDuplicateWithoutCause noLateSends sentWasDelivered noEarlyGiveUp \
               oneHolderPerLease attemptsBounded \
  --witnesses wRequest wSent wRetried wFailedPermanent wFailedOutOfAttempts wExpired \
              wCrashBeforeSend wCrashAfterSend wLeaseExpired wRecordLostLease wDuplicate
```

Expected: tests pass, no invariant violation, every witness observed in > 0 traces.
Last run of `pickups.qnt` (2026-12-17, Quint 0.35.0): 40 tests passing; 5000 traces of 40
steps, no violation (about 6 minutes); lowest witness `wNoAreaConfirmed` at 0.9%.

## What `pickups.qnt` covers

- The food drive's phase (0004): Upcoming, Open, Closed, Off-season; successive events;
  the three optional dates, counted in days, which always win; manual moves; Off-season by
  hand or by date, which ends the event and purges it; the manual purge in Closed. Purged
  pickups are frozen (0011 D3).
- Calls and texts creating pickups while Open, assigned to the least-loaded active staff
  member. Staff creating pickups by hand in Upcoming (testing) and Open.
- Staff editing (open page, then save; stale saves rejected) and deleting pickups; the
  confirmed save of a driver without an area (0005 D16).
- Drivers claiming, releasing and completing pickups in their area (coordinators don't
  assign, 0011 D1).
- Pickup validity rules.

Mutation check (2026-12-17, after 0011): 11 deliberate mistakes, for example
calls recorded in Upcoming, staff creating pickups in Closed, Off-season without a purge, a
manual purge in Open, purged pickups still editable, no confirmation for a driver without an
area, a date ignored after a manual move, dates out of order, a new event during an event.
10 were caught by an invariant. The one not caught, accepting a date in the past, breaks no
state rule (such a date never fires, the same as clearing it); the scenario test
`pastDateRejectedTest` covers it.

## What it does NOT cover

- Several food drives, regions, roles and permissions, driver links (→ `access.qnt`).
- Addresses beyond "has an address", duplicate detection, recordings, message text, emails,
  dashboards, phone configuration and what callers hear in each phase (0004 D3), the
  stats freeze, the warning when a manual move would be undone by a date.
- Routes and notifications (→ `routes.qnt`).

## What `access.qnt` covers

- Assignments (user, role, scope) with nested scopes: platform > food drive > region >
  area. One permission rule, `allowed`; `refusal` adds the state rules and decides each
  request's outcome.
- Outcomes (0013 D5, 0014): every request from outside (a signed-in user, a driver's link,
  signing in) happens and records `lastResult = Ok | Refused(reason)`; a refusal changes
  nothing. Permission is checked first, so outside your reach the answer is always
  `Forbidden`. Repeats are `Ok` and change nothing. Requests the app can't send (malformed,
  or creating with an ID in use) are left out. Signing in is invite-only.
- Invites (a user is their email), regions and areas (create, delete, move), staff active
  flag, viewers, the call centre as one "use" operation, stats at food drive, region and
  area level.
- Drivers (0010): each record belongs to one area for good and is managed from it (add, use
  again, replace the link, confirmation emails in a batch or one at a time with the same
  link, delete). A link stays the same all event unless it is replaced; replacing it means
  confirming again. Confirming via the link. Deleting an area deletes its drivers.
- Phases reduced to two: in an event, and Off-season. Entering Off-season ends every driver
  link in the food drive; starting the next event changes no assignment.
- The last platform admin can't be removed; the last food drive admin can't remove their
  own role.

Invariants split in two kinds. State invariants (one food drive per user, structure
consistency, link rules, no links in Off-season, confirmation only through the current
link). Outcome checks (a refusal changes nothing, platform admins are never forbidden,
other food drives only ever see `Forbidden`, a revoked link is refused, only invited
emails sign in). Cross-checks on the last operation that went ahead
(`isolation`, `noEscalation`, `noSelfLockout`, `areaCoordConfined`, `regionCoordConfined`,
`readOnlyRolesStayReadOnly`) are written independently of `allowed`, so a mistake in the
permission rule shows up as a violation.

Mutation check (2026-12-17, after 0010): 18 deliberate mistakes, for example an area
coordinator deleting drivers anywhere in their region, region coordinators seeing
food drive stats, Off-season (by hand or by date) leaving links alive, deleting an area
leaving its drivers, a replaced link keeping its confirmation, an old link still
confirming. 17 were caught by an invariant. The one not caught, starting an event while one is running,
changes nothing in this model (a new event only sets the phase); a scenario test covers it.
The 2026-12-13 check of the earlier version caught nine of nine.

Mutation check, scripted since 2026-12-18: `python3 spec/mutate_access.py` (about 2 minutes;
`python3 spec/mutate_access.py 3 9` runs only those). It changes a temporary copy, never
`access.qnt` itself, and fails if a mutation is not caught (unless marked as changing
nothing reachable) or its text no longer matches the spec.

Mutation check of the outcome model (2026-12-18, 0014): 13 deliberate mistakes, for example
state rules checked before permission, a refused request still applied, any issued token
accepted, the last-admin and one-food drive rules dropped, a repeated "use again"
issuing a new link, the call centre open to anyone, an uninvited email signing in. 12
were caught (the sign-in one only after `onlyInvitedSignIn` was added). The one not caught,
ignoring a driver's status when matching a link, changes nothing: a deleted driver never
has a link. The script adds a 14th: starting an event while one runs changes nothing in this
model (only the phase is set); `eventStartsOnlyFromOffSeasonTest` covers it.

Food drives created by platform admins (2026-12-18, 0017 D9; mutations 15-19 in
`mutate_access.py`): 5 deliberate mistakes
(anyone creating one, a region, an event or a role in a food drive that doesn't exist, a
food drive admin creating one). 4 caught, the role case only after `structureConsistent`
gained a check that doesn't reuse `scopeLive`. The one not caught, letting a food drive
admin create their own food drive, can't happen: nobody but a platform admin holds a role
in a food drive that doesn't exist yet.

Last run (2026-12-18, Quint 0.35.0): 63 tests passing; 10000 traces of 50 steps, no
violation (about a minute); every witness reached, lowest `wNotTakingPart` at 0.12% and
`wAreaCoordDeletesDriver` at 0.17%. At 5000 traces these were reached only a few
times, hence 10000.

Simulation note: requests always happen now, and random ones are mostly refused, so `step`
draws two thirds of its steps from requests that go ahead and one third from requests of
any kind (0014 D8).

Simulation note: each branch of `step` draws only the random choices it needs. Shared
choices across all branches made every step take seconds, because the simulator searches the
choices of a disabled step.

## What `access.qnt` does NOT cover

- How sign-in works (Google, Microsoft, emailed code) and sessions: `signin.qnt`. Here a
  user is a verified email, and `signIn` only checks the invite; every request is checked
  against the current assignments (0014 D7). Invite expiry: there is none (0005 D5).
- Phases (0004): reduced to in an event and Off-season, entered by hand or when the
  optional date arrives (dates themselves aren't modelled). Pickups, and what an area's page shows beyond
  "can see it". Postgres row-level security (the spec states the rule it must enforce).
- Closing a food drive (backlog), phone configuration, the stats freeze and the purge.
- UI-only items: the driver cleanup list, "use again" buttons, the duplicate-driver warning
  within an area, the review list of carried-over area coordinators (0010 D5), the
  "already confirmed" page.

## What `signin.qnt` covers

- The emailed code (0017 D1-D5): asking for one (counted against the hourly limit, invited
  or not; only invited emails get a code; a new code cancels the old one), typing it in
  (only the newest, unexpired, unused code of that email works, once; wrong tries are
  counted and the fifth kills it; every failure gives the same answer).
- Google and Microsoft (D6) as one step: the provider says whether the email is verified.
- Sessions (D7): created by a sign-in, renewed on each use, ended by sign-out or by 90 days
  unused.
- `invited` (from `access.qnt`) changes at any time, as do the clock and the outbox handoff
  of the code email, which carries the code's expiry (0012 D2).

Some refused requests change state: a wrong try is counted on the code, and a request
under the limit is counted even when the email isn't invited. Cross-checks compare the
step with the state before it (`prev`), written independently of the rules: the request
answer doesn't depend on invitation (`sameAnswerForEveryone`, against a separate log of
answered requests), codes only go to invited emails, a code signs in only if it is the
email's newest, live, unused one, sessions only for proven invited emails, sessions only
work while live, signed out stays out.

The small instance uses 3 tries and 3 requests an hour (the real values are 5 and 5) so
the simulator reaches the limits often; the scenario tests use the real values.

Mutation check (2026-12-18): 17 deliberate mistakes, for example a code sent to an
uninvited email, telling an uninvited email so, the old code not cancelled, the limit off
by one, refused requests counted (an address could be locked out), expiry off by one,
wrong tries not counted, a cancelled code or another email's code accepted, a code not
used up, a provider sign-in ignoring verification or the invite, sessions that never idle
out or survive sign-out, a code email that outlives its code, a session not renewed. The
first run caught 15 by an invariant and all 17 by the invariants and tests together;
`wrongTryCounted` and `sessionRenewed` were then added and catch the last two.

Last run (2026-12-18, Quint 0.35.0): 17 tests passing; 10000 traces of 40 steps, no
violation (3 seconds); lowest witness `wCodeNotInvited` at about 6%.

## What `signin.qnt` does NOT cover

- The per-IP request limit (0017 D4), cookies and redirects, the code's digits (a code is
  an ID), how Google and Microsoft decide an email is verified, the email's text.
- Delivery of the code email (`messaging.qnt`).
- Who is invited and what a signed-in user may do (`access.qnt`).

## What `messaging.qnt` covers

- Requests written to the outbox; workers that claim a message with a lease token, call
  the provider and record the outcome, and can crash before or after the call; leases that
  run out; a slow worker whose lease was taken over (it can neither send nor record).
- The provider's answers: delivered, transient error, permanent error, and delivered with
  the answer lost.
- At least once (0012 D1): `noDuplicateWithoutCause` allows a second delivery only for an
  attempt that was delivered but never recorded (a crash after the call, a lost answer, or a
  lease that ran out before recording). Expiry (D2) and the attempt limit (D3).
- Assumed, not modelled: the worker checks its lease just before the call and the lease
  outlasts the call's timeout, so checking and calling are one step.

Last run (2026-12-17, Quint 0.35.0): 15 tests passing; 10000 traces of 40 steps, no
violation (4 seconds); lowest witness `wRetried` at 7%.

Mutation check (2026-12-17): 10 deliberate mistakes, among them sending without checking the
lease, claiming a message another worker holds, recording without checking the lease,
reusing lease tokens, sending after expiry, giving up on a transient error or an expired
lease, retrying a delivered message, and recording a transient error as sent. 9 were caught.
The one not caught, dropping the attempt-limit check on claim, guards a case that can't
happen (a message reaching the limit is marked failed at once); `attemptsBounded` would
catch the harm. The first run also caught a flaw in the spec itself: a worker that stalls
past its lease after a delivery was counted as "unrecorded" too late. It is now counted when
the lease runs out.

## What `messaging.qnt` does NOT cover

- Message content, recipients, kinds of message, templates, the per-type setting (0012 D5).
- Retry timing and backoff; ordering between messages; provider status callbacks.
- Who requests which message (sign-in, invites, driver confirmations): that belongs to the
  modules that send them.

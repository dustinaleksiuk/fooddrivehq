# Quint specs

The specs define how Food Drive HQ must behave. **Change the spec (and re-run it) before
changing code; never edit a spec to match broken code.**

| File | What it is |
|---|---|
| `pickups.qnt` | Late-pickup lifecycle and the food drive's phases for the new system (decisions 0002, 0004, 0005 D16, 0011) |
| `pickups_test.qnt` | Scenario tests for `pickups.qnt` |
| `access.qnt` | Roles, scopes, isolation, drivers and their links, carry-over (decisions 0001, 0005, 0010) |
| `access_test.qnt` | Scenario tests for `access.qnt` |
| `routes.qnt` | Routes: imports and their versions, loans to groups, route volunteers and their links (decision 0026) |
| `routes_test.qnt` | Scenario tests for `routes.qnt` |
| `signin.qnt` | Signing in: emailed codes, Google and Microsoft, sessions (decision 0017) |
| `signin_test.qnt` | Scenario tests for `signin.qnt` |
| `messaging.qnt` | Outgoing messages: the outbox, workers, retries, expiry (decisions 0007 D4, 0012) |
| `messaging_test.qnt` | Scenario tests for `messaging.qnt` |
| `legacy/` | Model of the current Rails app, kept as a reference baseline (see its README) |

The phase model is in `pickups.qnt` (0011 D7). `access.qnt` and `routes.qnt` only tell
Off-season from the rest.

## Running

```bash
spec/check.sh                  # every spec (about 8 minutes, mostly pickups.qnt)
spec/check.sh signin access    # only those: pickups, access, routes, signin, messaging, legacy
```

For each spec it runs `quint typecheck`, the scenario tests and a random simulation with
every invariant and witness. It fails on a violation or on a witness never observed. CI
runs it on every pull request (the "Specs" job). The invariant and witness lists live only
in `check.sh`: add each new one there.

Expected: tests pass, no invariant violation, every witness observed in > 0 traces (the script checks all three).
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
- Routes (→ `routes.qnt`) and texts to route volunteers (not specified yet).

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

Slugs (2026-12-21, 0024 D4): a food drive is created with a slug, its name in the URL;
one already in use is `SlugTaken`, which only a platform admin can see. Invariants
`slugsUnique` and `slugsOnlyForFoodDrives`; mutation 20 (two food drives with one slug) is
caught. The instance `access_people` has no regions, areas or drivers (0024 D9);
`check.sh` runs it too. Mutation 2 sometimes ends in a simulator runtime error instead of
being caught; run it again.

Removing roles and people (2026-12-21, 0024 D3): someone's only role can't be removed
(`LastRole`); `RemoveUser` ends all their roles in a food drive, for whoever could remove
each of them. Invariants `unassignKeepsPerson` and `removeUserExact`; mutations 21 to 24 all
caught.

Seeing people and food drives (2026-12-22, 0025): `ViewPeople` at any level you govern, and
`ViewFoodDrives` for platform admins. The confinement checks and `readOnlyRolesStayReadOnly` cover
the first, the new `onlyPlatformAdminsSeeAllFoodDrives` the second; mutations 25 to 27 all
caught. Mutation 22 depends on a rare state, so 3000 traces can miss it; run it again.

Last run (2026-12-22, Quint 0.35.0, with groups): 80 tests passing; 15000 traces of 50 steps, no
violation (about 2 minutes); every witness reached, lowest `wAreaCoordDeletesDriver` at 0.07% and
`wNotTakingPart` at 0.11%. In 10000 traces the second was reached only 5 times, hence 15000.

Groups (2026-12-22, 0026 D2): a region's groups and their coordinators (`CreateGroup`,
`DeleteGroup`, `ViewGroup`); a region with groups can't be deleted (`RegionHasGroups`). What a
group borrows is in `routes.qnt`. Mutations 28 to 32.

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

## What `routes.qnt` covers

- Importing routes, as the whole set or only some of them; every import kept as a version of
  all live routes; going back to a version and forward again; deleting old versions. An import
  or a revert never touches the volunteer, link or loan of a route that stays.
- Lending a route to a group: who may lend, who gives a lent route out, that the home area still
  sees it, that a loan lasts across years and changes only while nobody has the route. Deleting a
  group clears its routes' volunteers or keeps them, as chosen.
- Giving a route to a volunteer, taking it back, replacing the link; links end at Off-season;
  the previous volunteer is remembered. Opening a link shows its one route.
- Outcomes as in `access.qnt`. Who coordinates what is fixed by constants here. Cross-checks on
  who did what (`giveOutConfined`, `regionConfined` and others) are written independently of
  `allowed`.
- Mutation check: `python3 spec/mutate_routes.py`, 24 mistakes, all caught (2026-12-22).
- Last run (2026-12-22, Quint 0.35.0): 17 tests passing; 5000 traces of 40 steps, no violation;
  every witness reached, lowest `wLoanNeedsFreeRoute` at 0.3%.

## What `routes.qnt` does NOT cover

- Boundaries: a route's shape is a version number, and its home area is given. Working out the
  area, reading the file, the field mapping and the preview are covered by ordinary tests.
- Texts and opt-in, emailing links, missed food, drop-off locations, finding a route by address.
- Several food drives and changing roles (`access.qnt`). It takes "a group was deleted" and "the
  event started or ended" as steps that module triggers. Deleting a region or area isn't
  modelled: its routes need a new home area, from the next import.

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

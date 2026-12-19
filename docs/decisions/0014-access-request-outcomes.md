# 0014: Outcomes of requests in the access spec

Date: 2026-12-18. Status: accepted (2026-12-18).
Carries out 0013 D5 for `spec/access.qnt`.

## Context

0013 D5: a request from outside becomes an action that always happens and records
`Ok` or `Refused(reason)`; when it is refused nothing changes. The harness then checks that
the app refused too, for the same reason. Until now a refused request in `access.qnt` was
a disabled action, so it never appeared in a trace and was tested only by the hand-written
`.fail()` cases.

## Decision

- **D1: Outside requests and their result.** `type Result = Ok | Refused(Reason)`, recorded
  in `lastResult`. The outside requests are a signed-in user's operation (`act`), a
  driver confirming through their link (`driverConfirms`), a driver opening their link
  (`openLink`), and someone signing in (`signIn`). Off-season by date is triggered by the
  system, so it stays a guarded step.
- **D2: The refusal reasons.**

  | Reason | When |
  |---|---|
  | `Forbidden` | Outside the actor's reach: no fitting role, another organization, outside their scope, a read-only role, inactive staff |
  | `NotFound` | The region, area, driver or staff role doesn't exist or was deleted |
  | `LastPlatformAdmin` | Removing the last platform admin |
  | `LastOrgAdmin` | The last organization admin removing their own role (0010 D8) |
  | `RegionHasAreas` | Deleting a region that still has live areas |
  | `InOffSeason` | Adding a driver or using one again in Off-season (0010 D4) |
  | `NotTakingPart` | Replacing the link of, or resending to, a driver with no link this event |
  | `OtherOrganization` | Assigning a role to a user who belongs to another organization, or moving an area to a region in another organization (0001) |
  | `LinkInvalid` | A token that is nobody's current link: never issued, replaced, or ended at Off-season or deletion. The caller can't tell which. |
  | `NotInvited` | Signing in with an email that holds no assignment |
  | `EventAlreadyStarted` | Starting an event while one is running. An event starts once, from Off-season (Off-season to Upcoming), and the user is told it has already started (Dustin, 2026-12-18). |
  | `NoEventRunning` | Entering Off-season when already in Off-season: there is no event to end, and the admin is told so (Dustin, 2026-12-18) |

- **D3: The order of checks.** Permission (`Forbidden`) first, then `LastOrgAdmin`, then
  `NotFound`, then the rules specific to each operation. Someone outside their reach
  always gets `Forbidden`, so they never learn whether something exists or what state it
  is in. The invariant `otherOrgsOnlyForbidden` checks this for other organizations.
- **D4: Repeats are `Ok` and change nothing.** That covers: assigning a role someone already
  holds, unassigning one nobody holds, setting a staff member's active flag to its current
  value, moving an area to its own region, `UseAgain` on a driver who already has a link,
  `SendConfirmations` with nobody left to send to, and confirming a second time (0010 D9).
  A double-click or a retry is harmless, in the spirit of 0012. Starting and ending an
  event are not repeats: the user is told (`EventAlreadyStarted`, `NoEventRunning`).
- **D5: Requests the app can't send are left out of the spec, not refused.** A role on the
  wrong kind of scope, stats for the whole platform, and creating a region, area or driver
  with an ID already in use (the app generates IDs, 0013 D4). The app's command types make
  these impossible; C# unit tests cover the validation.
- **D6: Link requests carry only the token.** `driverConfirms(t)` finds the driver itself.
  `openLink(t)` is added, so the harness checks that a replaced or ended link really fails
  in the app. `revokedLinkRefused` checks it in the spec.
- **D7: Signing in.** `signIn(u)` is `Ok` when the email holds any assignment, otherwise
  `Refused(NotInvited)`. Inactive staff can sign in but get `Forbidden` at the call centre.
  Signing in changes no state: every request is checked against the assignments as they
  are at that moment. **The app reads a user's assignments on every request and never
  caches roles in the session or cookie**, so removing a role takes effect at once.
- **D8: How traces are generated.** Random requests are mostly refused and rarely build the
  state that deeper successes need. So `step` draws two thirds of its steps from requests
  that go ahead (the simulator searches for allowed choices, as before) and one third from
  requests of any kind, sent by any user. This only affects which traces are generated,
  not the rules.

## Consequences

- The cross-checks on the last operation (`isolation`, `noEscalation` and others) apply to
  requests that went ahead. New invariants: `refusedChangesNothing`,
  `platformAdminNeverForbidden`, `otherOrgsOnlyForbidden`, `revokedLinkRefused`,
  `onlyInvitedSignIn`. `regionCoordConfined` no longer asks a move to name two different
  regions (a repeat names one); it still requires both to be the coordinator's.
- The harness reads `lastResult` from the app's answer and maps each reason to one error the
  app returns. The other ghost variables (`lastOp`, `lastAction`, `lastCaller`,
  `revokedTokens`, `confirmedVia`) exist only in the spec and are not compared against
  Postgres.
- `OtherOrganization` tells an organization admin that an email they tried to invite already
  belongs to another organization. Dustin accepted this (2026-12-18), together with:
  - an organization is one food drive, with one event at a time (0004 D1). A body such as
    a food bank running two drives has two organizations;
  - one person, one organization (0001) stays. Supporting several would mean sharing a
    person's details across tenants and an organization switcher, which isn't needed today;
  - so that the rule can be lifted later, every request names its organization (in the
    URL); row-level security is set from that, and the app checks that the user holds a
    role there. The app never derives the organization from the user.
- `pickups.qnt` already refuses `createEvent` outside Off-season; when it gets outcomes,
  that refusal is `EventAlreadyStarted` too, and its Off-season by hand outside an event is
  `NoEventRunning`, so the two specs agree.
- The standard simulation run is now 10000 traces (about a minute); at 5000 the rarest
  witnesses were reached only a few times.

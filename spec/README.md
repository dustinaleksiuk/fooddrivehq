# Quint specs

The specs define how Food Drive HQ must behave. **Change the spec (and re-run it) before
changing code; never edit a spec to match broken code.**

| File | What it is |
|---|---|
| `pickups.qnt` | Late-pickup lifecycle for the new system (decisions D1–D4 in `docs/decisions/0002-*`) |
| `pickups_test.qnt` | Scenario tests for `pickups.qnt` |
| `access.qnt` | Roles, scopes, isolation, drivers and their links, carry-over (decisions 0001, 0005, 0010) |
| `access_test.qnt` | Scenario tests for `access.qnt` |
| `legacy/` | Model of the current Rails app, kept as a reference baseline (see its README) |

Planned: the phase model from decision 0004 (in `pickups.qnt` or its own module),
`routes.qnt` (routes and missed-food notifications).

## Running

```bash
cd spec
quint typecheck pickups.qnt
quint test pickups_test.qnt --main=pickups_test
quint run pickups.qnt --main=pickups_small --max-samples=5000 --max-steps=30 \
  --invariants validationsHold driverOnlyOnActionablePickups driverMatchesArea awaitingHasNoArea \
               noLostUpdates noPickupsWhileClosed \
  --witnesses wCall wText wStaffCreate wSave wDelete wClaim wUnclaim wComplete wPickedUp wWillNot wIgnored
```

```bash
quint typecheck access.qnt
quint test access_test.qnt --main=access_test
quint run access.qnt --main=access_small --max-samples=5000 --max-steps=50 \
  --invariants assignmentsWellFormed oneOrgPerUser platformAdminExists structureConsistent \
               linkOnlyForLiveDrivers noLinksInOffSeason linksUnique revokedLinkSeesNothing \
               confirmedHasLink confirmedOnCurrentLink coordinatorsInOwnOrg isolation \
               readOnlyRolesStayReadOnly noEscalation noSelfLockout areaCoordConfined \
               regionCoordConfined \
  --witnesses wAssign wUnassign wSetStaffActive wCreateRegion wDeleteRegion wCreateArea \
              wDeleteArea wMoveArea wAddDriver wUseAgain wDeleteDriver wReplaceLink \
              wSendConfirmations wResendConfirmation wViewArea wViewStats wUseCallCentre \
              wStartEvent wEnterOffSeason wOffSeasonByDate wDriverConfirms wAreaCoordAddsDriver \
              wAreaCoordDeletesDriver wAreaCoordViewsStats wRegionCoordAssigns \
              wRegionCoordViewsStats wOrgAdminActs wViewerViewsAreaStats wStaffUsesCallCentre \
              wCoordinatorCarriedOver wOffSeasonRevokes wRevokedLink
```

Expected: tests pass, no invariant violation, every witness observed in > 0 traces.
Last run (2026-12-11, Quint 0.35.0): 15 tests passing; 5000 traces, no violation; lowest
witness `wComplete` at 0.6%.

## What `pickups.qnt` covers

- Calls and texts creating pickups while the event is open, assigned to the least-loaded
  active staff member.
- Staff creating, editing (open page, then save; stale saves rejected) and deleting pickups.
- Drivers claiming, releasing and completing pickups in their area.
- Pickup validity rules.

## What it does NOT cover

- Multiple organizations or events, regions, roles and permissions (→ `access.qnt`).
- Addresses beyond "has an address", duplicate detection, recordings, message text, emails,
  dashboards, the caller-facing response when the event is not open.
- Routes and notifications (→ `routes.qnt`).

## What `access.qnt` covers

- Assignments (user, role, scope) with nested scopes: platform > organization > region >
  area. One permission rule, `allowed`, guards every operation; state preconditions are in
  `canRun`.
- Invites (a user is their email), regions and areas (create, delete, move), staff active
  flag, viewers, the call centre as one "use" operation, stats at organization, region and
  area level.
- Drivers (0010): each record belongs to one area for good and is managed from it (add, use
  again, replace the link, confirmation emails in a batch or one at a time with the same
  link, delete). A link stays the same all event unless it is replaced; replacing it means
  confirming again. Confirming via the link. Deleting an area deletes its drivers.
- Phases reduced to two: in an event, and Off-season. Entering Off-season ends every driver
  link in the organization; starting the next event changes no assignment.
- The last platform admin can't be removed; the last organization admin can't remove their
  own role.

Invariants split in two kinds. State invariants (one organization per user, structure
consistency, link rules, no links in Off-season, confirmation only through the current
link). Cross-checks on the last operation
(`isolation`, `noEscalation`, `noSelfLockout`, `areaCoordConfined`, `regionCoordConfined`,
`readOnlyRolesStayReadOnly`) are written independently of `allowed`, so a mistake in the
permission rule shows up as a violation.

Mutation check (2026-12-17, after 0010): 18 deliberate mistakes, for example an area
coordinator deleting drivers anywhere in their region, region coordinators seeing
organization stats, Off-season (by hand or by date) leaving links alive, deleting an area
leaving its drivers, a replaced link keeping its confirmation, an old link still
confirming. 17 were caught by an invariant. The one not caught, starting an event while one is running,
changes nothing in this model (a new event only sets the phase); a scenario test covers it.
The 2026-12-13 check of the earlier version caught nine of nine.

Last run (2026-12-17, Quint 0.35.0): 54 tests passing; 5000 traces of 50 steps, no
violation; lowest witness `wAreaCoordDeletesDriver` at 0.8%.

Simulation note: each branch of `step` draws only the random choices it needs. Shared
choices across all branches made every step take seconds, because the simulator searches the
choices of a disabled step.

## What `access.qnt` does NOT cover

- How sign-in works (Google, Microsoft, emailed code): a user is assumed to be a verified
  email. Invite expiry: there is none (0005 D5).
- Phases (0004): reduced to in an event and Off-season, entered by hand or when the
  optional date arrives (dates themselves aren't modelled). Pickups, and what an area's page shows beyond
  "can see it". Postgres row-level security (the spec states the rule it must enforce).
- Creating organizations, phone configuration, the stats freeze and the purge.
- UI-only items: the driver cleanup list, "use again" buttons, the duplicate-driver warning
  within an area, the review list of carried-over area coordinators (0010 D5), the
  "already confirmed" page.

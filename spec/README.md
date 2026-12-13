# Quint specs

The specs define how Food Drive HQ must behave. **Change the spec (and re-run it) before
changing code; never edit a spec to match broken code.**

| File | What it is |
|---|---|
| `pickups.qnt` | Late-pickup lifecycle for the new system (decisions D1–D4 in `docs/decisions/0002-*`) |
| `pickups_test.qnt` | Scenario tests for `pickups.qnt` |
| `access.qnt` | Roles, scopes, isolation, drivers and their links, carry-over (decisions 0001, 0005) |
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
               driverAreasInOrg linkIffAreas linksUnique revokedLinkSeesNothing confirmedHasLink \
               coordinatorsInOwnOrg isolation readOnlyRolesStayReadOnly noEscalation \
               areaCoordConfined regionCoordConfined newEventClearsAreaLevel \
  --witnesses wAssign wUnassign wSetStaffActive wCreateRegion wDeleteRegion wCreateArea \
              wDeleteArea wMoveArea wAddDriver wRemoveDriver wDeleteDriver wReissueLink \
              wSendConfirmations wResendConfirmation wViewArea wViewStats wUseCallCentre \
              wStartEvent wDriverConfirms wAreaCoordAddsDriver wRegionCoordAssigns wOrgAdminActs \
              wViewerViewsStats wStaffUsesCallCentre wDriverInTwoAreas wDriverUsedAgain wRevokedLink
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
  flag, viewers, the call centre as one "use" operation.
- Drivers: one link across areas, adding and removing per area, deletion rights, link
  reissue and revocation, confirmation emails (batch and resend) and confirming via the link.
- A new event (Off-season -> Upcoming) ending area coordinators and driver areas, with last
  event's areas kept for "use again" and cleanup.

Invariants split in two kinds. State invariants (one organization per user, structure
consistency, link rules). Cross-checks on the last operation (`isolation`, `noEscalation`,
`areaCoordConfined`, `regionCoordConfined`, `readOnlyRolesStayReadOnly`,
`newEventClearsAreaLevel`) are written independently of `allowed`, so a mistake in the
permission rule shows up as a violation. Checked by mutation on 2026-12-13: nine deliberate
mistakes in the rule (for example, area coordinators appointing area coordinators, moving
an area with rights over only one region) were each caught.

Last run (2026-12-13, Quint 0.35.0): 38 tests passing; 5000 traces of 50 steps, no
violation; lowest witness `wAreaCoordAddsDriver` at 3.7%.

Simulation note: each branch of `step` draws only the random choices it needs. Shared
choices across all branches made every step take seconds, because the simulator searches the
choices of a disabled step.

## What `access.qnt` does NOT cover

- How sign-in works (Google, Microsoft, emailed code): a user is assumed to be a verified
  email. Invite expiry: there is none (0005 D5).
- Phases (0004): reduced to `StartEvent`. Pickups, and what an area's page shows beyond
  "can see it". Postgres row-level security (the spec states the rule it must enforce).
- Creating organizations, phone configuration, the stats freeze and the purge.
- UI-only items: the driver cleanup list, "use again" buttons, phone-number matching when
  adding a driver (modelled as choosing an existing driver), the delete-driver message.

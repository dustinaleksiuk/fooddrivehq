# Quint specs

The specs define how Food Drive HQ must behave. **Change the spec (and re-run it) before
changing code; never edit a spec to match broken code.**

| File | What it is |
|---|---|
| `pickups.qnt` | Late-pickup lifecycle for the new system (decisions D1–D4 in `docs/decisions/0002-*`) |
| `pickups_test.qnt` | Scenario tests for `pickups.qnt` |
| `legacy/` | Model of the current Rails app, kept as a reference baseline (see its README) |

Planned: `access.qnt` (roles, scopes, organization isolation), `routes.qnt` (routes and
missed-food notifications).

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

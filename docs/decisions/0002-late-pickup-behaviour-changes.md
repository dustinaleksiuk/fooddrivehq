# 0002: Late-pickup behaviour changes from the Rails app

Date: 2026-12-11. Status: accepted.

## Context

Modelling the Rails app in Quint (`spec/legacy/rails_pickups.qnt`) surfaced behaviours that
are bugs or open questions. The new spec (`spec/pickups.qnt`) encodes these decisions.

## Decisions

- **D1: Reject stale saves.** An edit page whose pickup changed after it was loaded cannot be
  saved. The user is told to reload. (In Rails, a stale save silently removed a driver's claim
  or turned a picked-up pickup back to ready.) Implementation: optimistic concurrency with a
  row version.
- **D2: Drivers claim and release only ReadyForPickup pickups.** To release a finished pickup,
  the driver first undoes the completion. (In Rails, a driver could release a picked-up pickup,
  which then reappeared for every driver in the area.)
- **D3: Staff may finish a pickup without a driver.** Unchanged from Rails. Food bank staff
  sometimes collect food and report it outside the system.
- **D4: Calls and texts create pickups only while the event is Open.** Otherwise the caller
  gets a "the food drive is over" response and nothing is stored. (In Rails, webhooks created
  pickups for closed events.)

## Consequences

- Invariants `noLostUpdates` and `noPickupsWhileClosed` must hold in the new system.
- D4 also applies before the event opens (Upcoming). Revisit if calls should be accepted early.

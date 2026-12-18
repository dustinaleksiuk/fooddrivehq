# 0011: Late pickups: who dispatches, test pickups, and the phase model's details

Date: 2026-12-17. Status: accepted (2026-12-17).
Builds on 0002, 0004, 0005 D16 and 0010. Narrows 0010's context: area coordinators see no
late pickups for now.

## Context

Working the phase model (0004) into `spec/pickups.qnt` raised the question of whether area
coordinators dispatch drivers to late pickups (0010's context says they do). Today drivers
claim pickups themselves through their link, and coordinators see no late-pickup data at
all. Modelling 0004 also needed a few details the decision left open: what happens to a
purged pickup if the drive is reopened, and which dates may be entered.

## Decision

- **D1: Drivers claim; coordinators don't assign.** Late pickups work as today: drivers
  claim pickups in their area through their link. Area and region coordinators see no
  late-pickup data (no addresses, notes or phone numbers) beyond the stats of 0010 D7.
  Letting coordinators assign drivers can be added later as one more operation without
  changing how pickups are stored. If it is, they see address and notes, never the donor's
  phone number.
- **D2: Staff create pickups by hand in Upcoming and Open.** In Upcoming this is for testing.
  Calls and texts still create pickups only in Open (0002 D4). Nothing is created in Closed
  or Off-season. Test pickups count in the event's stats unless deleted.
- **D3: Purged pickups are frozen.** After a purge (on entering Off-season, or by hand in
  Closed) nobody can edit, delete, claim, release or complete a purged pickup: it no longer
  has an address. Its row is kept (status, area, driver, reason and source, without donor
  data), so every year's stats stay available and can be broken down later, even after
  areas and regions are renamed, moved or deleted. Rows are small; the recordings, the
  large data, are deleted by the purge. If the drive is reopened after a manual purge, new
  pickups work normally.
- **D4: Drivers and staff keep working in Closed.** Drivers finish their pickups and staff
  edit them after the phone lines close, until the purge.
- **D5: Event dates.** The dates that are set must be strictly in order (no two on the same
  day). A date that is set or changed must lie in the future; clearing one is always
  allowed. A date that has passed stays on the event (it fired once, 0004 D5) and still
  counts in the order check.
- **D6: Driver without area.** The save asks for confirmation (0005 D16) only when it would
  give the pickup a driver but no area and the pickup didn't already have that. Later saves
  that keep it that way don't ask again.
- **D7: The phase model lives in `spec/pickups.qnt`.** `spec/access.qnt` keeps its
  simplified two-phase view. Routes will also depend on the phase (for example, route
  contacts may not see their route in Off-season), so the phase may move to a shared module
  when `spec/routes.qnt` is written.

## Consequences

- `spec/pickups.qnt` models the organization's four phases, successive events, the three
  dates with a day counter, manual moves, Off-season by hand or by date, the purge and the
  confirmed save. New invariants: `createdOnlyWhenAllowed`, `phaseMatchesEvent`,
  `datesInOrder`, `datesAlwaysWin`, `endedEventsPurged`, `noPurgeWhileRunning`,
  `purgedStayFrozen`, `noAreaOnlyConfirmed`.
- Driver links ending at Off-season (0010 D4) stay in `spec/access.qnt`. In `pickups.qnt`
  no one can act on an ended event's pickups anyway.
- The warning when a manual move would be undone by a date still to come (0004 D5) is UI.
- Implementation: the stats freeze (0005 D13) keeps each event's area and region names as
  they were when it ended, so kept pickup rows still report under last year's structure
  after areas change.

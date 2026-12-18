# 0010: One area per driver record, links end at Off-season, coordinators carry over

Date: 2026-12-17. Status: accepted (2026-12-17).
Supersedes 0005 D6, D7, D8, D9 and D15, and the area-coordinator half of D11. The rest of
0005 stands.

## Context

The review of `spec/access.qnt` showed that letting one driver record span several areas
needs a lot of machinery: per-area confirmation, a shared link that any one area's
coordinator can reissue (killing it for the other areas), deletion rules over several areas
and over last event's areas, and matching people by phone number across areas. Today a
driver never drives for more than one area, because of how the church boundaries work; other
kinds of organizations might, but rarely.

0005 D11 also ended area coordinators' assignments at each new event. Dustin wants them to
keep working on their areas (drivers now, routes later) from year to year. Area coordinators
see the late pickups in their area to dispatch drivers: an address and the notes typed in
from the call. Donor names are not stored.

## Decision

- **D1: A driver record belongs to exactly one area,** set when it is created, for good. An
  area has any number of drivers. A person who drives for two areas has two records, two
  links and two confirmations. Matching people across areas (0005 D7) goes away; warning
  about a likely duplicate within one area (by email, which every driver has) is UI.
- **D2: Everything about a driver is managed from their area:** adding, "use again",
  replacing the link, sending the confirmation, and deleting. Anyone
  who governs the area may do it (its area coordinators, its region's coordinators,
  organization and platform admins). This includes the coordinator who added a driver by
  mistake.
- **D3: Taking part is per event.** A record either takes part in the current event (it has
  a live link, and may have been sent the confirmation email and have confirmed) or not.
  "Use again" makes a record take part again with a fresh link and a fresh confirmation.
  There is no "stop driving for this event": a driver who drops out can pass their link to a
  substitute, and an unused link does no harm.
- **D4: Driver links end at Off-season.** Entering Off-season, by hand or automatically on
  the organization's optional "Off-season at" date (0004), revokes every driver link in the
  organization and resets confirmation, so drivers confirm again every year. Driver records
  stay in their areas, so the next event's area page lists them for "use again", which
  issues a fresh link. No driver can be
  added or used again in Off-season: there is no event to drive for.
- **D5: Area coordinators carry over** from year to year, like the other roles (0005 D12).
  Creating a new event changes no assignment. When a new event is created, region
  coordinators (and organization and platform admins) get a review list of the area
  coordinators carried over, so people who left can be removed. The list is UI.
- **D6: Deleting an area deletes its drivers.**
- **D7: Stats by scope.** Stats for an area, a region or the organization are visible to
  anyone who governs that scope. Organization viewers see the organization's stats and every
  region's and area's.
- **D8: The last organization admin can't remove their own role.** Another organization admin
  or a platform admin still can. Closing an organization will be its own operation
  (backlog: self-service sign-up and closing).
- **D9: Confirming twice changes nothing.** Every confirmation email, sent or resent, has the
  confirm button; clicking it when already confirmed says so.
- **D10: A link stays the same unless it is replaced on purpose.** The link is created with
  the driver record (or by "use again") and lasts the whole event, as today. "Resend email"
  sends the same link and keeps the confirmation (for a lost email). "Replace link" revokes
  the old link and issues a new one, for a link sent to the wrong person or leaked; the UI
  says the old link will stop working. Replacing resets confirmation, because whoever had
  the old link may have confirmed with it; the new email asks the driver to confirm again.
  Otherwise a link ends only when the driver is deleted or Off-season starts.

The access rules apply to the whole system, late pickups and routes alike: one set of roles
and one permission rule, with the features in their modules (0007).

## Consequences

- `spec/access.qnt` is reworked: drivers have one area and no "last event's areas"; organizations
  have a phase (in an event, or Off-season), entered by hand or by date; new operations
  `UseAgain`, `EnterOffSeason`; `ReissueLink` becomes `ReplaceLink`; `ViewStats` takes a
  scope; new invariants: no driver link exists in Off-season, and a driver counts as
  confirmed only through their current link.
- `spec/pickups.qnt` keeps its per-area drivers; 0005's "per-driver links across areas" change
  is dropped. The confirmed save of a pickup with a driver but no area (0005 D16) stands.
- The cost: a person in two areas gets two emails and two links. Merging them into one view
  can be added later without changing who manages what.

# 0005: Access rules, drivers and year-to-year carry-over

Date: 2026-12-12. Status: accepted. Builds on 0001 (roles, secret links, isolation).

## Context

0001 lists the roles and says access comes only from scoped assignments. Before writing
`spec/access.qnt` we needed the details: how scopes relate, who manages whom, how drivers
and their links work, and what carries over between drives. In Rails everything is deleted
each year and drivers and coordinators are re-entered, often the same people.

## Decision

### Roles and scopes

- **D1: Scopes nest.** Organization contains regions; a region contains areas. A role held
  on a scope applies to everything inside it: a region coordinator can do anything an area
  coordinator can in every area of their region; an organization admin can do everything in
  the organization. Organization viewer (read-only stats) and call-centre staff are separate
  kinds of access, not part of this chain.
- **D2: Many to many.** An area may have any number of area coordinators, and a coordinator
  may cover any number of areas. Same for regions. The UI is built for the usual case of one
  each (a coordinator with one area lands straight on it).
- **D3: Who manages what.**
  - Organization admins assign any role in their organization, including organization
    admin, and create and delete regions.
  - Region coordinators create, edit and delete areas in their region.
  - Moving an area to another region: an organization admin, or someone who is region
    coordinator of both regions.
  - Area coordinators manage drivers in their areas; region coordinators in every area of
    their region.
- **D4: Platform admins** manage organizations and can see their data. They are the only
  role that crosses organizations.
- **D5: Invites create the user.** Inviting someone creates their user record, keyed by
  email, with its assignments. There is no separate invite state; "never signed in" is shown
  in the UI. Signing in with a verified email grants exactly that email's assignments.

### Drivers and links

- **D6: One driver, one link.** A driver belongs to the organization and is assigned to one
  or more areas. Their one secret link shows pickups from all their areas; the area is shown
  on each pickup only when they have more than one.
- **D7: Adding looks like adding to the area.** When the phone number entered matches an
  existing driver in the organization, the form offers to add that person to this area too.
  Region coordinators can also pick from existing drivers in their region. An area
  coordinator sees another area's driver only by entering their phone number.
- **D8: Removing and deleting.** An area coordinator can remove a driver from their own
  areas. Deleting the driver outright needs rights over all of the driver's areas. When an
  area coordinator can't delete for that reason, they get a message saying the driver also
  belongs to another area.
- **D9: When links die.** A driver's link is revoked when the driver is deleted, when the
  link is reissued, and when the driver loses their last area (for example, when that area
  is deleted or a new event starts, D11). The driver record stays as an inactive driver;
  assigning them again issues a fresh link. Removing a coordinator's role never revokes a
  driver's link.

### Carry-over between drives

- **D10: Areas and regions carry over** and are edited each year (renamed, moved to another
  region, deleted).
- **D11: Area-level assignments belong to an event.** Driver-to-area assignments and area
  coordinator assignments stop when a new event is created. They keep working through
  Off-season. The area page then lists last year's drivers and coordinators with a "use
  again" button.
- **D12: These stay from year to year:** region coordinator, organization admin,
  organization viewer, and call-centre staff. Staff have an "active" flag (inactive staff
  can't use the call centre); it stays as set when a new event starts.
- **D13: Stats freeze at Off-season.** Each event's stats by area and region are frozen when
  it ends (0004 D7), so later changes to areas don't rewrite past years. Areas can therefore
  simply be deleted.
- **D14: Deleting an area with pickups.** Allowed in any phase. If the area has current-event
  pickups that aren't finished, a dialog asks whether to move them to another area or back to
  "awaiting area".
- **D15: Cleaning up drivers is manual.** Region coordinators get a list of drivers with no
  area in the current event, with a quick way to delete them.

### Pickups (answers an AGENTS.md open question)

- **D16: A pickup may have a driver but no area, only on purpose.** The save asks for
  confirmation. Kept for flexibility.

## Consequences

- `spec/access.qnt` models users, assignments with nested scopes, invites by email, drivers,
  areas and links, and the carry-over at new events. Properties to check include:
  organization isolation; every allowed action is backed by an assignment on the target or a
  scope containing it; a revoked link grants nothing; a driver's link shows only pickups in
  their current areas.
- `spec/pickups.qnt` changes: per-driver links across areas (today's per-area driver records
  go away), and the confirmed-save rule for driver-without-area (D16).
- UI items with no spec impact: the driver cleanup list (D15), "use again" buttons (D11), the
  delete-driver message (D8).
